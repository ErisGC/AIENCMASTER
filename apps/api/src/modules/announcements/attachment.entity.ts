import {
  AfterLoad,
  Column,
  Entity,
  ManyToOne,
  PrimaryGeneratedColumn,
} from "typeorm";

import { CloudinaryService } from "../cloudinary/cloudinary.service";
import { Announcement } from "./announcement.entity";

@Entity("announcement_attachments")
export class AnnouncementAttachment {
  @PrimaryGeneratedColumn("uuid")
  id!: string;

  @Column()
  publicId!: string;

  @Column()
  url!: string;

  @Column()
  resourceType!: string;

  @Column()
  format!: string;

  @Column()
  name!: string;

  @Column()
  size!: number;

  @ManyToOne(() => Announcement, (a: Announcement) => a.attachments, {
    onDelete: "CASCADE",
  })
  announcement!: Announcement;

  /**
   * Enlaces firmados para la vista previa de un PDF y para la descarga. Con
   * "Strict transformations" activado en Cloudinary, las transformaciones sin
   * firma dejan de servirse; estas sí. No son columnas: se calculan al leer.
   */
  previewUrl?: string | null;
  downloadUrl?: string | null;

  @AfterLoad()
  firmarVariantes() {
    this.previewUrl =
      this.format === "pdf"
        ? CloudinaryService.urlFirmada(
            this.publicId,
            this.resourceType,
            "vistaPreviaPdf",
          )
        : null;
    this.downloadUrl = CloudinaryService.urlFirmada(
      this.publicId,
      this.resourceType,
      "descarga",
      this.format,
    );
  }
}
