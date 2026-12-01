import { createHash, randomBytes, randomInt } from "crypto";

/**
 * Reglas puras del modo feligrés: privacidad, preferencias de notificación,
 * horario de silencio y quién ve cada publicación. Sin base de datos, para
 * poder probarlas a fondo.
 */

/* ───────────────────────── Privacidad ───────────────────────── */

export type Audience = "NOBODY" | "CHURCH" | "EVERYONE";

export interface MemberPrivacy {
  /** Quién ve mi teléfono en el directorio. */
  phone: Audience;
  /** Quién ve mi correo. */
  email: Audience;
  /** Mostrar día y mes de mi cumpleaños. */
  birthday: boolean;
  /** Confirmaciones de lectura en el chat (si las apago, no veo las de otros). */
  readReceipts: boolean;
}

export const DEFAULT_PRIVACY: MemberPrivacy = {
  phone: "CHURCH",
  email: "NOBODY",
  birthday: true,
  readReceipts: true,
};

const AUDIENCES: Audience[] = ["NOBODY", "CHURCH", "EVERYONE"];

export function effectivePrivacy(raw: unknown): MemberPrivacy {
  const p = (raw && typeof raw === "object" ? raw : {}) as Record<
    string,
    unknown
  >;
  return {
    phone: AUDIENCES.includes(p.phone as Audience)
      ? (p.phone as Audience)
      : DEFAULT_PRIVACY.phone,
    email: AUDIENCES.includes(p.email as Audience)
      ? (p.email as Audience)
      : DEFAULT_PRIVACY.email,
    birthday:
      typeof p.birthday === "boolean" ? p.birthday : DEFAULT_PRIVACY.birthday,
    readReceipts:
      typeof p.readReceipts === "boolean"
        ? p.readReceipts
        : DEFAULT_PRIVACY.readReceipts,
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

/** "1990-03-14" → "03-14" (el año nunca sale). */
export function birthdayDayMonth(birthday: string | null): string | null {
  if (!birthday) return null;
  const m = /^\d{4}-(\d{2})-(\d{2})/.exec(birthday);
  return m ? `${m[1]}-${m[2]}` : null;
}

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

/** Texto de usuario: sin espacios sobrantes ni más de dos saltos seguidos. */
export function cleanText(text: string): string {
  return text
    .replace(/\r\n?/g, "\n")
    .replace(/[ \t]+\n/g, "\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

/** Primera línea (o los primeros caracteres) de un motivo, para "Actualización de: …". */
export function summaryOf(text: string, max = 90): string {
  const linea = cleanText(text).split("\n")[0] ?? "";
  return linea.length > max ? `${linea.slice(0, max - 1).trimEnd()}…` : linea;
}
