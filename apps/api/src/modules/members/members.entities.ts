import {
  Column,
  CreateDateColumn,
  Entity,
  Index,
  PrimaryColumn,
  PrimaryGeneratedColumn,
  UpdateDateColumn,
} from "typeorm";

import type { MemberNotificationPrefs, MemberPrivacy } from "./members.rules";

/* ───────────────────────── Cuentas ───────────────────────── */

export enum MemberStatus {
  /**
   * Pidió unirse sin invitación y espera aprobación. Ya no se usa: desde la
   * propuesta por etapas solo se entra por invitación personal. Se conserva
   * por las cuentas que pudieran haber quedado así.
   */
  PENDING = "PENDING",
  ACTIVE = "ACTIVE",
  SUSPENDED = "SUSPENDED",
  REJECTED = "REJECTED",
}

/**
 * Cuenta de un hermano (modo feligrés). Va aparte de las cuentas de
 * administración: otra tabla, otra sesión y otras reglas de entrada.
 */
@Entity("members")
@Index("IDX_members_church_status", ["churchId", "status"])
export class Member {
  @PrimaryGeneratedColumn("uuid")
  id!: string;

  @Column({ type: "uuid" })
  churchId!: string;

  @Column({ type: "text" })
  displayName!: string;

  /** En minúsculas; único. */
  @Index("UQ_members_email", { unique: true })
  @Column({ type: "text" })
  email!: string;

  @Column({ type: "text", nullable: true })
  phone!: string | null;

  @Column({ type: "text" })
  passwordHash!: string;

  /** La entregó un administrador: hay que cambiarla al entrar. */
  @Column({ default: false })
  mustChangePassword!: boolean;

  /** Hasta cuándo sirve la contraseña temporal sin cambiarse (null = no hay). */
  @Column({ type: "timestamptz", nullable: true })
  tempPasswordExpiresAt!: Date | null;

  @Column({ type: "enum", enum: MemberStatus, enumName: "member_status" })
  status!: MemberStatus;

  @Column({ type: "text", nullable: true })
  bio!: string | null;

  @Column({ type: "text", nullable: true })
  photoUrl!: string | null;

  @Column({ type: "text", nullable: true })
  photoPublicId!: string | null;

  @Column({ type: "jsonb", default: () => "'{}'::jsonb" })
  privacy!: Partial<MemberPrivacy>;

  @Column({ type: "jsonb", default: () => "'{}'::jsonb" })
  notificationPrefs!: Partial<MemberNotificationPrefs>;

  /** Confirmó ser mayor de edad al registrarse. */
  @Column({ type: "timestamptz" })
  adultConfirmedAt!: Date;

  /**
   * Cuándo autorizó el tratamiento de sus datos y qué versión del texto
   * aceptó (Ley 1581 de 2012: hay que poder probar la autorización).
   */
  @Column({ type: "timestamptz", nullable: true })
  dataConsentAt!: Date | null;

  @Column({ type: "text", nullable: true })
  dataConsentVersion!: string | null;

  @Column({ type: "uuid", nullable: true })
  joinCodeId!: string | null;

  @Column({ type: "uuid", nullable: true })
  decidedByAdminAccountId!: string | null;

  @Column({ type: "timestamptz", nullable: true })
  decidedAt!: Date | null;

  @Column({ type: "timestamptz", nullable: true })
  lastSeenAt!: Date | null;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;

  @UpdateDateColumn({ type: "timestamptz" })
  updatedAt!: Date;
}

/** Sesión de la app: el token viaja en el encabezado y aquí solo queda su hash. */
@Entity("member_sessions")
export class MemberSession {
  @PrimaryGeneratedColumn("uuid")
  id!: string;

  @Index("IDX_member_sessions_member")
  @Column({ type: "uuid" })
  memberId!: string;

  @Index("UQ_member_sessions_token", { unique: true })
  @Column({ type: "text" })
  tokenHash!: string;

  @Column({ type: "text", default: "" })
  deviceName!: string;

  @Column({ type: "text", default: "" })
  platform!: string;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;

  @Column({ type: "timestamptz" })
  lastUsedAt!: Date;

  @Column({ type: "timestamptz" })
  expiresAt!: Date;

  @Column({ type: "timestamptz", nullable: true })
  revokedAt!: Date | null;
}

/**
 * Invitación personal al área de miembros. La iglesia envía a la Secretaría
 * la lista de miembros activos; la Secretaría la contrasta con los informes
 * y emite una invitación por persona, ligada a su iglesia y a su correo, de
 * un solo uso. Quien la acepta crea su contraseña y autoriza el tratamiento
 * de sus datos. Solo se guarda el hash del código: se muestra una sola vez.
 *
 * (La tabla se llama `member_join_codes` porque antes eran códigos de iglesia
 * de varios usos; las filas viejas no tienen correo y ya no sirven para
 * entrar.)
 */
@Entity("member_join_codes")
export class MemberJoinCode {
  @PrimaryGeneratedColumn("uuid")
  id!: string;

  @Index("IDX_member_join_codes_church")
  @Column({ type: "uuid" })
  churchId!: string;

  @Index("UQ_member_join_codes_hash", { unique: true })
  @Column({ type: "text" })
  codeHash!: string;

  /** Últimos caracteres, para reconocerlo en la lista sin mostrarlo entero. */
  @Column({ type: "text" })
  hint!: string;

  @Column({ type: "text", default: "" })
  label!: string;

  /** Nombre de la persona invitada, como lo envió su iglesia. */
  @Column({ type: "text", nullable: true })
  displayName!: string | null;

  /** Correo de la persona invitada (en minúsculas). Solo ese correo la usa. */
  @Index("IDX_member_join_codes_email")
  @Column({ type: "text", nullable: true })
  email!: string | null;

  @Column({ type: "int" })
  maxUses!: number;

  @Column({ type: "int", default: 0 })
  uses!: number;

  @Column({ type: "timestamptz" })
  expiresAt!: Date;

  @Column({ type: "uuid" })
  createdByAdminAccountId!: string;

  @Column({ type: "timestamptz", nullable: true })
  revokedAt!: Date | null;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;
}

/**
 * Etapa vigente del área de miembros (una sola fila, id = 1). La cambia la
 * cuenta principal cuando la Junta decide abrir la siguiente.
 */
@Entity("member_area_settings")
export class MemberAreaSettings {
  @PrimaryColumn({ type: "smallint" })
  id!: number;

  @Column({ type: "smallint", default: 1 })
  stage!: number;

  /** La decisión que respalda el cambio (acta, fecha de la sesión). */
  @Column({ type: "text", default: "" })
  note!: string;

  @Column({ type: "timestamptz", nullable: true })
  changedAt!: Date | null;

  @Column({ type: "uuid", nullable: true })
  changedByAdminAccountId!: string | null;
}

/* ─────────────────────── Notificaciones ─────────────────────── */

@Entity("member_notifications")
@Index("IDX_member_notifications_member_created", ["memberId", "createdAt"])
export class MemberNotification {
  @PrimaryGeneratedColumn("uuid")
  id!: string;

  @Column({ type: "uuid" })
  memberId!: string;

  /** Categoría (ver NOTIFICATION_CATEGORIES). */
  @Column({ type: "text" })
  category!: string;

  @Column({ type: "text" })
  title!: string;

  @Column({ type: "text" })
  body!: string;

  /** A dónde lleva al tocarla: { route, id }. */
  @Column({ type: "jsonb", default: () => "'{}'::jsonb" })
  data!: Record<string, string>;

  @Column({ type: "timestamptz", nullable: true })
  readAt!: Date | null;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;
}

@Entity("member_push_tokens")
export class MemberPushToken {
  @PrimaryGeneratedColumn("uuid")
  id!: string;

  @Index("IDX_member_push_tokens_member")
  @Column({ type: "uuid" })
  memberId!: string;

  @Column({ type: "uuid" })
  sessionId!: string;

  @Index("UQ_member_push_tokens_token", { unique: true })
  @Column({ type: "text" })
  token!: string;

  @Column({ type: "text", default: "" })
  platform!: string;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;

  @Column({ type: "timestamptz" })
  lastSeenAt!: Date;
}

/* ─────────────────────── Muro y oración ─────────────────────── */

export enum PostKind {
  POST = "POST",
  PRAYER = "PRAYER",
  /** "Actualización de: (motivo)". Cuelga de una petición con parentId. */
  UPDATE = "UPDATE",
}

export enum PostVisibility {
  CHURCH = "CHURCH",
  ASSOCIATION = "ASSOCIATION",
  /** Confidencial: solo quien publica y los pastores de su iglesia. */
  PASTORS = "PASTORS",
}

export enum UrgentStatus {
  NONE = "NONE",
  /** Pidió que fuera urgente; mientras tanto se ve como un motivo más. */
  REQUESTED = "REQUESTED",
  APPROVED = "APPROVED",
  REJECTED = "REJECTED",
}

export interface PostMedia {
  url: string;
  publicId: string;
  width: number | null;
  height: number | null;
}

@Entity("member_posts")
@Index("IDX_member_posts_created", ["createdAt"])
@Index("IDX_member_posts_church_created", ["churchId", "createdAt"])
@Index("IDX_member_posts_parent", ["parentId"])
export class MemberPost {
  @PrimaryGeneratedColumn("uuid")
  id!: string;

  @Index("IDX_member_posts_author")
  @Column({ type: "uuid" })
  authorId!: string;

  /** Iglesia del autor al publicar (define "mi iglesia"). */
  @Column({ type: "uuid" })
  churchId!: string;

  @Column({ type: "enum", enum: PostKind, enumName: "member_post_kind" })
  kind!: PostKind;

  @Column({ type: "uuid", nullable: true })
  parentId!: string | null;

  @Column({ type: "text" })
  body!: string;

  @Column({
    type: "enum",
    enum: PostVisibility,
    enumName: "member_post_visibility",
  })
  visibility!: PostVisibility;

  @Column({ type: "jsonb", default: () => "'[]'::jsonb" })
  media!: PostMedia[];

  @Column({
    type: "enum",
    enum: UrgentStatus,
    enumName: "member_urgent_status",
    default: UrgentStatus.NONE,
  })
  urgentStatus!: UrgentStatus;

  @Column({ type: "uuid", nullable: true })
  urgentDecidedByAdminAccountId!: string | null;

  @Column({ type: "timestamptz", nullable: true })
  urgentDecidedAt!: Date | null;

  @Column({ type: "int", default: 0 })
  prayerCount!: number;

  @Column({ type: "int", default: 0 })
  amenCount!: number;

  @Column({ type: "int", default: 0 })
  commentCount!: number;

  @Column({ type: "int", default: 0 })
  updateCount!: number;

  @Column({ type: "timestamptz", nullable: true })
  hiddenAt!: Date | null;

  @Column({ type: "text", nullable: true })
  hiddenReason!: string | null;

  @Column({ type: "timestamptz", nullable: true })
  deletedAt!: Date | null;

  @Column({ type: "timestamptz", nullable: true })
  editedAt!: Date | null;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;
}

@Entity("member_post_prayers")
export class MemberPostPrayer {
  @PrimaryColumn({ type: "uuid" })
  postId!: string;

  @PrimaryColumn({ type: "uuid" })
  memberId!: string;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;
}

@Entity("member_post_reactions")
export class MemberPostReaction {
  @PrimaryColumn({ type: "uuid" })
  postId!: string;

  @PrimaryColumn({ type: "uuid" })
  memberId!: string;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;
}

@Entity("member_comments")
@Index("IDX_member_comments_post_created", ["postId", "createdAt"])
export class MemberComment {
  @PrimaryGeneratedColumn("uuid")
  id!: string;

  @Column({ type: "uuid" })
  postId!: string;

  @Column({ type: "uuid" })
  authorId!: string;

  @Column({ type: "text" })
  body!: string;

  @Column({ type: "timestamptz", nullable: true })
  hiddenAt!: Date | null;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;
}

export enum ReportTarget {
  POST = "POST",
  COMMENT = "COMMENT",
  MEMBER = "MEMBER",
  MESSAGE = "MESSAGE",
}

export enum ReportStatus {
  OPEN = "OPEN",
  RESOLVED = "RESOLVED",
  DISMISSED = "DISMISSED",
}

@Entity("member_reports")
@Index("IDX_member_reports_status_created", ["status", "createdAt"])
export class MemberReport {
  @PrimaryGeneratedColumn("uuid")
  id!: string;

  @Column({ type: "uuid" })
  reporterId!: string;

  @Column({
    type: "enum",
    enum: ReportTarget,
    enumName: "member_report_target",
  })
  targetType!: ReportTarget;

  @Column({ type: "uuid" })
  targetId!: string;

  /** Iglesia del contenido denunciado (para que lo vea su pastor). */
  @Column({ type: "uuid" })
  churchId!: string;

  @Column({ type: "text" })
  reason!: string;

  @Column({ type: "text", default: "" })
  details!: string;

  /** En denuncias de mensajes cifrados, lo que el denunciante decide mostrar. */
  @Column({ type: "text", nullable: true })
  evidence!: string | null;

  @Column({
    type: "enum",
    enum: ReportStatus,
    enumName: "member_report_status",
    default: ReportStatus.OPEN,
  })
  status!: ReportStatus;

  @Column({ type: "uuid", nullable: true })
  resolvedByAdminAccountId!: string | null;

  @Column({ type: "text", nullable: true })
  resolution!: string | null;

  @Column({ type: "timestamptz", nullable: true })
  resolvedAt!: Date | null;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;
}

@Entity("member_blocks")
export class MemberBlock {
  @PrimaryColumn({ type: "uuid" })
  blockerId!: string;

  @PrimaryColumn({ type: "uuid" })
  blockedId!: string;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;
}
