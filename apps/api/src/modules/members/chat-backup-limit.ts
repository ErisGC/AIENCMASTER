import type { NestFastifyApplication } from "@nestjs/platform-fastify";
import type {
  FastifyReply,
  FastifyRequest,
  onRequestAsyncHookHandler,
  RouteOptions,
} from "fastify";

import { MAX_BACKUP_CHARS } from "./chat.controller";
import { MemberAuthService } from "./member-auth";

/** Ruta del respaldo cifrado del chat (el único cuerpo JSON grande de la API). */
const RUTA_RESPALDO = "/m/chat/backup";

/** El respaldo más grande que acepta el DTO, más el sobre JSON `{"blob":"…"}`. */
export const LIMITE_CUERPO_RESPALDO = MAX_BACKUP_CHARS + 64 * 1024;

/**
 * Fastify corta todo cuerpo JSON de más de 1 MiB con un 413 antes de que
 * llegue a Nest. El respaldo del chat trae todos los mensajes cifrados en
 * base64 y pasa de 1 MiB con unos pocos miles de mensajes, así que nunca se
 * podía guardar uno grande aunque el DTO aceptara hasta 20 MB.
 *
 * Aquí se sube el tope SOLO para `PUT /m/chat/backup`; el resto de la API
 * sigue con 1 MiB. Como Fastify lee el cuerpo antes de que corra la guardia
 * de Nest, la misma ruta revisa la sesión en `onRequest` (antes de leer
 * nada): sin una sesión vigente responde 401 y no se recibe ni un byte del
 * cuerpo grande. La guardia de siempre vuelve a revisar después (suspendidos,
 * pendientes).
 *
 * Debe llamarse antes de `app.listen()`, que es cuando Nest registra las
 * rutas en Fastify.
 */
export function ampliarLimiteDelRespaldo(app: NestFastifyApplication) {
  const fastify = app.getHttpAdapter().getInstance();

  const exigirSesion: onRequestAsyncHookHandler = async (
    req: FastifyRequest,
    reply: FastifyReply,
  ) => {
    const header = req.headers.authorization ?? "";
    const token = header.startsWith("Bearer ") ? header.slice(7).trim() : "";
    const ctx = token ? await app.get(MemberAuthService).resolve(token) : null;
    if (!ctx) {
      return reply.code(401).send({
        code: "MEMBER_SESSION_INVALID",
        message: "Tu sesión terminó. Vuelve a entrar.",
      });
    }
  };

  fastify.addHook("onRoute", (route: RouteOptions) => {
    const metodos = Array.isArray(route.method) ? route.method : [route.method];
    if (route.url !== RUTA_RESPALDO || !metodos.includes("PUT")) return;
    route.bodyLimit = LIMITE_CUERPO_RESPALDO;
    const previos = route.onRequest
      ? Array.isArray(route.onRequest)
        ? route.onRequest
        : [route.onRequest]
      : [];
    route.onRequest = [...previos, exigirSesion];
  });
}
