/**
 * Reglas del proxy /api-proxy (app/api-proxy/[...path]/route.ts).
 *
 * Módulo sin dependencias de Next para poder probarlo aparte.
 */

/**
 * Prefijos de la API que la web llama a través del proxy, con los métodos que
 * usa en cada uno. Se armó revisando cada llamada de app/lib y los componentes:
 *
 * - admin/*: el panel completo (sesión, seguridad, iglesias, informes...).
 * - announcements, churches, events, site: lecturas públicas del portal.
 * - support/guest/*: el chat de soporte del visitante.
 *
 * Todo lo demás queda fuera. En particular /m/* (la app de los hermanos) y
 * /analytics (el medidor de visitas) van directo a la API, nunca por aquí.
 */
const READ_ONLY = ['GET', 'HEAD'] as const;
const ALL_WRITES = ['GET', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE'] as const;

const ALLOWED_ROOTS: Record<string, readonly string[]> = {
  admin: ALL_WRITES,
  announcements: READ_ONLY,
  churches: READ_ONLY,
  events: READ_ONLY,
  site: READ_ONLY,
};

/** Del soporte solo pasa la parte del visitante. */
const SUPPORT_GUEST_METHODS = ['GET', 'HEAD', 'POST'] as const;

/**
 * Un segmento de la ruta: letras, dígitos y - _ ~ . sin empezar por punto.
 * Así no entran "." ni "..", ni "/", "\" o "%" que permitirían salirse del
 * prefijo permitido una vez que fetch normaliza la dirección.
 */
const SAFE_SEGMENT = /^[A-Za-z0-9_~-][A-Za-z0-9._~-]{0,199}$/;

export type ProxyDecision =
  | { ok: true }
  | { ok: false; status: 404 }
  | { ok: false; status: 405; allow: string };

export function checkProxyRequest(
  path: readonly string[] | undefined,
  method: string,
): ProxyDecision {
  if (!Array.isArray(path) || path.length === 0 || path.length > 12) {
    return { ok: false, status: 404 };
  }
  if (!path.every((s) => typeof s === 'string' && SAFE_SEGMENT.test(s))) {
    return { ok: false, status: 404 };
  }

  let allowed: readonly string[] | undefined;
  if (path[0] === 'support') {
    allowed = path[1] === 'guest' && path.length > 2 ? SUPPORT_GUEST_METHODS : undefined;
  } else if (Object.prototype.hasOwnProperty.call(ALLOWED_ROOTS, path[0])) {
    allowed = ALLOWED_ROOTS[path[0]];
  }
  if (!allowed) return { ok: false, status: 404 };

  if (!allowed.includes(method.toUpperCase())) {
    return { ok: false, status: 405, allow: allowed.join(', ') };
  }
  return { ok: true };
}

/**
 * Cabeceras del navegador que no se reenvían a la API.
 *
 * - Las de salto a salto y las que fetch calcula solo.
 * - Las de IP: las escribe quien llama y envenenarían el req.ip de la API.
 *   La IP real viaja firmada en x-aienc-ip (ver client-ip.ts), así que una
 *   x-aienc-ip que mande el cliente se descarta siempre.
 * - x-vercel-*: datos internos de la plataforma (incluido el token OIDC del
 *   proyecto si está activo), que la API no usa y no debe recibir.
 */
const STRIPPED_REQUEST_HEADERS = new Set([
  'connection',
  'keep-alive',
  'proxy-authenticate',
  'proxy-authorization',
  'te',
  'trailer',
  'trailers',
  'transfer-encoding',
  'upgrade',
  'host',
  'content-length',
  'accept-encoding',
  'x-forwarded-for',
  'x-real-ip',
  'forwarded',
  'x-aienc-ip',
  'x-aienc-client-ip',
  'x-aienc-proxy-key',
]);

export function shouldForwardRequestHeader(name: string): boolean {
  const key = name.toLowerCase();
  if (STRIPPED_REQUEST_HEADERS.has(key)) return false;
  if (key.startsWith('x-vercel-')) return false;
  return true;
}

/**
 * Cabeceras de la respuesta de la API que no se copian: las que recalcula
 * Next y las de seguridad que la web pone por su cuenta (next.config.ts), para
 * que no lleguen dos valores distintos (por ejemplo X-Frame-Options SAMEORIGIN
 * de helmet junto al DENY de la web).
 */
const STRIPPED_RESPONSE_HEADERS = new Set([
  'set-cookie',
  'transfer-encoding',
  'content-encoding',
  'content-length',
  'connection',
  'keep-alive',
  'x-frame-options',
  'strict-transport-security',
  'referrer-policy',
  'permissions-policy',
  'content-security-policy',
  'x-content-type-options',
  'x-powered-by',
]);

export function shouldCopyResponseHeader(name: string): boolean {
  return !STRIPPED_RESPONSE_HEADERS.has(name.toLowerCase());
}

export interface ProxiedCookieOptions {
  path?: string;
  maxAge?: number;
  expires?: Date;
  httpOnly?: boolean;
  secure?: boolean;
  sameSite?: 'lax' | 'strict' | 'none';
}

/**
 * Atributos con los que se guardan en el dominio de la web las cookies que
 * manda la API (la sesión del panel y la del equipo de confianza).
 *
 * La API las emite SameSite=None porque, sin proxy, la web y la API están en
 * dominios distintos. Detrás del proxy todo es first-party, así que se
 * guardan Lax (o Strict si la API ya pidió Strict): un sitio ajeno no puede
 * usarlas dentro de un iframe ni en peticiones de fondo. Lax sigue mandándolas
 * al abrir un enlace al panel desde otro sitio (correo, WhatsApp).
 * Siempre HttpOnly (ningún script de la web las lee) y Secure sobre HTTPS.
 */
export function firstPartyCookieOptions(
  options: ProxiedCookieOptions,
  requestIsHttps: boolean,
): ProxiedCookieOptions {
  return {
    ...options,
    httpOnly: true,
    secure: options.secure === true || requestIsHttps,
    sameSite: options.sameSite === 'strict' ? 'strict' : 'lax',
  };
}
