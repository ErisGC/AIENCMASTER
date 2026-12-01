import {
  BadRequestException,
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  MessageEvent,
  Param,
  ParseUUIDPipe,
  Patch,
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

import { ChatService } from "./chat.service";
import {
  CurrentMember,
  MemberAuthGuard,
  type MemberContext,
  type MemberRequest,
} from "./member-auth";
import { MUTE_DURATIONS, type MuteDuration } from "./members.rules";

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

export class BackupDto {
  @IsString()
  @MaxLength(MAX_BACKUP_CHARS)
  blob!: string;
}

export class MuteDto {
  @IsIn(MUTE_DURATIONS)
  duration!: MuteDuration;
}

/* ───────────────────────── Rutas ───────────────────────── */

@Controller("m/chat")
@UseGuards(MemberAuthGuard)
export class ChatController {
  constructor(private readonly chat: ChatService) {}

  private device(ctx: MemberContext) {
    return this.chat.deviceOfSession(ctx.session.id);
  }

  @Put("device")
  registerDevice(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: RegisterDeviceDto,
  ) {
    return this.chat.registerDevice(ctx.member, ctx.session.id, dto);
  }

  @Post("device/prekeys")
  async addPreKeys(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: PreKeysDto,
  ) {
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

  /** Claves públicas de los teléfonos de un hermano (para cifrarle). */
  @Get("members/:id/devices")
  async bundles(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
  ) {
    return this.chat.bundles(ctx.member, id, await this.device(ctx));
  }

  @Get()
  list(@CurrentMember() ctx: MemberContext) {
    return this.chat.list(ctx.member);
  }

  @Post("direct/:memberId")
  direct(
    @CurrentMember() ctx: MemberContext,
    @Param("memberId", uuid) memberId: string,
  ) {
    return this.chat.direct(ctx.member, memberId);
  }

  @Post("groups")
  createGroup(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: CreateGroupDto,
  ) {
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

  /** Foto, audio o documento YA CIFRADO en el teléfono. */
  @Post("media")
  async media(@Req() req: MemberRequest) {
    let datos: Buffer | null = null;
    for await (const part of req.parts()) {
      if (part.type === "file" && part.fieldname === "file")
        datos = await part.toBuffer();
      else if (part.type === "file") await part.toBuffer();
    }
    if (!datos || datos.length === 0)
      throw new BadRequestException("Falta el archivo.");
    if (datos.length > 25 * 1024 * 1024)
      throw new BadRequestException("El archivo puede pesar hasta 25 MB.");
    return this.chat.uploadEncrypted(datos);
  }

  @Put("backup")
  @HttpCode(204)
  async putBackup(@CurrentMember() ctx: MemberContext, @Body() dto: BackupDto) {
    await this.chat.putBackup(ctx.member.id, dto.blob);
  }

  @Get("backup")
  getBackup(@CurrentMember() ctx: MemberContext) {
    return this.chat.getBackup(ctx.member.id);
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
  addMembers(
    @CurrentMember() ctx: MemberContext,
    @Param("chatId", uuid) chatId: string,
    @Body() dto: MemberIdsDto,
  ) {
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
