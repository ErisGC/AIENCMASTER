import { Transform, Type } from "class-transformer";
import {
  ArrayMaxSize,
  Equals,
  IsArray,
  IsBoolean,
  IsEmail,
  IsEnum,
  IsIn,
  IsInt,
  IsObject,
  IsOptional,
  IsString,
  IsUUID,
  Matches,
  Max,
  MaxLength,
  Min,
  MinLength,
  ValidateIf,
} from "class-validator";

import { ContrasenaFuerte } from "../admin-security/dto/contrasena-fuerte";
import {
  MemberStatus,
  PostKind,
  PostVisibility,
  ReportTarget,
} from "./members.entities";

const recortar = ({ value }: { value: unknown }) =>
  typeof value === "string" ? value.trim() : value;

/* ───────────────────────── Cuenta ───────────────────────── */

export class RegisterMemberDto {
  @Transform(recortar)
  @IsString()
  @MinLength(2, { message: "Escribe tu nombre completo." })
  @MaxLength(80)
  displayName!: string;

  @Transform(recortar)
  @IsEmail({}, { message: "El correo no es válido." })
  @MaxLength(150)
  email!: string;

  @ContrasenaFuerte()
  password!: string;

  @IsOptional()
  @Transform(recortar)
  @IsString()
  @Matches(/^[+\d][\d\s-]{6,19}$/, { message: "El teléfono no es válido." })
  phone?: string;

  /** La invitación personal que envió la Secretaría General. */
  @IsString({ message: "Escribe el código de tu invitación." })
  @MinLength(4, { message: "Escribe el código de tu invitación." })
  @MaxLength(20)
  code!: string;

  @Equals(true, { message: "Por ahora el área es solo para mayores de edad." })
  adult!: boolean;

  /** Autorización expresa para el tratamiento de datos (Ley 1581 de 2012). */
  @Equals(true, {
    message: "Para entrar debes autorizar el tratamiento de tus datos.",
  })
  acceptTerms!: boolean;

  @IsOptional()
  @IsString()
  @MaxLength(80)
  deviceName?: string;

  @IsOptional()
  @IsIn(["android", "ios", "web"])
  platform?: string;
}

export class LoginMemberDto {
  @Transform(recortar)
  @IsEmail({}, { message: "El correo no es válido." })
  @MaxLength(150)
  email!: string;

  @IsString()
  @MinLength(1)
  @MaxLength(128)
  password!: string;

  @IsOptional()
  @IsString()
  @MaxLength(80)
  deviceName?: string;

  @IsOptional()
  @IsIn(["android", "ios", "web"])
  platform?: string;
}

export class CheckCodeDto {
  @IsString()
  @MaxLength(20)
  code!: string;
}

export class ChangePasswordDto {
  @IsString()
  @MinLength(1)
  @MaxLength(128)
  currentPassword!: string;

  @ContrasenaFuerte()
  newPassword!: string;
}

/** La contraseña de la cuenta (borrar la cuenta, respaldo del chat). */
export class PasswordDto {
  @IsString()
  @MinLength(1, { message: "Escribe tu contraseña." })
  @MaxLength(128)
  password!: string;
}

export class UpdateProfileDto {
  @IsOptional()
  @Transform(recortar)
  @IsString()
  @MinLength(2)
  @MaxLength(80)
  displayName?: string;

  @IsOptional()
  @ValidateIf((o: UpdateProfileDto) => o.bio !== null)
  @IsString()
  @MaxLength(300)
  bio?: string | null;

  @IsOptional()
  @ValidateIf((o: UpdateProfileDto) => o.phone !== null && o.phone !== "")
  @IsString()
  @Matches(/^[+\d][\d\s-]{6,19}$/, { message: "El teléfono no es válido." })
  phone?: string | null;

}

export class UpdateSettingsDto {
  @IsOptional()
  @IsObject()
  privacy?: Record<string, unknown>;

  @IsOptional()
  @IsObject()
  notificationPrefs?: Record<string, unknown>;
}

export class PushTokenDto {
  @IsString()
  @MinLength(10)
  @MaxLength(4096)
  token!: string;

  @IsIn(["android", "ios"])
  platform!: string;
}

export class ReadNotificationsDto {
  @IsOptional()
  @IsArray()
  @ArrayMaxSize(200)
  @IsUUID("4", { each: true })
  ids?: string[];

  @IsOptional()
  @IsBoolean()
  all?: boolean;
}

/* ───────────────────────── Muro ───────────────────────── */

/** Campos de una publicación nueva (llegan por multipart, con las fotos). */
export class CreatePostDto {
  /**
   * Id que genera el teléfono una vez por publicación: si la respuesta se
   * pierde y la app reintenta, no se duplica la publicación ni sus fotos.
   */
  @IsOptional()
  @IsUUID("4")
  id?: string;

  @IsIn([PostKind.POST, PostKind.PRAYER])
  kind!: PostKind.POST | PostKind.PRAYER;

  @IsString()
  @MaxLength(5000)
  body!: string;

  @IsEnum(PostVisibility)
  visibility!: PostVisibility;

  @IsOptional()
  @IsBoolean()
  requestUrgent?: boolean;
}

export class BodyDto {
  @IsString()
  @MinLength(1)
  @MaxLength(5000)
  body!: string;
}

/** "Actualización de: (motivo)", con el mismo id opcional del teléfono. */
export class NewUpdateDto extends BodyDto {
  @IsOptional()
  @IsUUID("4")
  id?: string;
}

export class CommentDto {
  @IsOptional()
  @IsUUID("4")
  id?: string;

  @IsString()
  @MinLength(1)
  @MaxLength(2000)
  body!: string;
}

export const REPORT_REASONS = [
  "OFENSIVO",
  "ACOSO",
  "SPAM",
  "CONTENIDO_SEXUAL",
  "VIOLENCIA",
  "SUPLANTACION",
  "OTRO",
] as const;

export class ReportDto {
  @IsEnum(ReportTarget)
  targetType!: ReportTarget;

  @IsUUID("4")
  targetId!: string;

  @IsIn(REPORT_REASONS)
  reason!: string;

  @IsOptional()
  @IsString()
  @MaxLength(1000)
  details?: string;

  @IsOptional()
  @IsString()
  @MaxLength(4000)
  evidence?: string;
}

/* ───────────────────────── Administración ───────────────────────── */

export class AdminListMembersQuery {
  @IsOptional()
  @IsEnum(MemberStatus)
  status?: MemberStatus;

  @IsOptional()
  @IsUUID("4")
  churchId?: string;

  @IsOptional()
  @IsString()
  @MaxLength(80)
  q?: string;
}

export class AdminDecideDto {
  @IsIn(["approve", "reject", "suspend", "reactivate"])
  action!: "approve" | "reject" | "suspend" | "reactivate";
}

/** Invitación personal: una persona, su correo y su iglesia. */
export class CreateInvitationDto {
  @IsUUID("4")
  churchId!: string;

  @Transform(recortar)
  @IsString()
  @MinLength(2, { message: "Escribe el nombre completo de la persona." })
  @MaxLength(80)
  displayName!: string;

  @Transform(recortar)
  @IsEmail({}, { message: "El correo no es válido." })
  @MaxLength(150)
  email!: string;

  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(30)
  expiresInDays!: number;
}

export class UrgentDecisionDto {
  @IsBoolean()
  approve!: boolean;
}

export class ResolveReportDto {
  @IsIn(["DISMISS", "HIDE", "SUSPEND"])
  action!: "DISMISS" | "HIDE" | "SUSPEND";

  @IsOptional()
  @IsString()
  @MaxLength(300)
  note?: string;
}

export class HidePostDto {
  @IsBoolean()
  hidden!: boolean;

  @IsOptional()
  @IsString()
  @MaxLength(300)
  reason?: string;
}

/** Abrir o cerrar una etapa del área de miembros (decisión de la Junta). */
export class AreaStageDto {
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(4)
  stage!: number;

  @Transform(recortar)
  @IsString()
  @MinLength(5, {
    message: "Anota la decisión de la Junta que respalda el cambio (acta y fecha).",
  })
  @MaxLength(500)
  note!: string;
}
