import {
  Entity,
  PrimaryGeneratedColumn,
  Column,
  CreateDateColumn,
  OneToMany,
} from "typeorm";

import { AnnouncementAttachment } from "./attachment.entity";

@Entity("announcements")
export class Announcement {
  @PrimaryGeneratedColumn("uuid")
  id!: string;

  @Column()
  title!: string;

  @Column({ type: "text" })
  description!: string;

  @Column()
  author!: string;

  /** Cargo de quien firma (p. ej. "Representante legal"). */
  @Column({ type: "text", nullable: true })
  authorPosition?: string | null;

  @CreateDateColumn()
  createdAt!: Date;

  @OneToMany(
    () => AnnouncementAttachment,
    (att: AnnouncementAttachment) => att.announcement,
    { cascade: true },
  )
  attachments!: AnnouncementAttachment[];
}
