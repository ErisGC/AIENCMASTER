/*
 * Catálogo del monitoreo: a qué categoría pertenece cada acción del historial
 * y cómo se dice en palabras. Lo usan la vista general, la línea de tiempo y
 * el detalle de cada cuenta, así la web y la app muestran lo mismo.
 */

export type Categoria =
  | "acceso"
  | "fallido"
  | "anuncios"
  | "eventos"
  | "informes"
  | "iglesias"
  | "cuentas"
  | "portal"
  | "perfil"
  | "otros";

export const CATEGORIAS: ReadonlyArray<{ clave: Categoria; etiqueta: string }> = [
  { clave: "anuncios", etiqueta: "Anuncios" },
  { clave: "eventos", etiqueta: "Eventos" },
  { clave: "informes", etiqueta: "Informes" },
  { clave: "iglesias", etiqueta: "Iglesias" },
  { clave: "cuentas", etiqueta: "Cuentas y permisos" },
  { clave: "portal", etiqueta: "Portal" },
  { clave: "perfil", etiqueta: "Perfil" },
  { clave: "acceso", etiqueta: "Accesos" },
  { clave: "fallido", etiqueta: "Intentos fallidos" },
  { clave: "otros", etiqueta: "Otros" },
];

/** Lo que cuenta como "cambio": trabajo hecho en el panel, no entrar o salir. */
export const CATEGORIAS_DE_CAMBIO: ReadonlySet<Categoria> = new Set<Categoria>([
  "anuncios",
  "eventos",
  "informes",
  "iglesias",
  "cuentas",
  "portal",
  "perfil",
]);

/*
 * Reglas en orden: gana la primera que coincide. Son expresiones que entienden
 * igual JavaScript y Postgres (operador ~), para poder filtrar en la base.
 */
const REGLAS: ReadonlyArray<{ clave: Categoria; patron: string }> = [
  {
    clave: "fallido",
    patron:
      "^(LOGIN_FAILED|LOGIN_BLOCKED_[A-Z_]+|[A-Z_]+_RATE_LIMITED|ACCESS_REQUEST_CODE_MISMATCH|ROOT_ACCESS_DENIED_[A-Z_]+|ADMIN_ORIGIN_REJECTED|ROOT_BOOTSTRAP_FAILED|ROOT_RECOVERY_FAILED)$",
  },
  { clave: "perfil", patron: "^ADMIN_PROFILE_" },
  { clave: "anuncios", patron: "^(CHURCH_)?ANNOUNCEMENT_" },
  { clave: "eventos", patron: "^EVENT_" },
  { clave: "informes", patron: "^REPORT_" },
  { clave: "iglesias", patron: "^CHURCH_" },
  { clave: "portal", patron: "^SITE_" },
  {
    clave: "cuentas",
    patron:
      "^(ADMIN_[A-Z_]+|ROOT_INVITATION_CREATED|ROOT_ACCOUNT_CREATED|ROOT_DEVICE_RECOVERED|ROLE_[A-Z_]+|DEVICE_REVOKED|ACCESS_REQUEST_APPROVED|ACCESS_REQUEST_REJECTED)$",
  },
  {
    clave: "acceso",
    patron: "^(LOGIN_|LOGOUT|ACCESS_REQUEST_|ROOT_BOOTSTRAPPED|DEVICE_)",
  },
];

const COMPILADAS = REGLAS.map((r) => ({ clave: r.clave, re: new RegExp(r.patron) }));

export function categoriaDe(actionType: string): Categoria {
  for (const r of COMPILADAS) if (r.re.test(actionType)) return r.clave;
  return "otros";
}

export function esCambio(actionType: string) {
  return CATEGORIAS_DE_CAMBIO.has(categoriaDe(actionType));
}

/**
 * Condición SQL para filtrar una categoría sobre la columna dada, respetando
 * el orden de las reglas (lo que ya tomó una regla anterior no entra).
 * Devuelve el texto y los parámetros a partir de `desde` ($desde, $desde+1...).
 */
export function condicionCategoria(
  clave: Categoria,
  columna: string,
  desde: number,
): { sql: string; params: string[] } {
  const params: string[] = [];
  const partes: string[] = [];
  const indice = REGLAS.findIndex((r) => r.clave === clave);
  const anteriores = indice === -1 ? REGLAS : REGLAS.slice(0, indice);
  for (const r of anteriores) {
    params.push(r.patron);
    partes.push(`${columna} !~ $${desde + params.length - 1}`);
  }
  if (indice !== -1) {
    params.push(REGLAS[indice].patron);
    partes.push(`${columna} ~ $${desde + params.length - 1}`);
  }
  return { sql: partes.length ? `(${partes.join(" AND ")})` : "TRUE", params };
}

/** Un ingreso que quedó activo, hecho por la misma cuenta. */
const INGRESOS = new Set([
  "LOGIN_SUCCEEDED",
  "LOGIN_SUCCEEDED_DEVICE_VERIFICATION_DISABLED",
  "ACCESS_REQUEST_APPROVED_BY_APP",
  "ROOT_BOOTSTRAPPED",
]);

export function esIngreso(actionType: string) {
  return INGRESOS.has(actionType);
}

export function esBorrado(actionType: string) {
  return /_DELETED$|_REMOVED$|_UNASSIGNED$/.test(actionType) && esCambio(actionType);
}

const ETIQUETAS: Record<string, string> = {
  // Accesos
  LOGIN_SUCCEEDED: "Entró al panel",
  LOGIN_SUCCEEDED_DEVICE_VERIFICATION_DISABLED: "Entró al panel sin verificar el equipo",
  ACCESS_REQUEST_CREATED: "Pidió entrar desde un equipo nuevo",
  ACCESS_REQUEST_APPROVED_BY_APP: "Aprobó su ingreso desde la app",
  LOGOUT: "Cerró sesión",
  LOGOUT_DEVICE_SIGNED_OUT: "Cerró sesión en el navegador",
  ROOT_BOOTSTRAPPED: "Creó la cuenta principal",
  DEVICE_PAUSED: "Pausó una sesión",
  DEVICE_RESUMED: "Reactivó una sesión",
  DEVICE_SIGNED_OUT_BY_APP: "Cerró una sesión desde la app",
  DEVICE_REMOVED_BY_APP: "Quitó un dispositivo desde la app",
  DEVICE_RENAMED: "Le cambió el nombre a un dispositivo",
  // Intentos fallidos
  LOGIN_FAILED: "Intento de ingreso fallido",
  LOGIN_RATE_LIMITED: "Frenado por demasiados intentos",
  LOGIN_BLOCKED_INACTIVE_ACCOUNT: "Intentó entrar con la cuenta desactivada",
  LOGIN_BLOCKED_DEVICE_CONFLICT: "Ingreso bloqueado por un conflicto de equipo",
  ACCESS_REQUEST_CODE_MISMATCH: "Eligió el número equivocado al aprobar",
  ROOT_ACCESS_DENIED_ROLE: "Intentó entrar a una sección de la principal",
  ROOT_ACCESS_DENIED_DEVICE: "Intentó una acción de la principal desde otro equipo",
  ADMIN_ORIGIN_REJECTED: "Petición rechazada por venir de otro sitio",
  ROOT_BOOTSTRAP_FAILED: "Intento fallido de crear la cuenta principal",
  ROOT_BOOTSTRAP_RATE_LIMITED: "Frenado al crear la cuenta principal",
  ROOT_RECOVERY_FAILED: "Intento fallido de recuperar el dispositivo principal",
  ROOT_RECOVERY_RATE_LIMITED: "Frenado al recuperar el dispositivo principal",
  // Anuncios
  ANNOUNCEMENT_CREATED: "Publicó un anuncio general",
  ANNOUNCEMENT_UPDATED: "Editó un anuncio general",
  ANNOUNCEMENT_DELETED: "Borró un anuncio general",
  CHURCH_ANNOUNCEMENT_CREATED: "Publicó un anuncio de iglesia",
  CHURCH_ANNOUNCEMENT_UPDATED: "Editó un anuncio de iglesia",
  CHURCH_ANNOUNCEMENT_DELETED: "Borró un anuncio de iglesia",
  // Eventos
  EVENT_CREATED: "Creó un evento",
  EVENT_SERIES_CREATED: "Creó una serie de eventos",
  EVENT_UPDATED: "Editó un evento",
  EVENT_DELETED: "Borró un evento",
  EVENT_SERIES_DELETED: "Borró una serie de eventos",
  EVENT_TYPE_REMOVED: "Quitó un tipo de evento",
  // Informes
  REPORT_CREATED: "Entregó un informe",
  REPORT_UPDATED: "Editó un informe",
  REPORT_DELETED: "Borró un informe",
  REPORT_DOCUMENT_ADDED: "Adjuntó documentos a un informe",
  REPORT_DOCUMENT_DELETED: "Quitó un documento de un informe",
  REPORT_DOCUMENT_VIEWED: "Abrió un documento de un informe",
  // Iglesias
  CHURCH_CREATED: "Creó una iglesia",
  CHURCH_UPDATED: "Editó la ficha de una iglesia",
  CHURCH_TOGGLED: "Activó o desactivó una iglesia",
  CHURCH_DELETED: "Borró una iglesia",
  CHURCH_DIRECTOR_CREATED: "Agregó un directivo",
  CHURCH_DIRECTOR_UPDATED: "Editó un directivo",
  CHURCH_DIRECTOR_DELETED: "Quitó un directivo",
  CHURCH_STUDY_CREATED: "Subió un estudio",
  CHURCH_STUDY_UPDATED: "Editó un estudio",
  CHURCH_STUDY_DELETED: "Borró un estudio",
  // Cuentas y permisos
  ACCESS_REQUEST_APPROVED: "Aprobó el ingreso de otra cuenta",
  ACCESS_REQUEST_REJECTED: "Rechazó el ingreso de otra cuenta",
  ADMIN_ACCOUNT_CREATED: "Creó una cuenta de administrador",
  ADMIN_ACCOUNT_UPDATED: "Editó una cuenta de administrador",
  ADMIN_ACCOUNT_DEACTIVATED: "Desactivó una cuenta",
  ADMIN_ACCOUNT_REACTIVATED: "Reactivó una cuenta",
  ADMIN_PASSWORD_RESET: "Restableció una contraseña",
  ADMIN_INVITATION_CREATED: "Invitó a un administrador",
  ADMIN_INVITATION_REVOKED: "Anuló una invitación",
  ADMIN_INVITATION_ACCEPTED: "Aceptó su invitación",
  ADMIN_GLOBAL_PERMISSIONS_UPDATED: "Cambió permisos generales",
  ADMIN_CHURCH_ASSIGNED: "Asignó una iglesia a una cuenta",
  ADMIN_CHURCH_UNASSIGNED: "Le quitó una iglesia a una cuenta",
  ADMIN_CHURCH_PERMISSIONS_UPDATED: "Cambió los permisos de una iglesia",
  ROOT_INVITATION_CREATED: "Invitó a una cuenta principal",
  ROOT_ACCOUNT_CREATED: "Se creó una cuenta principal",
  ROOT_DEVICE_RECOVERED: "Recuperó el dispositivo principal",
  ROLE_PROMOTED_TO_ROOT: "Subió una cuenta a principal",
  ROLE_DEMOTED_TO_ADMIN: "Bajó una cuenta a administrador",
  DEVICE_REVOKED: "Revocó un dispositivo",
  // Portal
  SITE_SETTINGS_UPDATED: "Cambió la apariencia del portal",
  SITE_BACKGROUND_CREATED: "Agregó un fondo al portal",
  SITE_BACKGROUND_UPDATED: "Editó un fondo del portal",
  SITE_BACKGROUND_DELETED: "Quitó un fondo del portal",
  SITE_BACKGROUND_REORDERED: "Reordenó los fondos del portal",
  // Perfil
  ADMIN_PROFILE_PHOTO_UPDATED: "Cambió su foto de perfil",
  ADMIN_PROFILE_PHOTO_REMOVED: "Quitó su foto de perfil",
};

/** "MEMBER_INVITATION_CREATED" → "Member invitation created" si no está en la lista. */
export function etiquetaDe(actionType: string): string {
  const conocida = ETIQUETAS[actionType];
  if (conocida) return conocida;
  const texto = actionType.toLowerCase().replace(/_/g, " ").trim();
  return texto ? texto.charAt(0).toUpperCase() + texto.slice(1) : "Acción";
}

/**
 * Navegador y sistema en pocas palabras, a partir del user-agent. No pretende
 * ser exacto: basta para reconocer "el Chrome de la oficina" o "la app".
 */
export function navegadorDe(userAgent: string | null | undefined): string | null {
  const ua = (userAgent ?? "").trim();
  if (!ua) return null;
  // La app manda "AIENCAdmin/0.3.9 (Android; Flutter)".
  if (/AIENC ?Admin|Dart\//i.test(ua)) return "App AIENC (Android)";
  const sistema = /Windows/i.test(ua)
    ? "Windows"
    : /Android/i.test(ua)
      ? "Android"
      : /iPhone|iPad|iOS/i.test(ua)
        ? "iPhone"
        : /Mac OS X|Macintosh/i.test(ua)
          ? "Mac"
          : /CrOS/i.test(ua)
            ? "ChromeOS"
            : /Linux/i.test(ua)
              ? "Linux"
              : null;
  const navegador = /Edg\//.test(ua)
    ? "Edge"
    : /OPR\/|Opera/.test(ua)
      ? "Opera"
      : /SamsungBrowser/.test(ua)
        ? "Samsung Internet"
        : /Firefox\//.test(ua)
          ? "Firefox"
          : /Chrome\//.test(ua)
            ? "Chrome"
            : /Safari\//.test(ua)
              ? "Safari"
              : /curl|python|node|axios|Go-http/i.test(ua)
                ? "Programa automático"
                : null;
  if (navegador && sistema) return `${navegador} en ${sistema}`;
  return navegador ?? sistema ?? "Otro navegador";
}
