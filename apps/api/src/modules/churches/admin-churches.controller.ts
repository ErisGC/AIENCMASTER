import {
  Controller,
  Delete,
  Get,
  NotFoundException,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Req,
  UseGuards,
} from "@nestjs/common";

import { validateDto } from "../../common/validation/validate-dto";
import {
  MAX_IMAGE_BYTES,
  esImagenPermitida,
  validateChurchImage,
  verifyMagicBytes,
} from "../../common/validation/file-validation";
import { leerMultipart } from "../../common/validation/multipart-reader";
import { AdminAuditService } from "../admin-security/admin-audit.service";
import { AdminAuth } from "../admin-security/decorators/admin-auth.decorator";
import type {
  AuthenticatedAdminContext,
  AdminRequest,
} from "../admin-security/admin-security.types";
import { AdminAuthGuard } from "../admin-security/guards/admin-auth.guard";
import { AdminOriginGuard } from "../admin-security/guards/admin-origin.guard";
import { RootDeviceGuard } from "../admin-security/guards/root-device.guard";
import { RootRoleGuard } from "../admin-security/guards/root-role.guard";
import { GlobalPermissionsGuard } from "../admin-security/permissions/global-permissions.guard";
import { RequireGlobalPermission } from "../admin-security/permissions/require-permission.decorator";
import {
  ChurchPermission,
  GlobalPermission,
} from "../admin-security/permissions/permission.enums";
import { PermissionsService } from "../admin-security/permissions/permissions.service";
import { ChurchesService } from "./churches.service";
import { CreateChurchDto } from "./dto/create-church.dto";
import { UpdateChurchDto } from "./dto/update-church.dto";

type IncomingFile = {
  filename: string;
  mimetype: string;
  buffer: Buffer;
};

function toBool(value: unknown): boolean | undefined {
  if (value === undefined || value === null || value === "") return undefined;

  const normalized =
    typeof value === "string" ||
    typeof value === "number" ||
    typeof value === "boolean"
      ? String(value).toLowerCase()
      : undefined;

  if (!normalized) return undefined;
  if (normalized === "true" || normalized === "1" || normalized === "on")
    return true;
  if (normalized === "false" || normalized === "0" || normalized === "off")
    return false;
  return undefined;
}

function toNumber(value: unknown): number | undefined {
  if (value === undefined || value === null || value === "") return undefined;

  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : undefined;
}

function toInt(value: unknown): number | undefined {
  const parsed = toNumber(value);
  return parsed === undefined ? undefined : Math.trunc(parsed);
}

function normalizeOptionalText(
  value: string | undefined,
  emptyValue: null | undefined = undefined,
) {
  if (value === undefined) return undefined;

  const normalized = value.trim();
  return normalized || emptyValue;
}

/**
 * Formulario de una iglesia: hasta dos imágenes (principal y portada) de
 * 10 MB, revisadas mientras llegan, y unos pocos campos de texto. Antes se
 * guardaba en memoria cualquier archivo de cualquier campo bajo los topes
 * globales antes de mirar nada.
 */
async function leerFormularioDeIglesia(req: AdminRequest) {
  const { campos, archivos } = await leerMultipart(req, {
    maxArchivos: 2,
    maxBytesArchivo: MAX_IMAGE_BYTES,
    maxCampos: 20,
    maxBytesCampo: 8 * 1024,
    camposDeArchivo: ["mainImage", "coverImage"],
    topePorTipo: (mime) => (esImagenPermitida(mime) ? MAX_IMAGE_BYTES : null),
    firmaValida: (cabecera, mime) => verifyMagicBytes(cabecera, mime),
    mensajes: {
      tipoNoPermitido: (mime) =>
        `Solo se permiten imágenes para las iglesias (recibido: ${mime || "desconocido"}).`,
      archivoGrande: (nombre) =>
        nombre
          ? `La imagen ${nombre} excede el tamaño máximo (10 MB).`
          : "Una de las imágenes excede el tamaño máximo (10 MB).",
      demasiadosArchivos: "Solo se admiten la imagen principal y la portada.",
    },
  });
  const files: { mainImage?: IncomingFile; coverImage?: IncomingFile } = {};
  for (const a of archivos) {
    const incoming: IncomingFile = {
      filename: a.filename,
      mimetype: a.mimetype,
      buffer: a.buffer,
    };
    if (a.fieldname === "mainImage") files.mainImage = incoming;
    if (a.fieldname === "coverImage") files.coverImage = incoming;
  }
  return { rawFields: campos, files };
}

@Controller("admin/churches")
@UseGuards(AdminOriginGuard, AdminAuthGuard, GlobalPermissionsGuard)
export class AdminChurchesController {
  constructor(
    private readonly service: ChurchesService,
    private readonly auditService: AdminAuditService,
    private readonly permissions: PermissionsService,
  ) {}

  /**
   * Todas las iglesias, con los campos privados (asistencia promedio,
   * identificadores de Cloudinary, datos de una ficha reducida) sólo para
   * quien gestiona todas las iglesias o para las iglesias asignadas. Antes
   * cualquier administrador recibía la fila completa de todas; los clientes
   * filtraban, pero el JSON ya llevaba todo.
   */
  @Get()
  async findAll(@AdminAuth() actor: AuthenticatedAdminContext) {
    // La proyección la hace el servicio: de las iglesias ajenas sale lo
    // público, y de las inactivas apenas el nombre y la ciudad.
    if (this.veTodo(actor)) return this.service.findAllForAdmin(null);
    const propias = await this.permissions.getAssignedChurchIds(actor.account);
    return this.service.findAllForAdmin(new Set(propias));
  }

  /**
   * Ficha completa: solo de las iglesias propias, salvo para quien gestiona
   * todas. Antes cualquier administrador abría la de cualquier iglesia.
   */
  @Get(":id")
  async findOne(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    if (!this.veTodo(actor)) {
      const propias = await this.permissions.getAssignedChurchIds(
        actor.account,
      );
      if (!propias.includes(id)) {
        throw new NotFoundException("Church not found");
      }
    }
    return this.service.findByIdForAdmin(id);
  }

  private veTodo(actor: AuthenticatedAdminContext): boolean {
    return this.permissions.hasGlobalPermission(
      actor.account,
      GlobalPermission.MANAGE_CHURCHES,
    );
  }

  /**
   * Crear y borrar iglesias es de la cuenta principal desde su dispositivo
   * principal, como siempre lo ofreció el panel. Antes la API dejaba hacerlo a
   * cualquiera con "Gestionar iglesias", aunque ni la web ni la app lo
   * mostraban; borrar una iglesia se lleva sus informes y su contenido.
   */
  @Post()
  @UseGuards(RootRoleGuard, RootDeviceGuard)
  @RequireGlobalPermission(GlobalPermission.MANAGE_CHURCHES)
  async create(
    @Req() req: AdminRequest,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    const { rawFields, files } = await leerFormularioDeIglesia(req);

    const payload: Record<string, unknown> = {
      ...rawFields,
      name: (rawFields.name ?? "").trim(),
      city: (rawFields.city ?? "").trim(),
      mapsLat: toNumber(rawFields.mapsLat),
      mapsLng: toNumber(rawFields.mapsLng),
      avgAttendance: toInt(rawFields.avgAttendance),
    };

    const address = normalizeOptionalText(rawFields.address);
    if (address !== undefined) payload.address = address;

    const mapsUrl = normalizeOptionalText(rawFields.mapsUrl);
    if (mapsUrl !== undefined) payload.mapsUrl = mapsUrl;

    const active = toBool(rawFields.isActive);
    if (active !== undefined) payload.isActive = active;

    const sede = toBool(rawFields.isHeadquarters);
    if (sede !== undefined) payload.isHeadquarters = sede;
    const reducida = toBool(rawFields.limitedProfile);
    if (reducida !== undefined) payload.limitedProfile = reducida;

    const dto = await validateDto(CreateChurchDto, payload);
    if (files.mainImage) validateChurchImage(files.mainImage);
    if (files.coverImage) validateChurchImage(files.coverImage);
    const church = await this.service.create(dto, files);

    await this.auditService.log({
      actorAdminAccountId: actor.account.id,
      actorDeviceId: actor.device.id,
      actionType: "CHURCH_CREATED",
      targetType: "CHURCH",
      targetId: church.id,
      description: `Iglesia creada: ${church.name}`,
      ip: req.ip ?? null,
      userAgent:
        typeof req.headers["user-agent"] === "string"
          ? req.headers["user-agent"]
          : "",
    });

    return church;
  }

  @Patch(":id")
  async update(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Req() req: AdminRequest,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    // Autorización: o eres gestor global de iglesias, o tienes el permiso
    // por-iglesia EDIT_CHURCH_INFO sobre ESTA iglesia. Sin esto, cualquier
    // admin autenticado podía editar cualquier iglesia (IDOR).
    const gestorGlobal = this.permissions.hasGlobalPermission(
      actor.account,
      GlobalPermission.MANAGE_CHURCHES,
    );
    if (!gestorGlobal) {
      await this.permissions.assertChurchPermission(
        actor.account,
        id,
        ChurchPermission.EDIT_CHURCH_INFO,
      );
    }

    const { rawFields, files } = await leerFormularioDeIglesia(req);

    const payload: Record<string, unknown> = { ...rawFields };

    if (rawFields.city !== undefined) payload.city = rawFields.city.trim();

    const address = normalizeOptionalText(rawFields.address, null);
    if (address !== undefined) payload.address = address;

    const mapsUrl = normalizeOptionalText(rawFields.mapsUrl, null);
    if (mapsUrl !== undefined) payload.mapsUrl = mapsUrl;

    if (rawFields.mapsLat !== undefined) {
      payload.mapsLat =
        rawFields.mapsLat === "" ? null : toNumber(rawFields.mapsLat);
    }

    if (rawFields.mapsLng !== undefined) {
      payload.mapsLng =
        rawFields.mapsLng === "" ? null : toNumber(rawFields.mapsLng);
    }

    if (rawFields.avgAttendance !== undefined) {
      payload.avgAttendance =
        rawFields.avgAttendance === "" ? null : toInt(rawFields.avgAttendance);
    }

    // El nombre (es el de registro) y si la iglesia está activa los cambia
    // solo quien gestiona todas las iglesias. Con "Editar información" un
    // encargado podía renombrar su iglesia o sacarla del portal.
    delete payload.name;
    delete payload.isActive;
    if (gestorGlobal) {
      if (rawFields.name !== undefined) payload.name = rawFields.name.trim();
      const active = toBool(rawFields.isActive);
      if (active !== undefined) payload.isActive = active;
    }

    // Sede y ficha reducida son decisiones de la Junta o la Asamblea: solo
    // las marca quien gestiona todas las iglesias. Al resto se le ignoran.
    delete payload.isHeadquarters;
    delete payload.limitedProfile;
    if (gestorGlobal) {
      const sede = toBool(rawFields.isHeadquarters);
      if (sede !== undefined) payload.isHeadquarters = sede;
      const reducida = toBool(rawFields.limitedProfile);
      if (reducida !== undefined) payload.limitedProfile = reducida;
    }

    const dto = await validateDto(UpdateChurchDto, payload);
    if (files.mainImage) validateChurchImage(files.mainImage);
    if (files.coverImage) validateChurchImage(files.coverImage);
    const church = await this.service.update(id, dto, files);

    await this.auditService.log({
      actorAdminAccountId: actor.account.id,
      actorDeviceId: actor.device.id,
      actionType: "CHURCH_UPDATED",
      targetType: "CHURCH",
      targetId: church.id,
      description: `Iglesia actualizada: ${church.name}`,
      ip: req.ip ?? null,
      userAgent:
        typeof req.headers["user-agent"] === "string"
          ? req.headers["user-agent"]
          : "",
    });

    return church;
  }

  @Patch(":id/toggle")
  @RequireGlobalPermission(GlobalPermission.MANAGE_CHURCHES)
  async toggleActive(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Req() req: AdminRequest,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    const church = await this.service.toggleActive(id);

    await this.auditService.log({
      actorAdminAccountId: actor.account.id,
      actorDeviceId: actor.device.id,
      actionType: "CHURCH_TOGGLED",
      targetType: "CHURCH",
      targetId: church.id,
      description: `Estado de iglesia actualizado: ${church.name}`,
      ip: req.ip ?? null,
      userAgent:
        typeof req.headers["user-agent"] === "string"
          ? req.headers["user-agent"]
          : "",
      metadata: { isActive: church.isActive },
    });

    return church;
  }

  @Delete(":id")
  @UseGuards(RootRoleGuard, RootDeviceGuard)
  @RequireGlobalPermission(GlobalPermission.MANAGE_CHURCHES)
  async remove(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Req() req: AdminRequest,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    const result = await this.service.remove(id);

    await this.auditService.log({
      actorAdminAccountId: actor.account.id,
      actorDeviceId: actor.device.id,
      actionType: "CHURCH_DELETED",
      targetType: "CHURCH",
      targetId: id,
      description: "Iglesia eliminada",
      ip: req.ip ?? null,
      userAgent:
        typeof req.headers["user-agent"] === "string"
          ? req.headers["user-agent"]
          : "",
    });

    return result;
  }
}
