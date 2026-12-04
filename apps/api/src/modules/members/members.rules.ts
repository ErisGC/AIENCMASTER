import { createHash, randomBytes, randomInt } from "crypto";

/**
 * Reglas puras del modo feligrés: privacidad, preferencias de notificación,
 * horario de silencio y quién ve cada publicación. Sin base de datos, para
 * poder probarlas a fondo.
 */

/* ─────────────────────── Etapas del área de miembros ─────────────────────── */

/**
 * El área de miembros se abre por etapas, y cada una la habilita la Junta
 * cuando la anterior se usa de verdad («Área de miembros de aienc.org –
 * propuesta por etapas», 3 de diciembre de 2026). La cuenta principal anota
 * la etapa vigente; el servidor no deja usar lo que todavía no se abrió.
 *
 * 1. Área de miembros: perfil básico y directorio voluntario (los materiales,
 *    documentos, inscripciones y la credencial se agregan aquí cuando la
 *    Junta los defina).
 * 2. Interacción sobre lo oficial, con denuncias y bloqueos.
 * 3. Grupos: el muro de la iglesia y de la Asociación con sus peticiones de
 *    oración, y los grupos y canales del chat.
 * 4. Mensajes privados entre miembros (opcional).
 */
export const ETAPAS = [1, 2, 3, 4] as const;
export type EtapaArea = (typeof ETAPAS)[number];

export const NOMBRE_ETAPA: Record<EtapaArea, string> = {
  1: "Área de miembros",
  2: "Interacción sobre lo oficial",
  3: "Grupos",
  4: "Mensajes privados",
};

/** Desde qué etapa está disponible cada función. */
export const ETAPA_DE = {
  directorio: 1,
  denunciasYBloqueos: 2,
  muroYOracion: 3,
  gruposDelChat: 3,
  mensajesPrivados: 4,
} as const satisfies Record<string, EtapaArea>;

export type FuncionArea = keyof typeof ETAPA_DE;
export type FuncionesArea = Record<FuncionArea, boolean>;

export function esEtapa(valor: unknown): valor is EtapaArea {
  return ETAPAS.includes(valor as EtapaArea);
}

export function funcionesDeEtapa(etapa: EtapaArea): FuncionesArea {
  const out = {} as FuncionesArea;
  for (const k of Object.keys(ETAPA_DE) as FuncionArea[]) {
    out[k] = etapa >= ETAPA_DE[k];
  }
  return out;
}

/* ─────────────────────── Invitaciones y autorización ─────────────────────── */

/**
 * Versión del texto de autorización de datos que acepta cada persona al
 * entrar. Si el texto cambia, se sube la versión y queda constancia de cuál
 * aceptó cada quien.
 */
export const VERSION_AUTORIZACION = "2026-12-04";

/** "juana.perez@gmail.com" → "ju•••@gmail.com", para reconocer la invitación. */
export function correoOculto(email: string): string {
  const [usuario, dominio] = email.split("@");
  if (!dominio) return "•••";
  return `${usuario.slice(0, Math.min(2, usuario.length))}•••@${dominio}`;
}

/* ───────────────────────── Privacidad ───────────────────────── */

export type Audience = "NOBODY" | "CHURCH" | "EVERYONE";

export interface MemberPrivacy {
  /** Quién ve mi teléfono en el directorio. */
  phone: Audience;
  /** Quién ve mi correo. */
  email: Audience;
  /** Confirmaciones de lectura en el chat (si las apago, no veo las de otros). */
  readReceipts: boolean;
  /** Quién puede abrirme un chat directo NUEVO (los que ya existen siguen). */
  messages: Audience;
  /** Quién puede meterme en un grupo o canal. */
  groupAdd: Audience;
  /**
   * Aparecer en el directorio con foto y presentación. El directorio es
   * voluntario: por defecto no se muestra nada y cada quien decide qué ven
   * los demás (propuesta del área de miembros, 3 de diciembre de 2026).
   */
  directory: boolean;
}

export const DEFAULT_PRIVACY: MemberPrivacy = {
  phone: "NOBODY",
  email: "NOBODY",
  readReceipts: true,
  messages: "EVERYONE",
  groupAdd: "EVERYONE",
  directory: false,
};

const AUDIENCES: Audience[] = ["NOBODY", "CHURCH", "EVERYONE"];

function audienciaO(valor: unknown, defecto: Audience): Audience {
  return AUDIENCES.includes(valor as Audience) ? (valor as Audience) : defecto;
}

function booleanoO(valor: unknown, defecto: boolean): boolean {
  return typeof valor === "boolean" ? valor : defecto;
}

/**
 * Normaliza lo guardado: solo pasan las claves conocidas con valores válidos
 * y lo demás toma el valor por defecto. Toda clave nueva tiene que estar aquí;
 * si no, el servidor la descarta en silencio y la app ve otra cosa.
 */
export function effectivePrivacy(raw: unknown): MemberPrivacy {
  const p = (raw && typeof raw === "object" ? raw : {}) as Record<
    string,
    unknown
  >;
  const d = DEFAULT_PRIVACY;
  return {
    phone: audienciaO(p.phone, d.phone),
    email: audienciaO(p.email, d.email),
    readReceipts: booleanoO(p.readReceipts, d.readReceipts),
    messages: audienciaO(p.messages, d.messages),
    groupAdd: audienciaO(p.groupAdd, d.groupAdd),
    directory: booleanoO(p.directory, d.directory),
  };
}

export function audienceAllows(
  audience: Audience,
  sameChurch: boolean,
  isSelf: boolean,
): boolean {
  if (isSelf) return true;
  if (audience === "EVERYONE") return true;
  if (audience === "CHURCH") return sameChurch;
  return false;
}

/**
 * ¿Alguien de otra iglesia (o de la mía) puede abrirme un chat directo nuevo?
 * Solo mira mi privacidad: bloqueos y chats ya abiertos van aparte.
 */
export function canStartChat(
  target: Pick<MemberPrivacy, "messages">,
  sameChurch: boolean,
): boolean {
  return audienceAllows(target.messages, sameChurch, false);
}

/** ¿Me pueden meter en un grupo? Igual que arriba, solo la privacidad. */
export function canAddToGroup(
  target: Pick<MemberPrivacy, "groupAdd">,
  sameChurch: boolean,
): boolean {
  return audienceAllows(target.groupAdd, sameChurch, false);
}

export interface ContactInput {
  isSelf: boolean;
  sameChurch: boolean;
  /** La otra cuenta está activa (no suspendida ni pendiente). */
  active: boolean;
  /** Hay un bloqueo en cualquiera de los dos sentidos. */
  blocked: boolean;
  /** Ya existe un chat directo entre los dos. */
  directChat: boolean;
  privacy: Pick<MemberPrivacy, "messages" | "groupAdd">;
}

/**
 * Lo que la app puede ofrecer en un perfil: escribirle y meterlo a un grupo.
 * Un chat directo que ya existe sigue abierto aunque la persona haya cerrado
 * los mensajes nuevos; un bloqueo, en cambio, lo corta todo.
 */
export function contactFlags(i: ContactInput): {
  canMessage: boolean;
  canAddToGroup: boolean;
} {
  if (i.isSelf || !i.active || i.blocked) {
    return { canMessage: false, canAddToGroup: false };
  }
  return {
    canMessage: i.directChat || canStartChat(i.privacy, i.sameChurch),
    canAddToGroup: canAddToGroup(i.privacy, i.sameChurch),
  };
}

/** Texto del 403 cuando la persona no recibe chats nuevos de quien escribe. */
export function chatRefusedMessage(messages: Audience): string {
  return messages === "CHURCH"
    ? "Esta persona solo recibe mensajes nuevos de hermanos de su iglesia."
    : "Esta persona no recibe mensajes nuevos.";
}

/* ───────────────────── Chats: silencio y fijados ───────────────────── */

export const MUTE_DURATIONS = ["8h", "1w", "always"] as const;
export type MuteDuration = (typeof MUTE_DURATIONS)[number];

/** Hasta cuándo queda silenciado un chat (null = hasta que lo active). */
export function muteUntil(
  duration: MuteDuration,
  now: Date = new Date(),
): Date | null {
  switch (duration) {
    case "8h":
      return new Date(now.getTime() + 8 * 60 * 60 * 1000);
    case "1w":
      return new Date(now.getTime() + 7 * 24 * 60 * 60 * 1000);
    case "always":
      return null;
  }
}

/**
 * ¿Está silenciado ahora? El silencio por un rato vence solo: no hace falta
 * que nadie lo apague, basta con comparar la fecha.
 */
export function isMutedNow(
  muted: boolean,
  until: Date | string | null,
  now: Date = new Date(),
): boolean {
  if (!muted) return false;
  if (until === null) return true;
  return new Date(until).getTime() > now.getTime();
}

export const MAX_PINNED_CHATS = 3;

/* ─────────────────── Preferencias de notificación ─────────────────── */

export const NOTIFICATION_CATEGORIES = [
  "ANNOUNCEMENTS_GLOBAL",
  "ANNOUNCEMENTS_CHURCH",
  "EVENTS",
  "PRAYER",
  "PRAYER_URGENT",
  "COMMENTS",
  "REACTIONS",
  "MESSAGES",
  "GROUPS",
  "ACCOUNT",
] as const;

export type NotificationCategory = (typeof NOTIFICATION_CATEGORIES)[number];

export interface QuietHours {
  enabled: boolean;
  /** "HH:MM" en hora de Colombia. Si start > end, cruza la medianoche. */
  start: string;
  end: string;
  /** Días en que aplica: 1 = lunes … 7 = domingo. */
  days: number[];
}

export interface MemberNotificationPrefs {
  categories: Record<NotificationCategory, boolean>;
  quietHours: QuietHours;
  /** Lo urgente (oración urgente aprobada, avisos urgentes) atraviesa el silencio. */
  urgentBypassesQuiet: boolean;
  /** Mostrar el contenido en la notificación (si no, solo "Nueva notificación"). */
  showPreview: boolean;
}

export const DEFAULT_NOTIFICATION_PREFS: MemberNotificationPrefs = {
  categories: {
    ANNOUNCEMENTS_GLOBAL: true,
    ANNOUNCEMENTS_CHURCH: true,
    EVENTS: true,
    PRAYER: true,
    PRAYER_URGENT: true,
    COMMENTS: true,
    REACTIONS: true,
    MESSAGES: true,
    GROUPS: true,
    ACCOUNT: true,
  },
  quietHours: {
    enabled: false,
    start: "22:00",
    end: "06:00",
    days: [1, 2, 3, 4, 5, 6, 7],
  },
  urgentBypassesQuiet: true,
  showPreview: true,
};

const HORA = /^([01]\d|2[0-3]):([0-5]\d)$/;

export function effectiveNotificationPrefs(
  raw: unknown,
): MemberNotificationPrefs {
  const p = (raw && typeof raw === "object" ? raw : {}) as Record<
    string,
    unknown
  >;
  const cats = (
    p.categories && typeof p.categories === "object" ? p.categories : {}
  ) as Record<string, unknown>;
  const q = (
    p.quietHours && typeof p.quietHours === "object" ? p.quietHours : {}
  ) as Record<string, unknown>;
  const d = DEFAULT_NOTIFICATION_PREFS;

  const categories = { ...d.categories };
  for (const c of NOTIFICATION_CATEGORIES) {
    if (typeof cats[c] === "boolean") categories[c] = cats[c];
  }
  // Los avisos de la cuenta (aprobación, contraseña) no se pueden apagar.
  categories.ACCOUNT = true;

  const days = Array.isArray(q.days)
    ? [
        ...new Set(
          q.days.filter(
            (x): x is number => Number.isInteger(x) && x >= 1 && x <= 7,
          ),
        ),
      ].sort()
    : d.quietHours.days;

  return {
    categories,
    quietHours: {
      enabled:
        typeof q.enabled === "boolean" ? q.enabled : d.quietHours.enabled,
      start:
        typeof q.start === "string" && HORA.test(q.start)
          ? q.start
          : d.quietHours.start,
      end:
        typeof q.end === "string" && HORA.test(q.end)
          ? q.end
          : d.quietHours.end,
      days,
    },
    urgentBypassesQuiet:
      typeof p.urgentBypassesQuiet === "boolean"
        ? p.urgentBypassesQuiet
        : d.urgentBypassesQuiet,
    showPreview:
      typeof p.showPreview === "boolean" ? p.showPreview : d.showPreview,
  };
}

/** Colombia no tiene horario de verano: UTC-5 todo el año. */
const OFFSET_COLOMBIA_MIN = -5 * 60;

function minutos(hhmm: string): number {
  const [h, m] = hhmm.split(":").map(Number);
  return h * 60 + m;
}

/**
 * ¿Está la persona en su horario de silencio en este momento? Si la franja
 * cruza la medianoche (22:00–06:00), la madrugada cuenta como parte del día
 * en que empezó: el silencio del domingo en la noche sigue el lunes temprano.
 */
export function isQuietNow(quiet: QuietHours, now: Date = new Date()): boolean {
  if (!quiet.enabled || quiet.days.length === 0) return false;
  const local = new Date(now.getTime() + OFFSET_COLOMBIA_MIN * 60_000);
  const dia = local.getUTCDay() === 0 ? 7 : local.getUTCDay(); // 1..7
  const ahora = local.getUTCHours() * 60 + local.getUTCMinutes();
  const ini = minutos(quiet.start);
  const fin = minutos(quiet.end);
  if (ini === fin) return false;

  if (ini < fin) {
    return quiet.days.includes(dia) && ahora >= ini && ahora < fin;
  }
  // Cruza la medianoche.
  if (ahora >= ini) return quiet.days.includes(dia);
  if (ahora < fin) {
    const ayer = dia === 1 ? 7 : dia - 1;
    return quiet.days.includes(ayer);
  }
  return false;
}

export interface PushDecision {
  inbox: boolean;
  push: boolean;
}

/**
 * Qué hacer con una notificación para una persona: la bandeja de la app la
 * recibe siempre que la categoría esté encendida; el push, además, respeta
 * el horario de silencio (salvo lo urgente, si así lo quiere).
 */
export function decideDelivery(
  prefs: MemberNotificationPrefs,
  category: NotificationCategory,
  urgent: boolean,
  now: Date = new Date(),
): PushDecision {
  if (!prefs.categories[category]) return { inbox: false, push: false };
  const quiet = isQuietNow(prefs.quietHours, now);
  const push = !quiet || (urgent && prefs.urgentBypassesQuiet);
  return { inbox: true, push };
}

/* ─────────────────────── Quién ve qué ─────────────────────── */

export interface PostVisibilityInput {
  authorId: string;
  churchId: string;
  visibility: "CHURCH" | "ASSOCIATION" | "PASTORS";
  hiddenAt: Date | null;
  deletedAt: Date | null;
}

export interface ViewerInput {
  memberId: string;
  churchId: string;
  /** Personas bloqueadas por mí o que me bloquearon. */
  blockedIds: ReadonlySet<string>;
}

export function canMemberSeePost(
  post: PostVisibilityInput,
  viewer: ViewerInput,
): boolean {
  if (post.deletedAt) return false;
  if (post.authorId === viewer.memberId) return true;
  if (post.hiddenAt) return false;
  if (viewer.blockedIds.has(post.authorId)) return false;
  switch (post.visibility) {
    case "ASSOCIATION":
      return true;
    case "CHURCH":
      return post.churchId === viewer.churchId;
    case "PASTORS":
      return false;
  }
}

/* ───────────────────────── Tokens y códigos ───────────────────────── */

export function sha256(value: string): string {
  return createHash("sha256").update(value).digest("hex");
}

/** Token de sesión: 32 bytes al azar. Solo su hash se guarda. */
export function newSessionToken(): string {
  return randomBytes(32).toString("base64url");
}

/** Sin letras que se confunden (0/O, 1/I/L). */
const ALFABETO_CODIGO = "23456789ABCDEFGHJKMNPQRSTUVWXYZ";

/** "K7QM-2XRP-9HTD": fácil de dictar o escribir. */
export function newJoinCode(): string {
  const parte = () =>
    Array.from(
      { length: 4 },
      () => ALFABETO_CODIGO[randomInt(ALFABETO_CODIGO.length)],
    ).join("");
  return `${parte()}-${parte()}-${parte()}`;
}

/** Acepta el código con o sin guiones, en minúsculas o con espacios. */
export function normalizeJoinCode(code: string): string | null {
  const limpio = code.toUpperCase().replace(/[^0-9A-Z]/g, "");
  if (limpio.length !== 12) return null;
  return `${limpio.slice(0, 4)}-${limpio.slice(4, 8)}-${limpio.slice(8)}`;
}

/** Contraseña temporal que entrega un administrador (con letras y números). */
export function newTemporaryPassword(): string {
  const letras = "abcdefghjkmnpqrstuvwxyz";
  const numeros = "23456789";
  const todo = letras + letras.toUpperCase() + numeros;
  const base = Array.from({ length: 10 }, () => todo[randomInt(todo.length)]);
  base[randomInt(base.length)] = numeros[randomInt(numeros.length)];
  base[randomInt(base.length)] = letras[randomInt(letras.length)];
  return base.join("") + numeros[randomInt(numeros.length)];
}

export function normalizeEmail(email: string): string {
  return email.trim().toLowerCase();
}

/**
 * Tope de lo que se limpia de una vez. Los DTO ya cortan en 5000 caracteres;
 * esto es solo una red por si algún día llega algo más largo por otro lado.
 */
export const MAX_TEXTO_LIMPIO = 20_000;

/** Quita los espacios y tabuladores del final de una línea (recorrido simple). */
function sinEspaciosAlFinal(linea: string): string {
  let fin = linea.length;
  while (fin > 0) {
    const c = linea.charCodeAt(fin - 1);
    if (c !== 32 && c !== 9) break; // espacio o tabulador
    fin--;
  }
  return fin === linea.length ? linea : linea.slice(0, fin);
}

/**
 * Texto de usuario: sin espacios sobrantes ni más de dos saltos seguidos.
 *
 * Antes se usaba `/[ \t]+\n/g`, que con una tira larga de espacios sin salto
 * al final reintentaba desde cada posición: tiempo cuadrático. Un texto de
 * 5000 espacios tardaba decenas de milisegundos por llamada, y el muro lo
 * resume en cada actualización, así que una sola petición bastaba para
 * frenar toda la API. Ahora cada línea se recorre una sola vez.
 */
export function cleanText(text: string): string {
  const acotado =
    text.length > MAX_TEXTO_LIMPIO ? text.slice(0, MAX_TEXTO_LIMPIO) : text;
  const lineas = acotado.replace(/\r\n?/g, "\n").split("\n");
  // La última línea no tiene salto después: de su final se encarga trim().
  for (let i = 0; i < lineas.length - 1; i++) {
    lineas[i] = sinEspaciosAlFinal(lineas[i]);
  }
  return lineas
    .join("\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

/** Primera línea (o los primeros caracteres) de un motivo, para "Actualización de: …". */
export function summaryOf(text: string, max = 90): string {
  const linea = cleanText(text).split("\n")[0] ?? "";
  return linea.length > max ? `${linea.slice(0, max - 1).trimEnd()}…` : linea;
}

/**
 * Fecha de un cursor de paginación (`before`). Un valor que no es fecha
 * devuelve null para responder 400; antes llegaba a Postgres como "Invalid
 * Date" y salía un 500.
 */
export function fechaDeCursor(valor: string): Date | null {
  if (valor.length > 64) return null;
  const d = new Date(valor);
  return Number.isNaN(d.getTime()) ? null : d;
}
