import {
  claveDeIp,
  type PoliticaLimite,
  type PoliticaProgresiva,
} from "./member-rate-limit";

/**
 * Todos los límites de intentos del modo feligrés, juntos para poder
 * revisarlos de una mirada. Los que protegen contraseñas se guardan en la
 * base (sobreviven a reinicios); los demás viven en la memoria del proceso.
 *
 * Los topes están muy por encima del uso normal de la app: solo frenan a
 * quien la usa como herramienta de ataque.
 */

const RAPIDO = "Vas muy rápido. Espera un momento e intenta de nuevo.";

const porMiembro = (
  ambito: string,
  memberId: string,
  max: number,
  ventanaSeg: number,
  mensaje = RAPIDO,
  persistir = false,
): PoliticaLimite => ({
  ambito,
  ventanaSeg,
  bloqueoSeg: ventanaSeg,
  mensaje,
  dimensiones: [{ etiqueta: "member", valor: memberId, max }],
  persistir,
});

export const LIMITES = {
  /* ─────────── Contraseña de la cuenta ─────────── */

  /**
   * Borrar la cuenta y cambiar la contraseña. Comparten el mismo conteo para
   * que no se puedan sumar los dos cupos.
   */
  claveDeCuenta: (memberId: string, ip?: string | null): PoliticaLimite => ({
    ambito: "member-password-check",
    ventanaSeg: 15 * 60,
    bloqueoSeg: 15 * 60,
    mensaje: "Demasiados intentos con la contraseña. Espera unos minutos.",
    dimensiones: [
      { etiqueta: "member", valor: memberId, max: 5 },
      { etiqueta: "ip", valor: claveDeIp(ip), max: 20 },
    ],
    persistir: true,
  }),

  /** La contraseña que pide el respaldo del chat (subir o descargar). */
  claveDeRespaldo: (memberId: string, ip?: string | null): PoliticaLimite => ({
    ambito: "chat-backup-password",
    ventanaSeg: 60 * 60,
    bloqueoSeg: 60 * 60,
    mensaje: "Demasiados intentos. Espera una hora.",
    dimensiones: [
      { etiqueta: "member", valor: memberId, max: 5 },
      { etiqueta: "ip", valor: claveDeIp(ip), max: 30 },
    ],
    persistir: true,
  }),

  /** Subidas del respaldo (se cuenta antes de recibir el cuerpo grande). */
  subidaDeRespaldo: (memberId: string): PoliticaLimite =>
    porMiembro(
      "chat-backup-upload",
      memberId,
      6,
      60 * 60,
      "Ya subiste varias copias hace poco. Intenta más tarde.",
      true,
    ),

  /**
   * Ingreso: solo cuentan los fallos y la espera crece con cada uno.
   * - Correo + IP: la pareja que de verdad está adivinando. Tras 5 fallos,
   *   2 s, 4 s, 8 s… hasta 15 minutos.
   * - IP: tras 30 fallos (de cualquier correo), espera de 1 a 15 minutos.
   * - Correo (desde cualquier IP): frena el ataque repartido en muchas IPs
   *   sin dejar afuera a su dueño: la espera nunca pasa de un minuto.
   */
  ingreso: (email: string, ip?: string | null): PoliticaProgresiva => {
    const red = claveDeIp(ip);
    return {
      ambito: "member-login",
      persistir: true,
      dimensiones: [
        {
          etiqueta: "email-ip",
          valor: red ? `${email}|${red}` : null,
          libres: 5,
          baseSeg: 2,
          topeSeg: 15 * 60,
          olvidoSeg: 60 * 60,
        },
        {
          etiqueta: "ip",
          valor: red,
          libres: 30,
          baseSeg: 60,
          topeSeg: 15 * 60,
          olvidoSeg: 15 * 60,
        },
        {
          etiqueta: "email",
          valor: email,
          libres: 20,
          baseSeg: 1,
          topeSeg: 60,
          olvidoSeg: 60 * 60,
        },
      ],
    };
  },

  /* ─────────── Registro y códigos ─────────── */

  /** Registros por conexión (una congregación entera puede usar el mismo wifi). */
  registro: (ip?: string | null): PoliticaLimite => ({
    ambito: "member-register",
    ventanaSeg: 60 * 60,
    bloqueoSeg: 60 * 60,
    mensaje: "Demasiados registros desde esta conexión. Intenta más tarde.",
    dimensiones: [{ etiqueta: "ip", valor: claveDeIp(ip), max: 30 }],
    persistir: true,
  }),

  /**
   * Registros que chocan con un correo que ya existe. Quien prueba correos
   * ajenos agota esto enseguida; quien olvidó que ya tenía cuenta, no.
   */
  registroConCorreoTomado: (ip?: string | null): PoliticaLimite => ({
    ambito: "member-register-taken",
    ventanaSeg: 60 * 60,
    bloqueoSeg: 60 * 60,
    mensaje: "Demasiados intentos de registro. Intenta más tarde.",
    dimensiones: [{ etiqueta: "ip", valor: claveDeIp(ip), max: 5 }],
    persistir: true,
  }),

  codigo: (ip?: string | null): PoliticaLimite => ({
    ambito: "member-code",
    ventanaSeg: 60 * 60,
    bloqueoSeg: 60 * 60,
    mensaje: "Demasiados intentos con códigos. Intenta de nuevo en una hora.",
    dimensiones: [{ etiqueta: "ip", valor: claveDeIp(ip), max: 60 }],
    persistir: true,
  }),

  /* ─────────── Muro ─────────── */

  /** Publicaciones y actualizaciones de oración. */
  publicar: (memberId: string) =>
    porMiembro("member-post", memberId, 20, 60 * 60),
  comentar: (memberId: string) =>
    porMiembro("member-comment", memberId, 30, 10 * 60),
  /** Orar y amén (los dos sentidos comparten cupo). */
  reaccionar: (memberId: string) =>
    porMiembro("member-react", memberId, 120, 10 * 60),
  denunciar: (memberId: string) =>
    porMiembro(
      "member-report",
      memberId,
      20,
      24 * 60 * 60,
      "Ya enviaste muchas denuncias hoy. Intenta mañana.",
    ),

  /* ─────────── Chat ─────────── */

  registrarTelefono: (memberId: string) =>
    porMiembro("chat-device", memberId, 30, 60 * 60),
  preclaves: (memberId: string) =>
    porMiembro("chat-prekeys", memberId, 30, 60 * 60),
  /** Claves de otros: un grupo nuevo de 500 con dos reintentos son ~1500. */
  clavesAjenas: (memberId: string) =>
    porMiembro(
      "chat-bundles",
      memberId,
      2000,
      60 * 60,
      "Demasiadas consultas de claves. Intenta más tarde.",
    ),
  crearGrupo: (memberId: string) =>
    porMiembro(
      "chat-group",
      memberId,
      10,
      24 * 60 * 60,
      "Ya creaste muchos grupos hoy. Intenta mañana.",
    ),
  agregarAGrupo: (memberId: string) =>
    porMiembro("chat-group-add", memberId, 30, 24 * 60 * 60),
  /** Generoso: al reconectar, la app reenvía de una vez todo lo pendiente. */
  enviarMensaje: (memberId: string) =>
    porMiembro("chat-send", memberId, 300, 60),
  archivo: (memberId: string) =>
    porMiembro(
      "chat-media",
      memberId,
      60,
      60 * 60,
      "Demasiados archivos seguidos. Intenta más tarde.",
      true,
    ),
};
