import {
  BadRequestException,
  Body,
  Controller,
  Delete,
  Get,
  GoneException,
  HttpCode,
  MessageEvent,
  Param,
  ParseUUIDPipe,
  Patch,
  PayloadTooLargeException,
  Post,
  Put,
  Query,
  Req,
  Sse,
  UseGuards,
} from "@nestjs/common";
import { Type } from "class-transformer";
import {
  ArrayMaxSize,
  IsArray,
  IsBase64,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Max,
  MaxLength,
  Min,
  MinLength,
  ValidateNested,
} from "class-validator";
import { map, Observable } from "rxjs";

import { MAX_ARCHIVO_CHAT } from "./chat-media";
import { ChatService } from "./chat.service";
import {
  CurrentMember,
  MemberAuthGuard,
  MemberAuthService,
  type MemberContext,
  type MemberRequest,
} from "./member-auth";
import { lanzarRechazo, MemberRateLimitService } from "./member-rate-limit";
import { LIMITES } from "./members.limits";
import { MUTE_DURATIONS, type MuteDuration } from "./members.rules";
import { EtapaGuard, RequiereFuncion } from "./area-miembros";

const uuid = new ParseUUIDPipe({ version: "4" });

/* ───────────────────────── DTOs ───────────────────────── */

class PreKeyDto {
  @IsInt()
  @Min(0)
  @Max(0x7fffffff)
  id!: number;

  @IsBase64()
  @MaxLength(64)
  publicKey!: string;
}

class SignedPreKeyDto extends PreKeyDto {
  @IsBase64()
  @MaxLength(128)
  signature!: string;
}

export class RegisterDeviceDto {
  @IsBase64()
  @MaxLength(64)
  identityKey!: string;

  @IsBase64()
  @MaxLength(64)
  signingKey!: string;

  @ValidateNested()
  @Type(() => SignedPreKeyDto)
  signedPreKey!: SignedPreKeyDto;

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(200)
  @ValidateNested({ each: true })
  @Type(() => PreKeyDto)
  oneTimePreKeys?: PreKeyDto[];
}

export class PreKeysDto {
  @IsArray()
  @ArrayMaxSize(200)
  @ValidateNested({ each: true })
  @Type(() => PreKeyDto)
  oneTimePreKeys!: PreKeyDto[];
}

export class CreateGroupDto {
  /** Id que genera el teléfono: un reintento devuelve el mismo grupo. */
  @IsOptional()
  @IsUUID("4")
  id?: string;

  @IsString()
  @MinLength(2)
  @MaxLength(80)
  title!: string;

  @IsArray()
  @ArrayMaxSize(500)
  @IsUUID("4", { each: true })
  memberIds!: string[];

  @IsIn(["GROUP", "CHANNEL"])
  kind!: "GROUP" | "CHANNEL";
}

export class TitleDto {
  @IsString()
  @MinLength(2)
  @MaxLength(80)
  title!: string;
}

export class MemberIdsDto {
  @IsArray()
  @ArrayMaxSize(500)
  @IsUUID("4", { each: true })
  memberIds!: string[];
}

export class RoleDto {
  @IsIn(["ADMIN", "MEMBER"])
  role!: "ADMIN" | "MEMBER";
}

class EnvelopeDto {
  @IsUUID("4")
  deviceId!: string;

  @IsString()
  @MaxLength(70000)
  ciphertext!: string;
}

export class SendMessageDto {
  @IsUUID("4")
  id!: string;

  @IsArray()
  @ArrayMaxSize(2000)
  @ValidateNested({ each: true })
  @Type(() => EnvelopeDto)
  envelopes!: EnvelopeDto[];
}

export class AckDto {
  @IsArray()
  @ArrayMaxSize(500)
  @IsUUID("4", { each: true })
  messageIds!: string[];
}

export class ReadDto {
  @IsUUID("4")
  upTo!: string;
}

export class StatusDto {
  @IsArray()
  @ArrayMaxSize(500)
  @IsUUID("4", { each: true })
  messageIds!: string[];
}

/** Tope del respaldo cifrado (ver chat-backup-limit.ts para el cuerpo HTTP). */
export const MAX_BACKUP_CHARS = 20 * 1024 * 1024;

/**
 * Subir el respaldo: el contenido (cifrado en el teléfono, el servidor no lo
 * abre) y la contraseña de la cuenta, para que una sesión robada no pueda
 * pisarlo.
 */
export class BackupDto {
  @IsString()
  @MaxLength(MAX_BACKUP_CHARS)
  blob!: string;

  @IsString()
  @MinLength(1, { message: "Escribe tu contraseña." })
  @MaxLength(128)
  password!: string;
}

/** Descargar el respaldo pide la contraseña de la cuenta. */
export class DownloadBackupDto {
  @IsString()
  @MinLength(1, { message: "Escribe tu contraseña." })
  @MaxLength(128)
  password!: string;
}

const UUID_V4 =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

/** Los errores del lector de formularios, en español y con su código. */
function errorDeSubida(e: unknown): unknown {
  const code = (e as { code?: unknown } | null)?.code;
  if (code === "FST_REQ_FILE_TOO_LARGE")
    return new PayloadTooLargeException("El archivo puede pesar hasta 25 MB.");
  if (
    code === "FST_FILES_LIMIT" ||
    code === "FST_PARTS_LIMIT" ||
    code === "FST_FIELDS_LIMIT"
  )
    return new BadRequestException("Envía un solo archivo por vez.");
  return e;
}

export class MuteDto {
  @IsIn(MUTE_DURATIONS)
  duration!: MuteDuration;
}

/* ───────────────────────── Rutas ───────────────────────── */

/**
 * El chat se abre con la etapa 3 del área de miembros (grupos y canales); los
 * mensajes privados entre dos personas, con la 4. Mientras tanto, todo
 * responde 403 MEMBER_AREA_STAGE_LOCKED.
 */
@Controller("m/chat")
@UseGuards(MemberAuthGuard, EtapaGuard)
@RequiereFuncion("gruposDelChat")
export class ChatController {
  constructor(
    private readonly chat: ChatService,
    private readonly auth: MemberAuthService,
    private readonly limites: MemberRateLimitService,
  ) {}

  private device(ctx: MemberContext) {
    return this.chat.deviceOfSession(ctx.session.id);
  }

  /**
   * La contraseña de la cuenta para el respaldo (subir o descargar): con su
   * propio límite, 5 intentos por hora, contado antes de gastar bcrypt.
   */
  private async claveDelRespaldo(
    ctx: MemberContext,
    password: string,
    req: MemberRequest,
  ) {
    const r = await this.limites.revisar(
      LIMITES.claveDeRespaldo(ctx.member.id, req.ip),
    );
    if (r) lanzarRechazo(r);
    await this.auth.verifyPassword(ctx.member, password);
  }

  @Put("device")
  async registerDevice(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: RegisterDeviceDto,
  ) {
    await this.limites.consumir(LIMITES.registrarTelefono(ctx.member.id));
    return this.chat.registerDevice(
      ctx.member,
      ctx.session.id,
      dto,
      ctx.session.deviceName,
    );
  }

  @Post("device/prekeys")
  async addPreKeys(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: PreKeysDto,
  ) {
    await this.limites.consumir(LIMITES.preclaves(ctx.member.id));
    const d = await this.device(ctx);
    await this.chat.addPreKeys(d, dto.oneTimePreKeys);
    return { oneTimePreKeys: await this.chat.preKeyCount(d) };
  }

  @Get("device/prekeys")
  async preKeyCount(@CurrentMember() ctx: MemberContext) {
    return {
      oneTimePreKeys: await this.chat.preKeyCount(await this.device(ctx)),
    };
  }

  /**
   * Claves públicas de los teléfonos de un hermano (para cifrarle), con la
   * fecha en que se registró cada uno. Solo de quien comparte un chat conmigo.
   */
  @Get("members/:id/devices")
  async bundles(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
  ) {
    await this.limites.consumir(LIMITES.clavesAjenas(ctx.member.id));
    return this.chat.bundles(ctx.member, id, await this.device(ctx));
  }

  @Get()
  list(@CurrentMember() ctx: MemberContext) {
    return this.chat.list(ctx.member);
  }

  @Post("direct/:memberId")
  @RequiereFuncion("mensajesPrivados")
  direct(
    @CurrentMember() ctx: MemberContext,
    @Param("memberId", uuid) memberId: string,
  ) {
    return this.chat.direct(ctx.member, memberId);
  }

  @Post("groups")
  async createGroup(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: CreateGroupDto,
  ) {
    await this.limites.consumir(LIMITES.crearGrupo(ctx.member.id));
    return this.chat.createGroup(ctx.member, dto);
  }

  /** Mis mensajes: en qué quedó cada uno (para ponerse al día). */
  @Get("statuses")
  statuses(
    @CurrentMember() ctx: MemberContext,
    @Query("since") since?: string,
  ) {
    const d = since
      ? new Date(since)
      : new Date(Date.now() - 7 * 24 * 60 * 60 * 1000);
    if (Number.isNaN(d.getTime()))
      throw new BadRequestException("Fecha no válida.");
    return this.chat.myStatuses(ctx.member, d);
  }

  @Post("statuses")
  @HttpCode(200)
  status(@CurrentMember() ctx: MemberContext, @Body() dto: StatusDto) {
    return this.chat.statusOf(ctx.member.id, dto.messageIds);
  }

  @Get("inbox")
  async inbox(@CurrentMember() ctx: MemberContext) {
    return this.chat.inbox(await this.device(ctx));
  }

  @Post("inbox/ack")
  @HttpCode(204)
  async ack(@CurrentMember() ctx: MemberContext, @Body() dto: AckDto) {
    await this.chat.ack(ctx.member, await this.device(ctx), dto.messageIds);
  }

  /** Canal en tiempo real (Server-Sent Events). */
  @Sse("stream")
  async stream(
    @CurrentMember() ctx: MemberContext,
  ): Promise<Observable<MessageEvent>> {
    const d = await this.device(ctx);
    return this.chat
      .stream(ctx.member.id, d)
      .pipe(map((e) => ({ type: e.type, data: e.data })));
  }

  /**
   * Foto, audio o documento YA CIFRADO en el teléfono. Un archivo por
   * petición (campo `file`) y, opcional, el chat al que va (campo `chatId`):
   * si viene, se revisa que la persona esté en ese chat.
   */
  @Post("media")
  async media(@CurrentMember() ctx: MemberContext, @Req() req: MemberRequest) {
    // Todo esto antes de recibir el archivo.
    await this.limites.consumir(LIMITES.archivo(ctx.member.id));
    await this.device(ctx); // solo quien ya tiene el chat activado en este teléfono
    await this.chat.revisarCuota(ctx.member.id);

    let datos: Buffer | null = null;
    let chatId: string | undefined;
    try {
      for await (const part of req.parts({
        limits: { fileSize: MAX_ARCHIVO_CHAT, files: 1, fields: 2, parts: 3 },
      })) {
        if (part.type === "file") {
          const b = await part.toBuffer();
          if (part.fieldname === "file") datos = b;
        } else if (
          part.fieldname === "chatId" &&
          typeof part.value === "string"
        ) {
          chatId = part.value.trim();
        }
      }
    } catch (e) {
      throw errorDeSubida(e);
    }
    if (!datos || datos.length === 0)
      throw new BadRequestException("Falta el archivo.");
    if (chatId !== undefined && !UUID_V4.test(chatId))
      throw new BadRequestException("Ese chat no es válido.");
    return this.chat.uploadEncrypted(
      ctx.member.id,
      datos,
      chatId?.toLowerCase(),
    );
  }

  /** Guarda el respaldo cifrado. Pide la contraseña de la cuenta. */
  @Put("backup")
  @HttpCode(204)
  async putBackup(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: BackupDto,
    @Req() req: MemberRequest,
  ) {
    await this.claveDelRespaldo(ctx, dto.password, req);
    await this.chat.putBackup(ctx.member.id, dto.blob);
  }

  /** Trae el respaldo cifrado. Pide la contraseña de la cuenta. */
  @Post("backup/descargar")
  @HttpCode(200)
  async downloadBackup(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: DownloadBackupDto,
    @Req() req: MemberRequest,
  ) {
    await this.claveDelRespaldo(ctx, dto.password, req);
    return this.chat.downloadBackup(ctx.member, ctx.session.deviceName);
  }

  /**
   * La ruta vieja ya no entrega el respaldo: lo descargaba cualquier sesión
   * sin pedir la contraseña. Las versiones viejas de la app ven el aviso.
   */
  @Get("backup")
  oldBackup(): never {
    throw new GoneException({
      statusCode: 410,
      code: "APP_UPDATE_REQUIRED",
      message: "Actualiza la app para recuperar tu copia del chat.",
    });
  }

  @Get(":chatId")
  detail(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
  ) {
    return this.chat.detail(ctx.member, chatId);
  }

  @Patch(":chatId")
  rename(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
    @Body() dto: TitleDto,
  ) {
    return this.chat.rename(ctx.member, chatId, dto.title);
  }

  @Post(":chatId/members")
  async addMembers(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
    @Body() dto: MemberIdsDto,
  ) {
    await this.limites.consumir(LIMITES.agregarAGrupo(ctx.member.id));
    return this.chat.addMembers(ctx.member, chatId, dto.memberIds);
  }

  @Delete(":chatId/members/:memberId")
  @HttpCode(204)
  async removeMember(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
    @Param("memberId", uuid) memberId: string,
  ) {
    await this.chat.removeMember(ctx.member, chatId, memberId);
  }

  @Put(":chatId/members/:memberId/role")
  @HttpCode(204)
  async setRole(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
    @Param("memberId", uuid) memberId: string,
    @Body() dto: RoleDto,
  ) {
    await this.chat.setRole(ctx.member, chatId, memberId, dto.role);
  }

  /** Silenciar este chat: 8 horas, una semana o siempre. */
  @Put(":chatId/mute")
  mute(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
    @Body() dto: MuteDto,
  ) {
    return this.chat.setMuted(ctx.member, chatId, dto.duration);
  }

  @Delete(":chatId/mute")
  unmute(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
  ) {
    return this.chat.setMuted(ctx.member, chatId, null);
  }

  @Put(":chatId/pin")
  pin(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
  ) {
    return this.chat.setPinned(ctx.member, chatId, true);
  }

  @Delete(":chatId/pin")
  unpin(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
  ) {
    return this.chat.setPinned(ctx.member, chatId, false);
  }

  @Put(":chatId/archive")
  archive(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
  ) {
    return this.chat.setArchived(ctx.member, chatId, true);
  }

  @Delete(":chatId/archive")
  unarchive(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
  ) {
    return this.chat.setArchived(ctx.member, chatId, false);
  }

  @Post(":chatId/messages")
  async send(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
    @Body() dto: SendMessageDto,
  ) {
    await this.limites.consumir(LIMITES.enviarMensaje(ctx.member.id));
    return this.chat.send(
      ctx.member,
      await this.device(ctx),
      chatId,
      dto.id,
      dto.envelopes,
    );
  }

  @Post(":chatId/read")
  @HttpCode(200)
  read(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
    @Body() dto: ReadDto,
  ) {
    return this.chat.read(ctx.member, chatId, dto.upTo);
  }
}
