import { Column, Entity, Index, PrimaryColumn } from "typeorm";

/**
 * Usos de los permisos de subida directa, guardados en la base para que "un
 * solo uso" se cumpla aunque la API se reinicie o haya más de una instancia.
 * Las filas vencidas se borran solas al registrar usos nuevos.
 */
@Entity("admin_upload_ticket_uses")
export class AdminUploadTicketUse {
  @PrimaryColumn({ type: "text" })
  jti!: string;

  @Column({ type: "integer", default: 1 })
  uses!: number;

  @Index("IDX_admin_upload_ticket_uses_expires")
  @Column({ type: "timestamptz" })
  expiresAt!: Date;
}
