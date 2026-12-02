import {
  AfterLoad,
  Column,
  Entity,
  JoinColumn,
  ManyToOne,
  PrimaryGeneratedColumn,
} from "typeorm";

import { CloudinaryService } from "../cloudinary/cloudinary.service";
import { ChurchAnnouncement } from "./church-announcement.entity";

@Entity("church_announcement_attachments")
export class ChurchAnnouncementAttachment {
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

  @Column({ type: "bigint" })
  size!: number;

  @ManyToOne(() => ChurchAnnouncement, (a) => a.attachments, {
    onDelete: "CASCADE",
  })
  @JoinColumn()
  announcement!: ChurchAnnouncement;

  /** Enlaces firmados (ver AnnouncementAttachment). No son columnas. */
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
