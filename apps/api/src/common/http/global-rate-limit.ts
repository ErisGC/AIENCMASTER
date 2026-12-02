import type { FastifyInstance, FastifyRequest } from "fastify";

/**
 * Freno global y generoso por IP, para toda la API.
 *
 * Cada ruta sensible ya tiene su propio freno (inicio de sesión, registro,
 * soporte, contador de visitas). Este es la red de abajo: corta a quien manda
 * cientos de peticiones por minuto a cualquier ruta (listados, búsquedas,
 * rutas inexistentes) antes de que lleguen a la base de datos.
 *
 * Usa `request.ip`, que ya viene resuelta por el gancho de la IP del proxy de
 * la web (proxy-client-ip.ts): por eso debe registrarse DESPUÉS de ese gancho.
 * Así, quienes entran por la web cuentan cada uno con su IP y no todos con la
 * IP de salida de Vercel.
 *
 * Quedan fuera el canal en vivo del chat (una conexión larga que el teléfono
 * reabre al volver la red) y las cargas de archivos, que ya tienen sus propios
 * límites por ruta.
 */
export const MENSAJE_LIMITE_GLOBAL =
  "Demasiadas peticiones desde tu conexión. Espera un momento e intenta de nuevo.";

export const LIMITE_GLOBAL_POR_DEFECTO = 600;

const VENTANA_MS = 60 * 1000;
const MAX_IPS_SEGUIDAS = 100_000;

/** Rutas (método + patrón) que no cuentan para el freno global. */
export const RUTAS_FUERA_DEL_LIMITE_GLOBAL: ReadonlySet<string> = new Set([
  // Canal en vivo del chat de hermanos (SSE).
  "GET /m/chat/stream",
  // Cargas de archivos: cada una tiene sus propios límites y frenos.
  "POST /support/guest/start",
  "POST /support/guest/conversations/:id/messages",
  "POST /admin/support/conversations",
  "POST /admin/support/conversations/:id/messages",
  "POST /admin/support/inbox/:id/messages",
  "POST /admin/announcements",
  "POST /admin/churches/:churchId/announcements",
  "POST /admin/churches/:churchId/studies",
  "POST /admin/churches",
  "PATCH /admin/churches/:id",
  "POST /admin/churches/:churchId/directors",
  "PATCH /admin/directors/:id",
  "POST /admin/reports/:id/documents",
  "POST /admin/report-uploads/:id",
  "POST /admin/me/photo",
  "POST /admin/site/backgrounds",
  "POST /m/me/photo",
  "POST /m/posts",
  "POST /m/chat/media",
]);

export function fueraDelLimiteGlobal(
  req: Pick<FastifyRequest, "method" | "routeOptions">,
): boolean {
  const ruta = req.routeOptions?.url;
  return !!ruta && RUTAS_FUERA_DEL_LIMITE_GLOBAL.has(`${req.method} ${ruta}`);
}

/** Lee el tope de la variable de entorno (0 lo apaga). */
export function limiteGlobalDesdeEntorno(valor: string | undefined): number {
  const crudo = (valor ?? "").trim();
  if (crudo === "") return LIMITE_GLOBAL_POR_DEFECTO;
  const n = Number(crudo);
  return Number.isInteger(n) && n >= 0 ? n : LIMITE_GLOBAL_POR_DEFECTO;
}

export function registrarLimiteGlobal(
  app: Pick<FastifyInstance, "addHook">,
  opciones: {
    maxPorMinuto: number;
    excluir?: (req: FastifyRequest) => boolean;
  },
): void {
  const tope = opciones.maxPorMinuto;
  if (!(tope > 0)) return;
  const ventanas = new Map<string, { inicio: number; n: number }>();
  let ultimoBarrido = 0;

  app.addHook("onRequest", (req, reply, done) => {
    if (req.method === "OPTIONS" || opciones.excluir?.(req)) {
      done();
      return;
    }
    const ahora = Date.now();
    const ip = req.ip ?? "?";
    let v = ventanas.get(ip);
    if (!v || ahora - v.inicio >= VENTANA_MS) {
      v = { inicio: ahora, n: 0 };
      ventanas.delete(ip);
      ventanas.set(ip, v);
    }
    v.n++;

    // Memoria acotada: se barren las ventanas vencidas una vez por minuto y,
    // si aun así hay demasiadas IPs, se descartan las más antiguas.
    if (ahora - ultimoBarrido >= VENTANA_MS) {
      ultimoBarrido = ahora;
      for (const [clave, w] of ventanas) {
        if (ahora - w.inicio >= VENTANA_MS) ventanas.delete(clave);
      }
    }
    while (ventanas.size > MAX_IPS_SEGUIDAS) {
      const masVieja = ventanas.keys().next().value;
      if (masVieja === undefined) break;
      ventanas.delete(masVieja);
    }

    if (v.n > tope) {
      const espera = Math.max(
        1,
        Math.ceil((v.inicio + VENTANA_MS - ahora) / 1000),
      );
      void reply.code(429).header("Retry-After", String(espera)).send({
        statusCode: 429,
        error: "Too Many Requests",
        message: MENSAJE_LIMITE_GLOBAL,
      });
      return;
    }
    done();
  });
}
