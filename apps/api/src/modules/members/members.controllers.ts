import {
  BadRequestException,
  Body,
  ConflictException,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Put,
  Query,
  Req,
  Res,
  UnauthorizedException,
  UseGuards,
} from "@nestjs/common";
import type { FastifyReply } from "fastify";

import { validateDto } from "../../common/validation/validate-dto";
import { validateMemberImage } from "../../common/validation/file-validation";
import { AdminAuditService } from "../admin-security/admin-audit.service";
import type {
  AdminRequest,
  AuthenticatedAdminContext,
} from "../admin-security/admin-security.types";
import { AdminAuth } from "../admin-security/decorators/admin-auth.decorator";
import { AdminAuthGuard } from "../admin-security/guards/admin-auth.guard";
import { AdminOriginGuard } from "../admin-security/guards/admin-origin.guard";
import { RootDeviceGuard } from "../admin-security/guards/root-device.guard";
import { RootRoleGuard } from "../admin-security/guards/root-role.guard";
import { AdminMembersService } from "./admin-members.service";
import { AreaMiembrosService, EtapaGuard, RequiereFuncion } from "./area-miembros";
import { FeedService, MAX_POST_IMAGES, type FeedFilter } from "./feed.service";
import {
  AllowMustChangePassword,
  AllowPendingMember,
  CurrentMember,
  MemberAuthGuard,
  MemberAuthService,
  type MemberContext,
  type MemberRequest,
} from "./member-auth";
import { MemberNotificationsService } from "./member-notifications.service";
import { lanzarRechazo, MemberRateLimitService } from "./member-rate-limit";
import { LIMITES } from "./members.limits";
import { correoOculto, normalizeEmail } from "./members.rules";
import {
  AdminDecideDto,
  AdminListMembersQuery,
  BodyDto,
  ChangePasswordDto,
  CheckCodeDto,
  CommentDto,
  AreaStageDto,
  CreateInvitationDto,
  CreatePostDto,
  HidePostDto,
  LoginMemberDto,
  NewUpdateDto,
  PasswordDto,
  PushTokenDto,
  ReadNotificationsDto,
  RegisterMemberDto,
  ReportDto,
  ResolveReportDto,
  UpdateProfileDto,
  UpdateSettingsDto,
  UrgentDecisionDto,
} from "./members.dto";
import { ReportStatus } from "./members.entities";
import { MembersService } from "./members.service";

const uuid = new ParseUUIDPipe({ version: "4" });

function viewerOf(ctx: MemberContext) {
  return { memberId: ctx.member.id, churchId: ctx.member.churchId };
}

/* ───────────────────────── Entrada ───────────────────────── */

@Controller("m/auth")
export class MemberAuthController {
  constructor(
    private readonly auth: MemberAuthService,
    private readonly members: MembersService,
    private readonly limites: MemberRateLimitService,
  ) {}

  /**
   * Revisa una invitación antes de llenar el registro: de qué iglesia es, a
   * nombre de quién y una pista del correo al que se envió. Ya no hay lista
   * de iglesias para elegir: la entrada es solo por invitación personal.
   */
  @Post("check-code")
  @HttpCode(200)
  async checkCode(
    @Body() dto: CheckCodeDto,
    @Req() req: MemberRequest,
    @Res({ passthrough: true }) reply: FastifyReply,
  ) {
    // Los códigos tienen unos 59 bits: adivinarlos sigue siendo imposible con
    // este tope, y un grupo grande en el mismo wifi ya no se queda por fuera.
    await this.limites.consumir(LIMITES.codigo(req.ip), reply);
    const code = await this.auth.validCode(dto.code);
    return {
      churchId: code.churchId,
      churchName: await this.members.churchName(code.churchId),
      displayName: code.displayName ?? "",
      emailHint: code.email ? correoOculto(code.email) : null,
    };
  }

  /**
   * Registro. Si el correo ya tiene cuenta y la contraseña es la suya, entra
   * a esa cuenta; si no coincide, 409 con un mensaje que no confirma nada.
   * Esos choques tienen su propio tope por conexión y cuentan como intentos
   * fallidos de ingreso: el registro no sirve para adivinar correos ni
   * contraseñas.
   */
  @Post("register")
  async register(
    @Body() dto: RegisterMemberDto,
    @Req() req: MemberRequest,
    @Res({ passthrough: true }) reply: FastifyReply,
  ) {
    await this.limites.consumir(LIMITES.registro(req.ip), reply);
    const tomado = LIMITES.registroConCorreoTomado(req.ip);
    const choques = await this.limites.consultar(tomado);
    if (choques) lanzarRechazo(choques, reply);
    const ingreso = LIMITES.ingreso(normalizeEmail(dto.email), req.ip);
    const espera = await this.limites.esperaPendiente(ingreso);
    if (espera) lanzarRechazo(espera, reply);

    let r: Awaited<ReturnType<MemberAuthService["register"]>>;
    try {
      r = await this.auth.register({
        displayName: dto.displayName,
        email: dto.email,
        password: dto.password,
        phone: dto.phone,
        code: dto.code,
        device: { deviceName: dto.deviceName, platform: dto.platform },
      });
    } catch (e) {
      if (e instanceof ConflictException) {
        await this.limites.revisar(tomado);
        await this.limites.anotarFallo(ingreso);
      }
      throw e;
    }
    if (r.reingreso) {
      await this.limites.limpiar(ingreso.ambito, [ingreso.dimensiones[0]]);
    }
    return {
      token: r.token,
      joinedWithCode: r.joinedWithCode,
      member: await this.members.me(r.member),
    };
  }

  /**
   * Ingreso. Solo cuentan los fallos, y la espera crece con cada uno (ver
   * LIMITES.ingreso). Ya no hay bloqueo duro por correo: alguien desde otra
   * conexión no puede dejar a la dueña de la cuenta por fuera.
   */
  @Post("login")
  @HttpCode(200)
  async login(
    @Body() dto: LoginMemberDto,
    @Req() req: MemberRequest,
    @Res({ passthrough: true }) reply: FastifyReply,
  ) {
    const politica = LIMITES.ingreso(normalizeEmail(dto.email), req.ip);
    const espera = await this.limites.esperaPendiente(politica);
    if (espera) lanzarRechazo(espera, reply);
    try {
      const r = await this.auth.login(dto.email, dto.password, {
        deviceName: dto.deviceName,
        platform: dto.platform,
      });
      // Entró bien: se borran los fallos de este correo desde esta conexión.
      await this.limites.limpiar(politica.ambito, [politica.dimensiones[0]]);
      return { token: r.token, member: await this.members.me(r.member) };
    } catch (e) {
      if (e instanceof UnauthorizedException)
        await this.limites.anotarFallo(politica);
      throw e;
    }
  }

  @Post("logout")
  @HttpCode(204)
  @UseGuards(MemberAuthGuard)
  @AllowPendingMember()
  @AllowMustChangePassword()
  async logout(@CurrentMember() ctx: MemberContext) {
    // Cierra la sesión, borra sus tokens de push y corta su canal del chat.
    await this.auth.logout(ctx.session.id);
  }
}

/* ───────────────────────── Mi cuenta ───────────────────────── */

@Controller("m/me")
@UseGuards(MemberAuthGuard)
export class MemberMeController {
  constructor(
    private readonly auth: MemberAuthService,
    private readonly members: MembersService,
    private readonly notifications: MemberNotificationsService,
    private readonly limites: MemberRateLimitService,
    private readonly area: AreaMiembrosService,
  ) {}

  /**
   * Cada revisión de la contraseña (cambiarla, borrar la cuenta) pasa por
   * aquí ANTES de bcrypt: 5 por persona y 20 por conexión cada 15 minutos,
   * con un solo conteo para las dos rutas. Antes no tenían límite: con una
   * cuenta recién creada se podía saturar la API a punta de bcrypt, y con
   * una sesión robada adivinar la contraseña sin fin.
   */
  private limitarClave(
    ctx: MemberContext,
    req: MemberRequest,
    reply: FastifyReply,
  ) {
    return this.limites.consumir(
      LIMITES.claveDeCuenta(ctx.member.id, req.ip),
      reply,
    );
  }

  @Get()
  @AllowPendingMember()
  @AllowMustChangePassword()
  me(@CurrentMember() ctx: MemberContext) {
    return this.members.me(ctx.member);
  }

  /** La etapa vigente del área y lo que habilita (la app se adapta a esto). */
  @Get("area")
  @AllowMustChangePassword()
  estadoArea() {
    return this.area.estado();
  }

  @Patch()
  update(@CurrentMember() ctx: MemberContext, @Body() dto: UpdateProfileDto) {
    return this.members.updateProfile(ctx.member, dto);
  }

  @Put("settings")
  settings(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: UpdateSettingsDto,
  ) {
    return this.members.updateSettings(ctx.member, {
      privacy: dto.privacy as never,
      notificationPrefs: dto.notificationPrefs as never,
    });
  }

  @Post("photo")
  async photo(@CurrentMember() ctx: MemberContext, @Req() req: MemberRequest) {
    let foto: { buffer: Buffer; mimetype: string; filename: string } | null =
      null;
    for await (const part of req.parts()) {
      if (part.type === "file" && part.fieldname === "photo") {
        foto = {
          buffer: await part.toBuffer(),
          mimetype: part.mimetype,
          filename: part.filename,
        };
      } else if (part.type === "file") {
        await part.toBuffer();
      }
    }
    if (!foto) throw new BadRequestException("Elige una foto.");
    validateMemberImage(foto);
    return this.members.setPhoto(ctx.member, foto.buffer);
  }

  @Delete("photo")
  @HttpCode(204)
  async removePhoto(@CurrentMember() ctx: MemberContext) {
    await this.members.removePhoto(ctx.member);
  }

  @Post("password")
  @HttpCode(204)
  @AllowMustChangePassword()
  async password(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: ChangePasswordDto,
    @Req() req: MemberRequest,
    @Res({ passthrough: true }) reply: FastifyReply,
  ) {
    await this.limitarClave(ctx, req, reply);
    await this.auth.changePassword(
      ctx.member,
      dto.currentPassword,
      dto.newPassword,
      ctx.session.id,
    );
  }

  /* ─────────── Sesiones abiertas (teléfonos donde entré) ─────────── */

  @Get("sessions")
  @AllowPendingMember()
  sessions(@CurrentMember() ctx: MemberContext) {
    return this.auth.listSessions(ctx.member.id, ctx.session.id);
  }

  /** Cierra los demás teléfonos (este sigue abierto). */
  @Post("sessions/revoke-others")
  @HttpCode(200)
  @AllowPendingMember()
  async revokeOthers(@CurrentMember() ctx: MemberContext) {
    return {
      revoked: await this.auth.revokeAll(ctx.member.id, ctx.session.id),
    };
  }

  @Delete("sessions/:id")
  @AllowPendingMember()
  async revokeSession(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
  ) {
    await this.auth.revokeSession(ctx.member.id, id);
    return { ok: true };
  }

  /** Borrar la cuenta (exigido por Apple y Google). */
  @Delete()
  @HttpCode(204)
  @AllowPendingMember()
  async remove(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: PasswordDto,
    @Req() req: MemberRequest,
    @Res({ passthrough: true }) reply: FastifyReply,
  ) {
    await this.limitarClave(ctx, req, reply);
    await this.auth.verifyPassword(ctx.member, dto.password);
    await this.members.deleteAccount(ctx.member);
  }

  @Post("push-tokens")
  @HttpCode(204)
  async pushToken(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: PushTokenDto,
  ) {
    await this.notifications.registerToken(
      ctx.member.id,
      ctx.session.id,
      dto.token,
      dto.platform,
    );
  }

  @Get("notifications")
  async notificationsList(
    @CurrentMember() ctx: MemberContext,
    @Query("before") before?: string,
  ) {
    const [items, unread] = await Promise.all([
      this.notifications.list(ctx.member.id, before),
      this.notifications.unreadCount(ctx.member.id),
    ]);
    return { items, unread };
  }

  @Get("notifications/unread-count")
  async unread(@CurrentMember() ctx: MemberContext) {
    return { unread: await this.notifications.unreadCount(ctx.member.id) };
  }

  @Post("notifications/read")
  @HttpCode(204)
  async read(
    @CurrentMember() ctx: MemberContext,
    @Body() dto: ReadNotificationsDto,
  ) {
    await this.notifications.markRead(
      ctx.member.id,
      dto.all ? "all" : (dto.ids ?? []),
    );
  }
}

/* ───────────────────────── Hermanos y muro ───────────────────────── */

@Controller("m")
@UseGuards(MemberAuthGuard, EtapaGuard)
export class MemberCommunityController {
  constructor(
    private readonly members: MembersService,
    private readonly feed: FeedService,
    private readonly limites: MemberRateLimitService,
  ) {}

  @Get("directory")
  @RequiereFuncion("directorio")
  directory(
    @CurrentMember() ctx: MemberContext,
    @Query("q") q?: string,
    @Query("churchId") churchId?: string,
    @Query("offset") offset?: string,
  ) {
    return this.members.directory(viewerOf(ctx), {
      q: q?.slice(0, 80),
      churchId:
        churchId && /^[0-9a-f-]{36}$/i.test(churchId) ? churchId : undefined,
      offset: Number(offset) || 0,
    });
  }

  @Get("members/:id")
  @RequiereFuncion("directorio")
  profile(@CurrentMember() ctx: MemberContext, @Param("id", uuid) id: string) {
    return this.members.profile(viewerOf(ctx), id);
  }

  @Get("members/:id/posts")
  @RequiereFuncion("muroYOracion")
  memberPosts(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
    @Query("before") before?: string,
  ) {
    return this.feed.feed(viewerOf(ctx), { authorId: id, before });
  }

  @Put("members/:id/block")
  @RequiereFuncion("denunciasYBloqueos")
  @HttpCode(204)
  async block(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
  ) {
    await this.members.block(ctx.member.id, id);
  }

  @Delete("members/:id/block")
  @RequiereFuncion("denunciasYBloqueos")
  @HttpCode(204)
  async unblock(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
  ) {
    await this.members.unblock(ctx.member.id, id);
  }

  @Get("blocks")
  @RequiereFuncion("denunciasYBloqueos")
  blocks(@CurrentMember() ctx: MemberContext) {
    return this.members.listBlocked(viewerOf(ctx));
  }

  /** Silenciar en el muro (no es bloquear: el chat y el perfil siguen). */
  @Put("members/:id/mute")
  @RequiereFuncion("denunciasYBloqueos")
  mute(@CurrentMember() ctx: MemberContext, @Param("id", uuid) id: string) {
    return this.members.mute(ctx.member.id, id);
  }

  @Delete("members/:id/mute")
  @RequiereFuncion("denunciasYBloqueos")
  unmute(@CurrentMember() ctx: MemberContext, @Param("id", uuid) id: string) {
    return this.members.unmute(ctx.member.id, id);
  }

  @Get("mutes")
  @RequiereFuncion("denunciasYBloqueos")
  mutes(@CurrentMember() ctx: MemberContext) {
    return this.members.listMuted(viewerOf(ctx));
  }

  @Get("feed")
  @RequiereFuncion("muroYOracion")
  feedList(
    @CurrentMember() ctx: MemberContext,
    @Query("filter") filter?: string,
    @Query("before") before?: string,
  ) {
    const f = ["all", "prayers", "posts", "church"].includes(filter ?? "")
      ? (filter as FeedFilter)
      : "all";
    return this.feed.feed(viewerOf(ctx), { filter: f, before });
  }

  @Get("prayers/urgent")
  @RequiereFuncion("muroYOracion")
  urgent(@CurrentMember() ctx: MemberContext) {
    return this.feed.urgent(viewerOf(ctx));
  }

  @Post("posts")
  @RequiereFuncion("muroYOracion")
  async create(@CurrentMember() ctx: MemberContext, @Req() req: MemberRequest) {
    // Antes de leer el formulario (fotos incluidas).
    await this.limites.consumir(LIMITES.publicar(ctx.member.id));
    const campos: Record<string, unknown> = {};
    const fotos: Array<{ buffer: Buffer; mimetype: string; filename: string }> =
      [];
    for await (const part of req.parts()) {
      if (part.type === "file") {
        const buffer = await part.toBuffer();
        if (part.fieldname === "images") {
          fotos.push({
            buffer,
            mimetype: part.mimetype,
            filename: part.filename,
          });
        }
      } else {
        campos[part.fieldname] = part.value;
      }
    }
    if (fotos.length > MAX_POST_IMAGES) {
      throw new BadRequestException(
        `Hasta ${MAX_POST_IMAGES} fotos por publicación.`,
      );
    }
    fotos.forEach(validateMemberImage);
    const dto = await validateDto(CreatePostDto, {
      ...campos,
      requestUrgent:
        campos.requestUrgent === "true" || campos.requestUrgent === true,
    });
    return this.feed.create(ctx.member, {
      id: dto.id,
      kind: dto.kind,
      body: dto.body,
      visibility: dto.visibility,
      requestUrgent: dto.requestUrgent,
      images: fotos.map((f) => f.buffer),
    });
  }

  @Get("posts/:id")
  @RequiereFuncion("muroYOracion")
  detail(@CurrentMember() ctx: MemberContext, @Param("id", uuid) id: string) {
    return this.feed.detail(viewerOf(ctx), id);
  }

  @Patch("posts/:id")
  @RequiereFuncion("muroYOracion")
  edit(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
    @Body() dto: BodyDto,
  ) {
    return this.feed.edit(ctx.member, id, dto.body);
  }

  @Delete("posts/:id")
  @RequiereFuncion("muroYOracion")
  @HttpCode(204)
  async remove(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
  ) {
    await this.feed.remove(ctx.member, id);
  }

  /** "Actualización de: (motivo)". */
  @Post("posts/:id/updates")
  @RequiereFuncion("muroYOracion")
  async addUpdate(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
    @Body() dto: NewUpdateDto,
  ) {
    await this.limites.consumir(LIMITES.publicar(ctx.member.id));
    return this.feed.addUpdate(ctx.member, id, dto.body, dto.id);
  }

  @Put("posts/:id/pray")
  @RequiereFuncion("muroYOracion")
  async pray(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
  ) {
    await this.limites.consumir(LIMITES.reaccionar(ctx.member.id));
    return this.feed.pray(ctx.member, id, true);
  }

  @Delete("posts/:id/pray")
  @RequiereFuncion("muroYOracion")
  async unpray(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
  ) {
    await this.limites.consumir(LIMITES.reaccionar(ctx.member.id));
    return this.feed.pray(ctx.member, id, false);
  }

  @Put("posts/:id/amen")
  @RequiereFuncion("muroYOracion")
  async amen(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
  ) {
    await this.limites.consumir(LIMITES.reaccionar(ctx.member.id));
    return this.feed.amen(ctx.member, id, true);
  }

  @Delete("posts/:id/amen")
  @RequiereFuncion("muroYOracion")
  async unamen(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
  ) {
    await this.limites.consumir(LIMITES.reaccionar(ctx.member.id));
    return this.feed.amen(ctx.member, id, false);
  }

  @Post("posts/:id/comments")
  @RequiereFuncion("muroYOracion")
  async comment(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
    @Body() dto: CommentDto,
  ) {
    await this.limites.consumir(LIMITES.comentar(ctx.member.id));
    return this.feed.comment(ctx.member, id, dto.body, dto.id);
  }

  @Delete("comments/:id")
  @RequiereFuncion("muroYOracion")
  @HttpCode(204)
  async removeComment(
    @CurrentMember() ctx: MemberContext,
    @Param("id", uuid) id: string,
  ) {
    await this.feed.removeComment(ctx.member, id);
  }

  @Post("reports")
  @RequiereFuncion("denunciasYBloqueos")
  @HttpCode(204)
  async report(@CurrentMember() ctx: MemberContext, @Body() dto: ReportDto) {
    await this.limites.consumir(LIMITES.denunciar(ctx.member.id));
    await this.feed.report(ctx.member, dto);
  }
}

/* ───────────────────────── Administración ───────────────────────── */

@Controller("admin/members")
@UseGuards(AdminOriginGuard, AdminAuthGuard)
export class AdminMembersController {
  constructor(
    private readonly service: AdminMembersService,
    private readonly audit: AdminAuditService,
    private readonly area: AreaMiembrosService,
  ) {}

  private log(
    req: AdminRequest,
    actor: AuthenticatedAdminContext,
    actionType: string,
    targetId: string,
    description: string,
  ) {
    return this.audit.log({
      actorAdminAccountId: actor.account.id,
      actorDeviceId: actor.device.id,
      actionType,
      targetType: "MEMBER",
      targetId,
      description,
      ip: req.ip ?? null,
      userAgent:
        typeof req.headers["user-agent"] === "string"
          ? req.headers["user-agent"]
          : "",
    });
  }

  @Get("summary")
  summary(@AdminAuth() actor: AuthenticatedAdminContext) {
    return this.service.summary(actor);
  }

  @Get()
  list(
    @AdminAuth() actor: AuthenticatedAdminContext,
    @Query() q: AdminListMembersQuery,
  ) {
    return this.service.list(actor, q);
  }

  @Post(":id/decision")
  @HttpCode(200)
  async decide(
    @AdminAuth() actor: AuthenticatedAdminContext,
    @Param("id", uuid) id: string,
    @Body() dto: AdminDecideDto,
    @Req() req: AdminRequest,
  ) {
    const r = await this.service.decide(actor, id, dto.action);
    await this.log(
      req,
      actor,
      `MEMBER_${dto.action.toUpperCase()}`,
      id,
      `Hermano: ${dto.action}`,
    );
    return r;
  }

  @Post(":id/reset-password")
  @HttpCode(200)
  async resetPassword(
    @AdminAuth() actor: AuthenticatedAdminContext,
    @Param("id", uuid) id: string,
    @Req() req: AdminRequest,
  ) {
    const r = await this.service.resetPassword(actor, id);
    await this.log(
      req,
      actor,
      "MEMBER_PASSWORD_RESET",
      id,
      "Contraseña temporal para un hermano",
    );
    return r;
  }

  /* ─────────── Invitaciones personales (Secretaría General) ─────────── */

  @Get("invitations")
  invitations(
    @AdminAuth() actor: AuthenticatedAdminContext,
    @Query("churchId") churchId?: string,
  ) {
    return this.service.listInvitations(
      actor,
      churchId && /^[0-9a-f-]{36}$/i.test(churchId) ? churchId : undefined,
    );
  }

  @Post("invitations")
  async createInvitation(
    @AdminAuth() actor: AuthenticatedAdminContext,
    @Body() dto: CreateInvitationDto,
    @Req() req: AdminRequest,
  ) {
    const r = await this.service.createInvitation(actor, dto);
    await this.log(
      req,
      actor,
      "MEMBER_INVITATION_CREATED",
      r.id,
      `Invitación al área de miembros para ${r.displayName} (${r.churchName})`,
    );
    return r;
  }

  @Delete("invitations/:id")
  @HttpCode(204)
  async revokeInvitation(
    @AdminAuth() actor: AuthenticatedAdminContext,
    @Param("id", uuid) id: string,
    @Req() req: AdminRequest,
  ) {
    await this.service.revokeInvitation(actor, id);
    await this.log(
      req,
      actor,
      "MEMBER_INVITATION_REVOKED",
      id,
      "Invitación al área de miembros revocada",
    );
  }

  /* ─────────────────── Etapa del área de miembros ─────────────────── */

  /** La etapa vigente: la ve cualquier administrador de hermanos. */
  @Get("area")
  verArea() {
    return this.area.paraElPanel();
  }

  /**
   * Abrir (o cerrar) una etapa. Lo decide la Junta y lo registra la cuenta
   * principal desde su dispositivo principal, con la nota de la decisión.
   */
  @Put("area")
  @UseGuards(RootRoleGuard, RootDeviceGuard)
  async setArea(
    @AdminAuth() actor: AuthenticatedAdminContext,
    @Body() dto: AreaStageDto,
    @Req() req: AdminRequest,
  ) {
    const r = await this.area.cambiar(dto.stage, dto.note, actor.account.id);
    await this.audit.log({
      actorAdminAccountId: actor.account.id,
      actorDeviceId: actor.device.id,
      actionType: "MEMBER_AREA_STAGE_CHANGED",
      targetType: "MEMBER_AREA",
      targetId: null,
      description: `Área de miembros en etapa ${r.etapa}: ${dto.note.trim().slice(0, 200)}`,
      ip: req.ip ?? null,
      userAgent:
        typeof req.headers["user-agent"] === "string"
          ? req.headers["user-agent"]
          : "",
    });
    return r;
  }

  @Get("urgent")
  urgent(@AdminAuth() actor: AuthenticatedAdminContext) {
    return this.service.urgentRequests(actor);
  }

  @Post("posts/:id/urgent")
  @HttpCode(200)
  async decideUrgent(
    @AdminAuth() actor: AuthenticatedAdminContext,
    @Param("id", uuid) id: string,
    @Body() dto: UrgentDecisionDto,
    @Req() req: AdminRequest,
  ) {
    const r = await this.service.decideUrgent(actor, id, dto.approve);
    await this.log(
      req,
      actor,
      dto.approve ? "PRAYER_URGENT_APPROVED" : "PRAYER_URGENT_REJECTED",
      id,
      "Oración urgente",
    );
    return r;
  }

  @Get("confidential")
  confidential(@AdminAuth() actor: AuthenticatedAdminContext) {
    return this.service.confidential(actor);
  }

  @Post("posts/:id/hidden")
  @HttpCode(204)
  async hide(
    @AdminAuth() actor: AuthenticatedAdminContext,
    @Param("id", uuid) id: string,
    @Body() dto: HidePostDto,
    @Req() req: AdminRequest,
  ) {
    await this.service.setPostHidden(actor, id, dto.hidden, dto.reason);
    await this.log(
      req,
      actor,
      dto.hidden ? "MEMBER_POST_HIDDEN" : "MEMBER_POST_UNHIDDEN",
      id,
      dto.hidden ? "Publicación ocultada" : "Publicación visible de nuevo",
    );
  }

  @Get("reports")
  reports(
    @AdminAuth() actor: AuthenticatedAdminContext,
    @Query("status") status?: string,
  ) {
    const s = Object.values(ReportStatus).includes(status as ReportStatus)
      ? (status as ReportStatus)
      : ReportStatus.OPEN;
    return this.service.listReports(actor, s);
  }

  @Post("reports/:id/resolve")
  @HttpCode(204)
  async resolve(
    @AdminAuth() actor: AuthenticatedAdminContext,
    @Param("id", uuid) id: string,
    @Body() dto: ResolveReportDto,
    @Req() req: AdminRequest,
  ) {
    await this.service.resolveReport(actor, id, dto.action, dto.note);
    await this.log(
      req,
      actor,
      `MEMBER_REPORT_${dto.action}`,
      id,
      "Denuncia resuelta",
    );
  }
}
