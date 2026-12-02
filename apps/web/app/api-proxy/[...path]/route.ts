import { NextRequest, NextResponse } from "next/server";

import {
  checkProxyRequest,
  firstPartyCookieOptions,
  shouldCopyResponseHeader,
  shouldForwardRequestHeader,
  type ProxiedCookieOptions,
} from "@/app/lib/api-proxy-policy";
import { CLIENT_IP_HEADER, signedClientIpHeader } from "@/app/lib/client-ip";

/**
 * Proxy interno hacia el backend.
 *
 * Convierte cada Set-Cookie del backend en una cookie first-party del
 * dominio del frontend, usando la API de NextResponse.cookies para
 * garantizar que múltiples cookies se serialicen correctamente (cada
 * una en su propio header HTTP, sin concatenación con coma que rompe
 * el parser del browser cuando hay `Expires=...` con coma).
 *
 * Solo deja pasar las rutas que la web usa (ver api-proxy-policy.ts) y le
 * pasa a la API la IP real del visitante, firmada (ver client-ip.ts).
 */

export const dynamic = "force-dynamic";
export const runtime = "nodejs";

function getBackendUrl(): string {
  const url =
    process.env.API_INTERNAL_URL?.trim() ||
    process.env.NEXT_PUBLIC_API_URL?.trim();
  if (!url) {
    throw new Error(
      "API_INTERNAL_URL o NEXT_PUBLIC_API_URL deben estar configurados",
    );
  }
  return url.replace(/\/$/, "");
}

// Métodos que no modifican estado: no requieren chequeo anti-CSRF.
const CSRF_SAFE_METHODS = new Set(["GET", "HEAD", "OPTIONS"]);

/**
 * Anti-CSRF en el borde del proxy.
 *
 * El proxy reescribe Origin/Referer hacia WEB_ORIGIN para que el backend
 * (AdminOriginGuard) acepte la petición. Eso convierte al proxy en un
 * "confused deputy": si no validamos el origen REAL del navegador aquí,
 * una página maliciosa podría disparar mutaciones con las cookies
 * first-party de la víctima. Las cookies ya se guardan SameSite=Lax, pero
 * esta comprobación sigue cubriendo los envíos desde otros subdominios del
 * mismo sitio y los formularios.
 *
 * Por eso, para métodos que modifican estado exigimos que el Origin (o, en
 * su defecto, el Referer) del request entrante coincida con el propio
 * dominio del proxy. Si no coincide, se rechaza ANTES de reenviar.
 */
function isSameOriginMutation(req: NextRequest, selfOrigin: string): boolean {
  if (CSRF_SAFE_METHODS.has(req.method.toUpperCase())) return true;

  const origin = req.headers.get("origin");
  if (origin !== null && origin.length > 0) {
    return origin === selfOrigin;
  }

  // Sin Origin (algunos navegadores lo omiten en same-origin): caemos al
  // Referer, exigiendo que su origin coincida. Sin ninguno de los dos,
  // rechazamos (fail-closed).
  const referer = req.headers.get("referer");
  if (referer !== null && referer.length > 0) {
    try {
      return new URL(referer).origin === selfOrigin;
    } catch {
      return false;
    }
  }

  return false;
}

interface ParsedCookie {
  name: string;
  value: string;
  options: ProxiedCookieOptions;
}

/**
 * Parsea un único string Set-Cookie como el que devuelve `getSetCookie()`.
 * Ignora a propósito el atributo `Domain=` (queremos que la cookie se
 * asocie al dominio del frontend, no al del backend).
 */
function parseSetCookie(raw: string): ParsedCookie | null {
  const parts = raw.split(";").map((s) => s.trim()).filter(Boolean);
  if (parts.length === 0) return null;

  const head = parts[0];
  const eq = head.indexOf("=");
  if (eq <= 0) return null;
  const name = head.slice(0, eq).trim();
  const value = head.slice(eq + 1).trim();

  const options: ParsedCookie["options"] = {};

  for (let i = 1; i < parts.length; i++) {
    const attr = parts[i];
    const lower = attr.toLowerCase();
    if (lower === "httponly") {
      options.httpOnly = true;
    } else if (lower === "secure") {
      options.secure = true;
    } else if (lower.startsWith("samesite=")) {
      const v = attr.slice("samesite=".length).toLowerCase();
      if (v === "lax" || v === "strict" || v === "none") options.sameSite = v;
    } else if (lower.startsWith("max-age=")) {
      const n = Number(attr.slice("max-age=".length));
      if (Number.isFinite(n)) options.maxAge = n;
    } else if (lower.startsWith("expires=")) {
      const d = new Date(attr.slice("expires=".length));
      if (!Number.isNaN(d.getTime())) options.expires = d;
    } else if (lower.startsWith("path=")) {
      options.path = attr.slice("path=".length);
    }
    // Domain= se ignora intencionalmente.
  }

  return { name, value, options };
}

async function proxy(
  req: NextRequest,
  ctx: { params: Promise<{ path: string[] }> },
): Promise<Response> {
  const { path } = await ctx.params;

  // Solo las rutas y métodos que la web usa. Lo demás (/m/*, /analytics...)
  // se corta aquí, sin llegar a la API.
  const decision = checkProxyRequest(path, req.method);
  if (!decision.ok) {
    if (decision.status === 405) {
      return NextResponse.json(
        { message: "Método no permitido." },
        { status: 405, headers: { Allow: decision.allow } },
      );
    }
    return NextResponse.json({ message: "No encontrado." }, { status: 404 });
  }

  const incomingUrl = new URL(req.url);
  const selfOrigin = `${incomingUrl.protocol}//${incomingUrl.host}`;

  // Anti-CSRF: rechazar mutaciones cross-site ANTES de reescribir el Origin
  // hacia el backend. Sin esto, el proxy anularía el AdminOriginGuard.
  if (!isSameOriginMutation(req, selfOrigin)) {
    return NextResponse.json(
      { message: "Origen de la solicitud no permitido." },
      { status: 403 },
    );
  }

  const target = `${getBackendUrl()}/${path.join("/")}${incomingUrl.search}`;

  const outgoingHeaders = new Headers();
  req.headers.forEach((value, key) => {
    if (!shouldForwardRequestHeader(key)) return;
    outgoingHeaders.set(key, value);
  });

  // IP real del visitante, firmada, solo si PROXY_IP_SECRET está configurado
  // y la plataforma la garantiza (Vercel). La que mande el cliente ya se
  // descartó arriba.
  const clientIp = signedClientIpHeader(req.headers);
  if (clientIp) outgoingHeaders.set(CLIENT_IP_HEADER, clientIp);

  // Forzar Origin/Referer al WEB_ORIGIN para que el AdminOriginGuard
  // del backend acepte la petición.
  // WEB_ORIGIN puede listar varios dominios; al backend se le reenvía el
  // PRIMERO, que es el canónico. Así, entren por el dominio que entren, la
  // petición llega al servidor con un origen que él reconoce.
  const webOrigin =
    process.env.WEB_ORIGIN?.trim().split(",")[0]?.trim() ||
    `${incomingUrl.protocol}//${incomingUrl.host}`;
  outgoingHeaders.set("origin", webOrigin);
  outgoingHeaders.set("referer", webOrigin);

  const hasBody = !["GET", "HEAD"].includes(req.method);
  let bodyBuffer: ArrayBuffer | null = null;
  if (hasBody) {
    bodyBuffer = await req.arrayBuffer();
  }

  let upstream: Response;
  try {
    upstream = await fetch(target, {
      method: req.method,
      headers: outgoingHeaders,
      body: bodyBuffer,
      redirect: "manual",
      cache: "no-store",
    });
  } catch (err) {
    // No exponer el detalle interno (host/stack) al cliente; sólo loguearlo.
    console.error("[api-proxy] upstream error:", err);
    return NextResponse.json(
      { message: "No se pudo contactar el servidor. Intenta de nuevo." },
      { status: 502 },
    );
  }

  // 204, 205 y 304 no llevan cuerpo: pasarle uno (aunque vacío) hace que el
  // constructor de Response lance y el proxy respondía 500.
  const sinCuerpo = [204, 205, 304].includes(upstream.status);
  const responseBuffer = sinCuerpo ? null : await upstream.arrayBuffer();

  const response = new NextResponse(responseBuffer, {
    status: upstream.status,
    statusText: upstream.statusText,
  });

  // Copiar headers normales (sin set-cookie, encoding, length ni las de
  // seguridad que la web ya pone en next.config.ts).
  upstream.headers.forEach((value, key) => {
    if (!shouldCopyResponseHeader(key)) return;
    response.headers.set(key, value);
  });

  // Reescribir cada Set-Cookie como una cookie first-party.
  const upstreamHeaders = upstream.headers as Headers & {
    getSetCookie?: () => string[];
  };
  const rawSetCookies =
    typeof upstreamHeaders.getSetCookie === "function"
      ? upstreamHeaders.getSetCookie()
      : [];

  const requestIsHttps = incomingUrl.protocol === "https:";
  for (const raw of rawSetCookies) {
    const parsed = parseSetCookie(raw);
    if (!parsed) continue;
    response.cookies.set({
      name: parsed.name,
      value: parsed.value,
      ...firstPartyCookieOptions(parsed.options, requestIsHttps),
    });
  }

  return response;
}

type Ctx = { params: Promise<{ path: string[] }> };

export async function GET(req: NextRequest, ctx: Ctx) {
  return proxy(req, ctx);
}
export async function POST(req: NextRequest, ctx: Ctx) {
  return proxy(req, ctx);
}
export async function PUT(req: NextRequest, ctx: Ctx) {
  return proxy(req, ctx);
}
export async function PATCH(req: NextRequest, ctx: Ctx) {
  return proxy(req, ctx);
}
export async function DELETE(req: NextRequest, ctx: Ctx) {
  return proxy(req, ctx);
}
export async function HEAD(req: NextRequest, ctx: Ctx) {
  return proxy(req, ctx);
}
// OPTIONS ya no se reenvía: la web llama al proxy desde su mismo origen, así
// que el navegador nunca manda preflight. Next responde OPTIONS por su cuenta.
