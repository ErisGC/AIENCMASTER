import {
  BadRequestException,
  Body,
  Controller,
  Get,
  Headers,
  HttpException,
  HttpStatus,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Query,
  Req,
  UseGuards,
} from "@nestjs/common";

import {
  MAX_IMAGE_BYTES,
  ValidatableFile,
  esAudioPermitido,
  formatoDeImagen,
  pareceAudio,
} from "../../common/validation/file-validation";
import {
  leerMultipart,
  type ReglasLectura,
} from "../../common/validation/multipart-reader";
import { AdminRateLimitService } from "../admin-security/admin-rate-limit.service";
import { AdminAuth } from "../admin-security/decorators/admin-auth.decorator";
import type {
  AdminRequest,
  AuthenticatedAdminContext,
} from "../admin-security/admin-security.types";
import { AdminAuthGuard } from "../admin-security/guards/admin-auth.guard";
import { AdminOriginGuard } from "../admin-security/guards/admin-origin.guard";
import { SupportConversationStatus } from "./support-conversation.entity";
import { SupportService } from "./support.service";

const MB = 1024 * 1024;

/* ── Reglas de los adjuntos ──────────────────────────────────────────────── */

/**
 * Administradores autenticados: capturas y notas de voz, hasta 5 por mensaje.
 * Una nota de voz de 10 MB son más de veinte minutos en el formato que graba
 * el navegador.
 */
export const MAX_SUPPORT_FILES = 5;
export const MAX_SUPPORT_AUDIO_BYTES = 10 * MB;

/**
 * Visitantes anónimos: sólo fotos pequeñas (JPG, PNG o WebP), pocas por
 * mensaje. Antes podían subir cinco archivos de hasta 25 MB de cualquier
 * contenido declarado como imagen o audio, y Cloudinary los publicaba tal
 * cual en la cuenta de la organización: alojamiento gratuito para cualquiera
 * y una forma de agotar la cuota de toda la plataforma.
 */
export const MAX_GUEST_FILES = 3;
export const MAX_GUEST_IMAGE_BYTES = 5 * MB;
const GUEST_IMAGE_MIMES = new Set([
  "image/jpeg",
  "image/jpg",
  "image/png",
  "image/webp",
]);
const GUEST_IMAGE_FORMATOS = new Set(["jpeg", "png", "webp"]);
const ADMIN_IMAGE_MIMES = new Set([...GUEST_IMAGE_MIMES, "image/gif"]);

function formatoPermitidoAdmin(mime: string): boolean {
  return esAudioPermitido(mime) || ADMIN_IMAGE_MIMES.has(mime);
}

/**
 * Campos de texto del formulario: name, subject, body y token. El mensaje
 * admite 4000 caracteres (12 KB en UTF-8 como mucho).
 */
const CAMPOS_SOPORTE = { maxCampos: 6, maxBytesCampo: 16 * 1024 };

/** El contenido de cada archivo debe ser de la familia que declara. */
function firmaSoporte(cabecera: Buffer, mimetype: string): boolean {
  if (esAudioPermitido(mimetype)) return pareceAudio(cabecera);
  return formatoDeImagen(cabecera) !== null;
}

function reglasAdmin(): ReglasLectura {
  return {
    maxArchivos: MAX_SUPPORT_FILES,
    maxBytesArchivo: Math.max(MAX_IMAGE_BYTES, MAX_SUPPORT_AUDIO_BYTES),
    ...CAMPOS_SOPORTE,
    camposDeArchivo: ["files"],
    topePorTipo: (mime) =>
      formatoPermitidoAdmin(mime)
        ? esAudioPermitido(mime)
          ? MAX_SUPPORT_AUDIO_BYTES
          : MAX_IMAGE_BYTES
        : null,
    firmaValida: firmaSoporte,
    mensajes: {
      demasiadosArchivos: `Máximo ${MAX_SUPPORT_FILES} archivos por mensaje.`,
      tipoNoPermitido: (mime) =>
        `Sólo se permiten imágenes y audios (recibido: ${mime || "desconocido"}).`,
      firmaInvalida: (nombre) =>
        `El archivo ${nombre} no corresponde al tipo declarado.`,
      campoLargo: "El mensaje es demasiado largo.",
    },
  };
}

function reglasVisitante(antesDeArchivo: () => void): ReglasLectura {
  return {
    maxArchivos: MAX_GUEST_FILES,
    maxBytesArchivo: MAX_GUEST_IMAGE_BYTES,
    ...CAMPOS_SOPORTE,
    camposDeArchivo: ["files"],
    archivoDesconocido: "rechazar",
    topePorTipo: (mime) =>
      GUEST_IMAGE_MIMES.has(mime) ? MAX_GUEST_IMAGE_BYTES : null,
    firmaValida: (cabecera) => {
      const formato = formatoDeImagen(cabecera);
      return formato !== null && GUEST_IMAGE_FORMATOS.has(formato);
    },
    antesDeArchivo,
    mensajes: {
      demasiadosArchivos: `Puedes adjuntar hasta ${MAX_GUEST_FILES} fotos por mensaje.`,
      tipoNoPermitido: () =>
        "Solo puedes adjuntar fotos (JPG, PNG o WebP). Las notas de voz no están disponibles en el portal.",
      archivoGrande: (nombre) =>
        nombre
          ? `La foto ${nombre} supera el máximo de 5 MB.`
          : "Una de las fotos supera el máximo de 5 MB.",
      firmaInvalida: (nombre) => `El archivo ${nombre} no es una foto válida.`,
      campoLargo: "El mensaje es demasiado largo.",
    },
  };
}

/** Archivo ya leído y comprobado, con el nombre del campo descartado. */
function comoValidables(
  archivos: Array<ValidatableFile & { fieldname: string }>,
): ValidatableFile[] {
  return archivos.map(({ filename, mimetype, buffer }) => ({
    filename,
    mimetype,
    buffer,
  }));
}

async function parseMultipart(req: AdminRequest, reglas: ReglasLectura) {
  const { campos, archivos } = await leerMultipart(req, reglas);
  return { fields: campos, files: comoValidables(archivos) };
}

/* ── Cupos del canal anónimo ─────────────────────────────────────────────── */

/** Subidas anónimas en curso en todo el proceso. */
export const MAX_GUEST_UPLOADS_IN_FLIGHT = 4;
/** Subidas anónimas en curso por IP. */
export const MAX_GUEST_UPLOADS_PER_IP = 1;
/** Plazo para recibir un envío anónimo completo. */
export const GUEST_UPLOAD_DEADLINE_MS = 2 * 60 * 1000;

/* ── Público: visitantes del portal ─────────────────────────────────────── */

@Controller("support")
export class PublicSupportController {
  /** Subidas anónimas en curso: en total y por IP. */
  private enVuelo = 0;
  private readonly enVueloPorIp = new Map<string, number>();

  constructor(
    private readonly service: SupportService,
    private readonly rateLimit: AdminRateLimitService,
  ) {}

  /**
   * Freno por dirección IP para los envíos de visitantes.
   *
   * El tope de mensajes por hora del servicio se cuenta contra el token que
   * guarda el navegador, y ese token lo elige quien llama: bastaba con no
   * enviarlo para estrenar identidad y saltarse el límite (y también el
   * bloqueo de una conversación). Como estos endpoints no piden
   * autenticación, hace falta un freno que el cliente no controle.
   *
   * La IP es fiable porque el arranque confía en exactamente un proxy
   * (Railway) y no reenviamos las cabeceras de IP que manda el cliente.
   */
  private enforceIpLimit(req: AdminRequest) {
    this.rateLimit.consume({
      scope: "support-guest",
      windowSeconds: 60 * 60,
      blockSeconds: 15 * 60,
      message:
        "Has enviado demasiados mensajes seguidos. Intenta de nuevo más tarde.",
      dimensions: [
        {
          label: "ip",
          value: req.ip,
          maxAttempts: 20,
        },
      ],
    });
  }

  /** Cupo de fotos por IP: se descuenta antes de leer cada una. */
  private cupoDeFotos(req: AdminRequest) {
    return () =>
      this.rateLimit.consume({
        scope: "support-guest-files",
        windowSeconds: 60 * 60,
        blockSeconds: 60 * 60,
        message:
          "Has enviado demasiadas fotos seguidas. Intenta de nuevo más tarde.",
        dimensions: [{ label: "ip", value: req.ip, maxAttempts: 10 }],
      });
  }

  /**
   * Reserva un lugar para una subida anónima ANTES de leer un solo byte del
   * cuerpo. Sin esto, treinta envíos simultáneos desde una IP (o desde los
   * navegadores de quienes visitaran una página maliciosa) mantenían cientos
   * de megas en memoria a la vez.
   */
  private async conCupo<T>(req: AdminRequest, trabajo: () => Promise<T>) {
    const ip = req.ip ?? "?";
    const deEstaIp = this.enVueloPorIp.get(ip) ?? 0;
    if (
      this.enVuelo >= MAX_GUEST_UPLOADS_IN_FLIGHT ||
      deEstaIp >= MAX_GUEST_UPLOADS_PER_IP
    ) {
      throw new HttpException(
        "El soporte está recibiendo muchos mensajes. Intenta de nuevo en un momento.",
        HttpStatus.SERVICE_UNAVAILABLE,
      );
    }
    this.enVuelo++;
    this.enVueloPorIp.set(ip, deEstaIp + 1);
    try {
      return await trabajo();
    } finally {
      this.enVuelo--;
      const quedan = (this.enVueloPorIp.get(ip) ?? 1) - 1;
      if (quedan <= 0) this.enVueloPorIp.delete(ip);
      else this.enVueloPorIp.set(ip, quedan);
    }
  }

  /**
   * Lee el formulario con plazo: un envío que no termina de llegar en dos
   * minutos se corta y libera su lugar (quien manda gota a gota no retiene
   * memoria ni un cupo indefinidamente).
   */
  private async leerEnvioDeVisitante(req: AdminRequest) {
    let vencido = false;
    const plazo = setTimeout(() => {
      vencido = true;
      req.raw?.destroy();
    }, GUEST_UPLOAD_DEADLINE_MS);
    plazo.unref?.();
    try {
      const datos = await parseMultipart(
        req,
        reglasVisitante(this.cupoDeFotos(req)),
      );
      if (vencido) {
        throw new HttpException(
          "El envío tardó demasiado.",
          HttpStatus.REQUEST_TIMEOUT,
        );
      }
      return datos;
    } finally {
      clearTimeout(plazo);
    }
  }

  /** Abre un hilo. Devuelve el token que el navegador debe guardar. */
  @Post("guest/start")
  async start(@Req() req: AdminRequest) {
    this.enforceIpLimit(req);
    return this.conCupo(req, async () => {
      const { fields, files } = await this.leerEnvioDeVisitante(req);
      return this.service.guestStart({
        name: fields.name ?? "",
        subject: fields.subject ?? "",
        body: fields.body ?? "",
        files,
        existingToken: fields.token ?? null,
      });
    });
  }

  /**
   * Identificador del visitante, de la cabecera y con respaldo en la
   * dirección.
   *
   * Este valor da acceso al historial de quien escribe. En la dirección
   * quedaba registrado en los accesos del servidor, del proxy y de cualquier
   * intermediario, así que quien leyera esos registros podía suplantar a un
   * visitante; por eso el portal lo manda ahora en una cabecera.
   *
   * Se sigue aceptando en la dirección para no dejar tirado a quien tenga el
   * portal viejo cargado en el navegador mientras se despliega. Se puede
   * retirar pasados unos días.
   */
  private guestTokenDe(
    cabecera: string | undefined,
    enDireccion: string | undefined,
  ): string {
    return (cabecera ?? enDireccion ?? "").trim();
  }

  @Get("guest/conversations")
  list(
    @Headers("x-aienc-support-token") tokenCabecera: string | undefined,
    @Query("token") tokenDireccion: string | undefined,
  ) {
    const token = this.guestTokenDe(tokenCabecera, tokenDireccion);
    if (!token) throw new BadRequestException("Falta el identificador.");
    return this.service.guestList(token);
  }

  @Get("guest/conversations/:id")
  thread(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Headers("x-aienc-support-token") tokenCabecera: string | undefined,
    @Query("token") tokenDireccion: string | undefined,
  ) {
    return this.service.threadForAuthor(id, {
      guestToken: this.guestTokenDe(tokenCabecera, tokenDireccion),
    });
  }

  @Post("guest/conversations/:id/messages")
  async reply(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Req() req: AdminRequest,
    @Headers("x-aienc-support-token") tokenCabecera?: string,
  ) {
    this.enforceIpLimit(req);
    // Antes de leer el cuerpo: que el hilo exista, sea de un visitante y no
    // esté bloqueado (y, si el token viene en la cabecera, que sea suyo). Un
    // identificador inventado ya no obliga a recibir archivos.
    await this.service.assertGuestCanReply(id, tokenCabecera?.trim() || null);
    return this.conCupo(req, async () => {
      const { fields, files } = await this.leerEnvioDeVisitante(req);
      return this.service.replyAsAuthor(id, fields.body ?? "", files, {
        guestToken: fields.token ?? tokenCabecera?.trim() ?? null,
      });
    });
  }
}

/* ── Administradores autenticados ───────────────────────────────────────── */

@Controller("admin/support")
@UseGuards(AdminOriginGuard, AdminAuthGuard)
export class AdminSupportController {
  constructor(private readonly service: SupportService) {}

  /** Hilos propios del administrador que consulta. */
  @Get("conversations")
  mine(@AdminAuth() actor: AuthenticatedAdminContext) {
    return this.service.listForAdmin(actor.account);
  }

  @Post("conversations")
  async start(
    @Req() req: AdminRequest,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    const { fields, files } = await parseMultipart(req, reglasAdmin());
    return this.service.adminStart(actor.account, {
      subject: fields.subject ?? "",
      body: fields.body ?? "",
      files,
    });
  }

  @Get("conversations/:id")
  thread(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    return this.service.threadForAuthor(id, { account: actor.account });
  }

  @Post("conversations/:id/messages")
  async reply(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Req() req: AdminRequest,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    const { fields, files } = await parseMultipart(req, reglasAdmin());
    return this.service.replyAsAuthor(id, fields.body ?? "", files, {
      account: actor.account,
    });
  }

  /* ── Bandeja del administrador principal ── */

  @Get("inbox")
  inbox(@AdminAuth() actor: AuthenticatedAdminContext) {
    return this.service.inbox(actor.account);
  }

  /** Contador para el botón flotante y el aviso dentro de la app. */
  @Get("inbox/unread")
  unread(@AdminAuth() actor: AuthenticatedAdminContext) {
    return this.service.unreadCount(actor.account);
  }

  @Get("inbox/:id")
  rootThread(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    return this.service.threadForRoot(actor.account, id);
  }

  @Post("inbox/:id/messages")
  async rootReply(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Req() req: AdminRequest,
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    const { fields, files } = await parseMultipart(req, reglasAdmin());
    return this.service.replyAsRoot(
      actor.account,
      id,
      fields.body ?? "",
      files,
    );
  }

  @Patch("inbox/:id/status")
  setStatus(
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Body() dto: { status?: string },
    @AdminAuth() actor: AuthenticatedAdminContext,
  ) {
    const value = dto?.status;
    if (
      value !== SupportConversationStatus.OPEN &&
      value !== SupportConversationStatus.CLOSED &&
      value !== SupportConversationStatus.BLOCKED
    ) {
      throw new BadRequestException("Estado no válido.");
    }
    return this.service.setStatus(actor.account, id, value);
  }
}
