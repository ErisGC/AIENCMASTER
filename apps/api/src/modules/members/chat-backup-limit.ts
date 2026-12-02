import type { NestFastifyApplication } from "@nestjs/platform-fastify";
import type {
  FastifyReply,
  FastifyRequest,
  onRequestAsyncHookHandler,
  onResponseAsyncHookHandler,
  RouteOptions,
} from "fastify";

import { MAX_BACKUP_CHARS } from "./chat.controller";
import { claveTemporalVencida, MemberAuthService } from "./member-auth";
import { MemberRateLimitService, type Rechazo } from "./member-rate-limit";
import { MemberStatus } from "./members.entities";
import { LIMITES } from "./members.limits";

/** Ruta del respaldo cifrado del chat (el único cuerpo JSON grande de la API). */
const RUTA_RESPALDO = "/m/chat/backup";

/** El respaldo más grande que acepta el DTO, más el sobre JSON `{"blob":"…","password":"…"}`. */
export const LIMITE_CUERPO_RESPALDO = MAX_BACKUP_CHARS + 64 * 1024;

/** Subidas grandes a la vez en todo el proceso (cada una ocupa decenas de MB). */
export const MAX_RESPALDOS_A_LA_VEZ = 3;

/** Una subida que no termina en este tiempo se corta y libera su turno. */
export const TIEMPO_MAX_SUBIDA_MS = 10 * 60 * 1000;

type ConTurno = FastifyRequest & { liberarRespaldo?: () => void };

function responder(
  reply: FastifyReply,
  status: number,
  cuerpo: { code?: string; message: string },
  reintentarEn?: number,
) {
  if (reintentarEn) reply.header("Retry-After", String(reintentarEn));
  return reply.code(status).send({ statusCode: status, ...cuerpo });
}

function demasiados(reply: FastifyReply, r: Rechazo) {
  return responder(reply, 429, { message: r.mensaje }, r.reintentarEn);
}

/**
 * Fastify corta todo cuerpo JSON de más de 1 MiB con un 413 antes de que
 * llegue a Nest. El respaldo del chat trae todos los mensajes cifrados en
 * base64 y pasa de 1 MiB con unos pocos miles de mensajes, así que el tope se
 * sube SOLO para `PUT /m/chat/backup`; el resto de la API sigue con 1 MiB.
 *
 * Como Fastify lee y parsea el cuerpo antes de que corra la guardia de Nest,
 * todo lo que decide si vale la pena recibirlo se revisa aquí, en
 * `onRequest`, antes de leer un solo byte:
 * - sesión vigente (401);
 * - cuenta ACTIVA: una cuenta pendiente se crea con una sola petición y antes
 *   bastaba para hacerle leer al servidor 20 MB por intento (403);
 * - sin contraseña temporal pendiente de cambiar (403);
 * - sin el límite de la contraseña del respaldo agotado, y dentro del cupo de
 *   subidas por hora (429);
 * - una subida a la vez por persona y pocas en todo el proceso (429).
 * La guardia de siempre vuelve a revisar después.
 *
 * Debe llamarse antes de `app.listen()`, que es cuando Nest registra las
 * rutas en Fastify.
 */
export function ampliarLimiteDelRespaldo(app: NestFastifyApplication) {
  const fastify = app.getHttpAdapter().getInstance();
  /** memberId → liberar su turno. */
  const enCurso = new Map<string, () => void>();

  const exigirSesion: onRequestAsyncHookHandler = async (
    req: FastifyRequest,
    reply: FastifyReply,
  ) => {
    const header = req.headers.authorization ?? "";
    const token = header.startsWith("Bearer ") ? header.slice(7).trim() : "";
    const ctx = token ? await app.get(MemberAuthService).resolve(token) : null;
    if (!ctx) {
      return responder(reply, 401, {
        code: "MEMBER_SESSION_INVALID",
        message: "Tu sesión terminó. Vuelve a entrar.",
      });
    }
    const m = ctx.member;
    if (m.status !== MemberStatus.ACTIVE) {
      return responder(reply, 403, {
        code: `MEMBER_${m.status}`,
        message:
          m.status === MemberStatus.PENDING
            ? "Tu iglesia todavía no aprueba tu solicitud."
            : "Tu cuenta no puede guardar copias del chat.",
      });
    }
    if (m.mustChangePassword) {
      return claveTemporalVencida(m)
        ? responder(reply, 401, {
            code: "MEMBER_SESSION_INVALID",
            message:
              "Esa contraseña temporal venció. Pide una nueva a tu pastor.",
          })
        : responder(reply, 403, {
            code: "MEMBER_MUST_CHANGE_PASSWORD",
            message: "Crea tu nueva contraseña para seguir.",
          });
    }

    const limites = app.get(MemberRateLimitService);
    const clave = await limites.consultar(
      LIMITES.claveDeRespaldo(m.id, req.ip),
    );
    if (clave) return demasiados(reply, clave);
    const subida = await limites.revisar(LIMITES.subidaDeRespaldo(m.id));
    if (subida) return demasiados(reply, subida);

    if (enCurso.has(m.id) || enCurso.size >= MAX_RESPALDOS_A_LA_VEZ) {
      return responder(
        reply,
        429,
        {
          code: "BACKUP_BUSY",
          message: "Ya se está guardando una copia. Intenta en un momento.",
        },
        30,
      );
    }
    let libre = false;
    // Un cuerpo que llega a cuentagotas no puede quedarse con el turno.
    const reloj = setTimeout(() => {
      liberar();
      req.raw.destroy();
    }, TIEMPO_MAX_SUBIDA_MS);
    reloj.unref();
    const liberar = () => {
      if (libre) return;
      libre = true;
      clearTimeout(reloj);
      if (enCurso.get(m.id) === liberar) enCurso.delete(m.id);
    };
    enCurso.set(m.id, liberar);
    (req as ConTurno).liberarRespaldo = liberar;
    reply.raw.once("close", liberar);
  };

  const soltarTurno: onResponseAsyncHookHandler = (req) => {
    (req as ConTurno).liberarRespaldo?.();
    return Promise.resolve();
  };

  const comoLista = <T>(h: T | T[] | undefined): T[] =>
    h ? (Array.isArray(h) ? h : [h]) : [];

  fastify.addHook("onRoute", (route: RouteOptions) => {
    const metodos = Array.isArray(route.method) ? route.method : [route.method];
    if (route.url !== RUTA_RESPALDO || !metodos.includes("PUT")) return;
    route.bodyLimit = LIMITE_CUERPO_RESPALDO;
    route.onRequest = [...comoLista(route.onRequest), exigirSesion];
    route.onResponse = [...comoLista(route.onResponse), soltarTurno];
  });
}
