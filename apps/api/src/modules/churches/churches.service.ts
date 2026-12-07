import { Injectable, NotFoundException } from "@nestjs/common";
import { InjectRepository } from "@nestjs/typeorm";
import { Repository } from "typeorm";

import { Church } from "./church.entity";
import { CreateChurchDto } from "./dto/create-church.dto";
import { UpdateChurchDto } from "./dto/update-church.dto";

import { CloudinaryService } from "../cloudinary/cloudinary.service";
import { DirectorsService } from "./directors.service";

type IncomingFile = {
  filename: string;
  mimetype: string;
  buffer: Buffer;
};

/**
 * Proyección PÚBLICA de una iglesia: expone solo los campos que un visitante
 * anónimo puede ver. Deja fuera `avgAttendance` (privado por designio del
 * cliente) y los `*PublicId` internos de Cloudinary. Esta es la única fuente
 * de verdad de lo que sale al público, así ningún endpoint filtra de más.
 */
export function toPublicChurch(church: Church) {
  if (church.limitedProfile) {
    return {
      id: church.id,
      name: church.name,
      city: church.city,
      address: null,
      mapsLat: null,
      mapsLng: null,
      mapsUrl: null,
      mainImageUrl: null,
      coverImageUrl: null,
      isHeadquarters: church.isHeadquarters,
      limitedProfile: true,
      isActive: church.isActive,
      createdAt: church.createdAt,
      updatedAt: church.updatedAt,
    };
  }
  return {
    id: church.id,
    name: church.name,
    city: church.city,
    address: church.address ?? null,
    mapsLat: church.mapsLat ?? null,
    mapsLng: church.mapsLng ?? null,
    mapsUrl: church.mapsUrl ?? null,
    mainImageUrl: church.mainImageUrl ?? null,
    coverImageUrl: church.coverImageUrl ?? null,
    isHeadquarters: church.isHeadquarters,
    limitedProfile: false,
    isActive: church.isActive,
    createdAt: church.createdAt,
    updatedAt: church.updatedAt,
  };
}

@Injectable()
export class ChurchesService {
  constructor(
    @InjectRepository(Church)
    private readonly repo: Repository<Church>,

    private readonly cloudinary: CloudinaryService,
    private readonly directorsService: DirectorsService,
  ) {}

  async findAllPublic() {
    const churches = await this.repo.find({
      order: { createdAt: "ASC" },
    });

    // Para iglesias inactivas solo exponemos el nombre y la ciudad (la
    // tarjeta del directorio la muestra). Las activas se serializan con la
    // proyección pública (sin asistencia).
    return churches.map((church) => {
      if (church.isActive) return toPublicChurch(church);

      return {
        id: church.id,
        name: church.name,
        city: church.city,
        isActive: false,
        createdAt: church.createdAt,
        updatedAt: church.updatedAt,
      };
    });
  }

  async findOnePublic(id: string) {
    const entity = await this.repo.findOne({
      where: { id, isActive: true },
    });

    if (!entity) {
      throw new NotFoundException("Church not found");
    }

    // Con la ficha reducida tampoco salen los directivos (teléfonos, correos).
    const directors = entity.limitedProfile
      ? []
      : await this.directorsService.findPublicByChurch(id);

    return { ...toPublicChurch(entity), directors };
  }

  /**
   * Listado del panel. `completas` son las iglesias que se entregan con todos
   * sus datos (null = todas, para la principal y quien gestiona iglesias). De
   * las demás sale solo lo que ya es público: los nombres hacen falta para
   * eventos globales e informes, pero la asistencia y lo demás no.
   */
  async findAllForAdmin(completas: ReadonlySet<string> | null = null) {
    const churches = await this.repo.find({
      order: { createdAt: "ASC" },
    });
    if (completas === null) return churches;
    return churches.map((church) => {
      if (completas.has(church.id)) return church;
      if (church.isActive) return toPublicChurch(church);
      return {
        id: church.id,
        name: church.name,
        city: church.city,
        isActive: false,
        createdAt: church.createdAt,
        updatedAt: church.updatedAt,
      };
    });
  }

  async findByIdForAdmin(id: string) {
    const entity = await this.repo.findOne({ where: { id } });

    if (!entity) {
      throw new NotFoundException("Church not found");
    }

    return entity;
  }

  async toggleActive(id: string) {
    const entity = await this.findByIdForAdmin(id);
    entity.isActive = !entity.isActive;
    return this.repo.save(entity);
  }

  async create(
    dto: CreateChurchDto,
    files?: {
      mainImage?: IncomingFile;
      coverImage?: IncomingFile;
    },
  ) {
    const uploadedPublicIds: string[] = [];

    // Los identificadores de Cloudinary se arman aparte, no sobre el DTO: el
    // cuerpo de la petición no los declara y no debe poder influir en ellos.
    const imagenes: Partial<Church> = {};

    try {
      if (files?.mainImage) {
        const upload = await this.cloudinary.uploadToFolder(
          files.mainImage.buffer,
          "churches",
          { tipo: "imagen" },
        );

        uploadedPublicIds.push(upload.public_id);
        imagenes.mainImageUrl = upload.secure_url;
        imagenes.mainImagePublicId = upload.public_id;
      }

      if (files?.coverImage) {
        const upload = await this.cloudinary.uploadToFolder(
          files.coverImage.buffer,
          "churches",
          { tipo: "imagen" },
        );

        uploadedPublicIds.push(upload.public_id);
        imagenes.coverImageUrl = upload.secure_url;
        imagenes.coverImagePublicId = upload.public_id;
      }

      const entity = this.repo.create({ ...dto, ...imagenes });
      // `return await`: sin el await, un fallo al guardar no caía en el catch
      // y las imágenes recién subidas quedaban huérfanas en Cloudinary.
      return await this.repo.save(entity);
    } catch (err) {
      for (const publicId of uploadedPublicIds) {
        try {
          await this.cloudinary.delete(publicId);
        } catch {
          // Preserve the original failure if cleanup also fails.
        }
      }
      throw err;
    }
  }

  async update(
    id: string,
    dto: UpdateChurchDto,
    files?: {
      mainImage?: IncomingFile;
      coverImage?: IncomingFile;
    },
  ) {
    const entity = await this.findByIdForAdmin(id);

    // Los campos de texto se aplican ANTES de tocar las imágenes: así lo que
    // se acaba de subir a Cloudinary siempre gana, y ningún campo del cuerpo
    // puede dejar la fila apuntando a un archivo que no es el suyo.
    Object.assign(entity, dto);

    // Se sube primero, se guarda y sólo entonces se borra la imagen anterior
    // (como ya hacen los representantes y la foto de perfil). Antes se
    // borraba la anterior ANTES de subir la nueva: si la subida fallaba, la
    // iglesia quedaba apuntando a una imagen que ya no existía.
    const anteriores: string[] = [];
    const subidas: string[] = [];
    let guardada: Church;
    try {
      if (files?.mainImage) {
        const upload = await this.cloudinary.uploadToFolder(
          files.mainImage.buffer,
          "churches",
          { tipo: "imagen" },
        );
        subidas.push(upload.public_id);
        if (entity.mainImagePublicId) anteriores.push(entity.mainImagePublicId);
        entity.mainImageUrl = upload.secure_url;
        entity.mainImagePublicId = upload.public_id;
      }

      if (files?.coverImage) {
        const upload = await this.cloudinary.uploadToFolder(
          files.coverImage.buffer,
          "churches",
          { tipo: "imagen" },
        );
        subidas.push(upload.public_id);
        if (entity.coverImagePublicId) {
          anteriores.push(entity.coverImagePublicId);
        }
        entity.coverImageUrl = upload.secure_url;
        entity.coverImagePublicId = upload.public_id;
      }

      guardada = await this.repo.save(entity);
    } catch (err) {
      // Lo nuevo no quedó guardado: se borra para no dejarlo huérfano, y la
      // iglesia conserva sus imágenes de antes.
      for (const publicId of subidas) {
        await this.cloudinary.delete(publicId);
      }
      throw err;
    }
    for (const publicId of anteriores) {
      await this.cloudinary.delete(publicId);
    }
    return guardada;
  }

  async remove(id: string) {
    const entity = await this.findByIdForAdmin(id);

    const publicIds = [
      entity.mainImagePublicId,
      entity.coverImagePublicId,
    ].filter(Boolean) as string[];

    for (const publicId of publicIds) {
      try {
        await this.cloudinary.delete(publicId);
      } catch {
        // Keep the current tolerant behavior for external cleanup.
      }
    }

    await this.repo.remove(entity);
    return { deleted: true, id };
  }
}
