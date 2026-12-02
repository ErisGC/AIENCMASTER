import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  Patch,
  ParseUUIDPipe,
  Post,
  Put,
  Req,
  UseGuards,
} from "@nestjs/common";

import { validateDto } from "../../common/validation/validate-dto";
import { validateUploadedFiles } from "../../common/validation/file-validation";
import {
  leerMultipart,
  reglasDeAnuncio,
} from "../../common/validation/multipart-reader";
import { AdminAuditService } from "../admin-security/admin-audit.service";
import { AdminAuth } from "../admin-security/decorators/admin-auth.decorator";
import type {
  AuthenticatedAdminContext,
  AdminRequest,
} from "../admin-security/admin-security.types";
import { AdminAuthGuard } from "../admin-security/guards/admin-auth.guard";
import { AdminOriginGuard } from "../admin-security/guards/admin-origin.guard";
import { GlobalPermissionsGuard } from "../admin-security/permissions/global-permissions.guard";
import { RequireGlobalPermission } from "../admin-security/permissions/require-permission.decorator";
import { GlobalPermission } from "../admin-security/permissions/permission.enums";
import { AnnouncementsService } from "./announcements.service";
import { CreateAnnouncementDto } from "./dto/create-announcement.dto";
import { UpdateAnnouncementDto } from "./dto/update-announcement.dto";
import { MemberNotificationsService } from "../members/member-notifications.service";

type IncomingFile = {
  filename: string;
  mimetype: string;
  buffer: Buffer;
};

@Controller("admin/announcements")
@UseGuards(AdminOriginGuard, AdminAuthGuard, GlobalPermissionsGuard)
export class AdminAnnouncementsController {
  constructor(
    private readonly service: AnnouncementsService,
    private readonly auditService: AdminAuditService,
    private readonly memberNotifications: MemberNotificationsService,
  ) {}

  // Listado para el panel/app admin. Cualquier admin autenticado puede ver
  // los anuncios globales (sólo crear/editar/eliminar exige permiso).
  @Get()
  findAll() {
    return this.service.findAllForAdmin();
  }

  @Post()
  @RequireGlobalPermission(GlobalPermission.MANAGE_GLOBAL_ANNOUNCEMENTS)
  async create(
    @Req() req: AdminRequest,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    const dto: CreateAnnouncementDto = {
      title: "",
      description: "",
      author: "",
    };

    // Límites propios de esta ruta (20 adjuntos, 50 MB por video, 200 MB en
    // total), revisados mientras llegan los bytes.
    const { campos, archivos } = await leerMultipart(req, reglasDeAnuncio());
    for (const [campo, valor] of Object.entries(campos)) {
      dto[campo as keyof CreateAnnouncementDto] = valor;
    }
    const files: IncomingFile[] = archivos.map(
      ({ filename, mimetype, buffer }) => ({ filename, mimetype, buffer }),
    );

    const validatedDto = await validateDto(CreateAnnouncementDto, dto);
    validateUploadedFiles(files);
    const announcement = await this.service.createWithFiles(
      validatedDto,
      files,
    );

    // Aviso a los hermanos (app), según lo que cada uno quiera recibir.
    this.memberNotifications.notify(
      { everyone: true },
      {
        category: "ANNOUNCEMENTS_GLOBAL",
        title: "Nuevo anuncio de la AIENC",
        body: announcement.title,
        data: { route: "announcement", id: announcement.id },
      },
    );

    await this.auditService.log({
      actorAdminAccountId: actor.account.id,
      actorDeviceId: actor.device.id,
      actionType: "ANNOUNCEMENT_CREATED",
      targetType: "ANNOUNCEMENT",
      targetId: announcement.id,
      description: `Anuncio creado: ${announcement.title}`,
      ip: req.ip ?? null,
      userAgent:
        typeof req.headers["user-agent"] === "string"
          ? req.headers["user-agent"]
          : "",
    });

    return announcement;
  }

  @Put(":id")
  @RequireGlobalPermission(GlobalPermission.MANAGE_GLOBAL_ANNOUNCEMENTS)
  async update(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Body() dto: UpdateAnnouncementDto,
    @Req() req: AdminRequest,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    const announcement = await this.service.update(id, dto);

    await this.auditService.log({
      actorAdminAccountId: actor.account.id,
      actorDeviceId: actor.device.id,
      actionType: "ANNOUNCEMENT_UPDATED",
      targetType: "ANNOUNCEMENT",
      targetId: announcement.id,
      description: `Anuncio actualizado: ${announcement.title}`,
      ip: req.ip ?? null,
      userAgent:
        typeof req.headers["user-agent"] === "string"
          ? req.headers["user-agent"]
          : "",
    });

    return announcement;
  }

  /// Mismo comportamiento que PUT.
  ///
  /// La app móvil edita con PATCH (igual que hace con los anuncios de iglesia,
  /// los informes y los directores), pero aquí sólo existía PUT: la edición
  /// devolvía 404 y, como la app no comprobaba el estado, parecía guardarse.
  /// Se acepta PATCH en el servidor para que también funcione en las versiones
  /// de la app ya instaladas, sin esperar a que actualicen.
  @Patch(":id")
  @RequireGlobalPermission(GlobalPermission.MANAGE_GLOBAL_ANNOUNCEMENTS)
  updateViaPatch(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Body() dto: UpdateAnnouncementDto,
    @Req() req: AdminRequest,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    return this.update(id, dto, req, actor);
  }

  @Delete(":id")
  @RequireGlobalPermission(GlobalPermission.MANAGE_GLOBAL_ANNOUNCEMENTS)
  async remove(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Req() req: AdminRequest,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    const result = await this.service.remove(id);

    await this.auditService.log({
      actorAdminAccountId: actor.account.id,
      actorDeviceId: actor.device.id,
      actionType: "ANNOUNCEMENT_DELETED",
      targetType: "ANNOUNCEMENT",
      targetId: id,
      description: "Anuncio eliminado",
      ip: req.ip ?? null,
      userAgent:
        typeof req.headers["user-agent"] === "string"
          ? req.headers["user-agent"]
          : "",
    });

    return result;
  }
}
