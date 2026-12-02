import { Injectable, NotFoundException } from "@nestjs/common";
import { InjectRepository } from "@nestjs/typeorm";
import { Repository } from "typeorm";

import { ValidatableFile } from "../../common/validation/file-validation";
import { Church } from "../churches/church.entity";
import { CloudinaryService } from "../cloudinary/cloudinary.service";
import { ChurchStudy } from "./church-study.entity";
import { CreateChurchStudyDto } from "./dto/create-church-study.dto";
import { UpdateChurchStudyDto } from "./dto/update-church-study.dto";

const STUDIES_FOLDER = "church-studies";

@Injectable()
export class ChurchStudiesService {
  constructor(
    @InjectRepository(ChurchStudy)
    private readonly repo: Repository<ChurchStudy>,
    @InjectRepository(Church)
    private readonly churchRepo: Repository<Church>,
    private readonly cloudinary: CloudinaryService,
  ) {}

  /* ── Public ── */

  /** Estudios visibles del público, más reciente primero. */
  async listForPublic(churchId: string) {
    const church = await this.churchRepo.findOne({
      where: { id: churchId, isActive: true },
    });
    if (!church) throw new NotFoundException("Iglesia no encontrada");

    const studies = await this.repo.find({
      where: { churchId },
      order: { createdAt: "DESC" },
    });
    return studies.map((s) => this.toPublic(s));
  }

  /**
   * El `churchId` de la ruta forma parte del filtro: sin él,
   * `/churches/A/studies/<id-de-B>` devolvía el estudio de otra iglesia.
   */
  async findOnePublic(churchId: string, id: string) {
    const study = await this.repo.findOne({
      where: { id, churchId },
      relations: { church: true },
    });
    if (!study || !study.church?.isActive) {
      throw new NotFoundException("Estudio no encontrado");
    }
    return this.toPublic(study);
  }

  private toPublic(s: ChurchStudy) {
    return {
      id: s.id,
      teacherName: s.teacherName,
      topic: s.topic,
      outline: s.outline,
      audioUrl: s.audioUrl,
      audioFormat: s.audioFormat,
      createdAt: s.createdAt,
    };
  }

  /* ── Admin ── */

  async listForAdmin(churchId: string) {
    return this.repo.find({
      where: { churchId },
      order: { createdAt: "DESC" },
    });
  }

  async create(
    churchId: string,
    dto: CreateChurchStudyDto,
    audio: ValidatableFile,
  ) {
    const church = await this.churchRepo.findOne({ where: { id: churchId } });
    if (!church) throw new NotFoundException("Iglesia no encontrada");

    // Como audio (Cloudinary lo guarda como `video`): ya no "auto", que
    // publicaba cualquier contenido declarado como audio.
    const uploaded = await this.cloudinary.uploadToFolder(
      audio.buffer,
      STUDIES_FOLDER,
      { tipo: "audio" },
    );

    const study = this.repo.create({
      churchId,
      teacherName: dto.teacherName.trim(),
      topic: dto.topic.trim(),
      outline: dto.outline?.trim() || null,
      audioUrl: uploaded.secure_url,
      audioPublicId: uploaded.public_id,
      audioResourceType: uploaded.resource_type ?? "video",
      audioFormat: uploaded.format ?? null,
      audioBytes: typeof uploaded.bytes === "number" ? uploaded.bytes : null,
    });

    try {
      return await this.repo.save(study);
    } catch (err) {
      // Si el guardado falla, el audio ya subido se queda en Cloudinary sin
      // que nada lo referencie: un archivo de hasta 25 MB imposible de
      // localizar después. El resto de módulos ya hacía esta limpieza; los
      // estudios se habían quedado sin ella.
      await this.cloudinary.delete(
        uploaded.public_id,
        CloudinaryService.resourceTypeFor(uploaded.resource_type ?? "video"),
      );
      throw err;
    }
  }

  async update(churchId: string, id: string, dto: UpdateChurchStudyDto) {
    const study = await this.repo.findOne({ where: { id, churchId } });
    if (!study) throw new NotFoundException("Estudio no encontrado");

    if (dto.teacherName !== undefined)
      study.teacherName = dto.teacherName.trim();
    if (dto.topic !== undefined) study.topic = dto.topic.trim();
    if (dto.outline !== undefined) study.outline = dto.outline?.trim() || null;

    return this.repo.save(study);
  }

  async remove(churchId: string, id: string) {
    const study = await this.repo.findOne({ where: { id, churchId } });
    if (!study) throw new NotFoundException("Estudio no encontrado");

    if (study.audioPublicId) {
      await this.cloudinary.delete(
        study.audioPublicId,
        // El audio se archiva como `video`; si el valor guardado se perdiera,
        // se conserva ese tipo por ser el que Cloudinary usa para audio.
        CloudinaryService.resourceTypeFor(study.audioResourceType ?? "video"),
      );
    }

    await this.repo.remove(study);
    return { deleted: true, id };
  }
}
