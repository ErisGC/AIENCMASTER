import { createHash } from "crypto";

import { HttpException, HttpStatus, Injectable, Logger } from "@nestjs/common";
import { InjectDataSource } from "@nestjs/typeorm";
import type { FastifyReply } from "fastify";
import { DataSource } from "typeorm";

/* ───────────────────────── Tipos ───────────────────────── */

/** Por quién se cuenta: la persona, la IP, el correo… */
export interface DimensionLimite {
  etiqueta: string;
  valor: string | null | undefined;
  max: number;
}

/** Límite por ventana fija: hasta `max` intentos cada `ventanaSeg`. */
export interface PoliticaLimite {
  ambito: string;
  ventanaSeg: number;
  /** Al pasarse, queda bloqueado este tiempo. */
  bloqueoSeg: number;
  mensaje: string;
  dimensiones: DimensionLimite[];
  /**
   * Guardar el conteo en Postgres. Sobrevive a reinicios y despliegues: sin
   * esto, tumbar la API (o esperar un despliegue) dejaba los contadores de
   * contraseñas en cero.
   */
  persistir?: boolean;
}

/** Espera que crece con cada fallo seguido (para el ingreso). */
export interface DimensionProgresiva {
  etiqueta: string;
  valor: string | null | undefined;
  /** Fallos que no imponen espera. */
  libres: number;
  /** Primera espera, en segundos; se duplica con cada fallo siguiente. */
  baseSeg: number;
  topeSeg: number;
  /** Sin fallos durante este tiempo, la cuenta vuelve a cero. */
  olvidoSeg: number;
}

export interface PoliticaProgresiva {
  ambito: string;
  dimensiones: DimensionProgresiva[];
  persistir?: boolean;
}

export interface Rechazo {
  mensaje: string;
  /** Segundos que faltan para poder intentar de nuevo. */
  reintentarEn: number;
}

/** Estado de una llave. Todo en milisegundos. */
export interface EstadoLimite {
  /** Intentos en la ventana (o fallos seguidos, en las progresivas). */
  n: number;
  /** Inicio de la ventana (o último fallo, en las progresivas). */
  desde: number;
  /** Bloqueado (o en espera) hasta. 0 = libre. */
  hasta: number;
  /** Cuándo deja de servir y se puede borrar. */
  caduca: number;
}

/* ───────────────────────── Reglas puras ───────────────────────── */

/** Suma un intento en una ventana fija. */
export function contarIntento(
  previo: EstadoLimite | undefined,
  ahora: number,
  ventanaSeg: number,
  max: number,
  bloqueoSeg: number,
): EstadoLimite {
  const ventanaMs = ventanaSeg * 1000;
  // Ventana vencida, o un bloqueo que ya terminó: se empieza de cero.
  const nueva =
    !previo ||
    ahora - previo.desde >= ventanaMs ||
    (previo.hasta > 0 && previo.hasta <= ahora);
  const n = nueva ? 1 : previo.n + 1;
  const desde = nueva ? ahora : previo.desde;
  const hasta = n > max ? ahora + bloqueoSeg * 1000 : nueva ? 0 : previo.hasta;
  return { n, desde, hasta, caduca: Math.max(desde + ventanaMs, hasta) };
}

/** Espera (en segundos) después del fallo número `n` seguido. */
export function esperaTrasFallos(n: number, d: DimensionProgresiva): number {
  if (n <= d.libres) return 0;
  const exponente = Math.min(n - d.libres - 1, 30);
  return Math.min(d.baseSeg * 2 ** exponente, d.topeSeg);
}

/** Anota un fallo en una llave progresiva. */
export function anotarFalloProgresivo(
  previo: EstadoLimite | undefined,
  ahora: number,
  d: DimensionProgresiva,
): EstadoLimite {
  const olvidoMs = d.olvidoSeg * 1000;
  const n = !previo || ahora - previo.desde >= olvidoMs ? 1 : previo.n + 1;
  const hasta = ahora + esperaTrasFallos(n, d) * 1000;
  return { n, desde: ahora, hasta, caduca: Math.max(ahora + olvidoMs, hasta) };
}

/** "45 segundos", "3 minutos", "1 hora". */
export function textoEspera(segundos: number): string {
  const s = Math.max(1, Math.ceil(segundos));
  if (s < 60) return `${s} segundo${s === 1 ? "" : "s"}`;
  const min = Math.ceil(s / 60);
  if (min < 60) return `${min} minuto${min === 1 ? "" : "s"}`;
  const h = Math.ceil(min / 60);
  return `${h} hora${h === 1 ? "" : "s"}`;
}

/**
 * Llave de una IP para los límites. Una IPv4 va completa; de una IPv6 se toma
 * el /64, porque un mismo cliente suele tener todo ese bloque y cambiar la
 * parte baja no le debe dar intentos nuevos.
 */
export function claveDeIp(ip: string | null | undefined): string | null {
  if (!ip) return null;
  const s = ip.trim().toLowerCase().split("%")[0];
  if (!s) return null;
  const mapeada = /^::ffff:(\d{1,3}(?:\.\d{1,3}){3})$/.exec(s);
  if (mapeada) return mapeada[1];
  if (!s.includes(":")) return s;
  const [ini, fin] = s.split("::", 2);
  const a = ini ? ini.split(":") : [];
  let grupos = a;
  if (s.includes("::")) {
    const b = fin ? fin.split(":") : [];
    const ceros = Math.max(0, 8 - a.length - b.length);
    grupos = [...a, ...Array<string>(ceros).fill("0"), ...b];
  }
  const prefijo = grupos
    .slice(0, 4)
    .map((g) => (Number.parseInt(g, 16) || 0).toString(16));
  while (prefijo.length < 4) prefijo.push("0");
  return `${prefijo.join(":")}::/64`;
}

/** El 429 con el mensaje en español (y Retry-After si hay respuesta a mano). */
export function lanzarRechazo(r: Rechazo, reply?: FastifyReply): never {
  reply?.header("Retry-After", String(r.reintentarEn));
  throw new HttpException(
    {
      statusCode: HttpStatus.TOO_MANY_REQUESTS,
      message: r.mensaje,
      retryAfter: r.reintentarEn,
    },
    HttpStatus.TOO_MANY_REQUESTS,
  );
}

/* ───────────────────────── Servicio ───────────────────────── */

interface FilaLimite {
  key: string;
  hits: number;
  windowStartedAt: Date;
  blockedUntil: Date | null;
  expiresAt: Date;
}

/**
 * Límites de intentos del modo feligrés.
 *
 * La memoria del proceso decide (así dos peticiones simultáneas no leen el
 * mismo conteo y pasan las dos), y las políticas con `persistir` además se
 * guardan en Postgres: al reiniciar, cada llave se vuelve a leer de la base
 * la primera vez que se usa. En la base la llave va como hash: no quedan
 * correos ni IPs guardados en claro.
 */
@Injectable()
export class MemberRateLimitService {
  private readonly logger = new Logger(MemberRateLimitService.name);
  private readonly memoria = new Map<string, EstadoLimite>();
  private readonly cargando = new Map<string, Promise<void>>();
  private ultimaPoda = 0;
  private ultimaPodaBase = 0;

  constructor(@InjectDataSource() private readonly db: DataSource) {}

  /* ─────────── Ventana fija ─────────── */

  /** ¿Alguna dimensión está bloqueada? No cuenta nada. */
  async consultar(p: PoliticaLimite): Promise<Rechazo | null> {
    const llaves = this.llavesDe(p.ambito, p.dimensiones);
    if (llaves.length === 0) return null;
    if (p.persistir) await this.cargar(llaves.map((l) => l.llave));
    return this.bloqueo(
      llaves.map((l) => l.llave),
      Date.now(),
      p.mensaje,
    );
  }

  /**
   * Revisa y cuenta un intento. Si alguna dimensión ya estaba bloqueada no
   * cuenta nada; si este intento la pasa del tope, queda bloqueada.
   */
  async revisar(p: PoliticaLimite): Promise<Rechazo | null> {
    const llaves = this.llavesDe(p.ambito, p.dimensiones);
    if (llaves.length === 0) {
      this.logger.warn(`Límite ${p.ambito} sin identificadores.`);
      return null;
    }
    if (p.persistir) await this.cargar(llaves.map((l) => l.llave));
    // Desde aquí hasta guardar en memoria no hay ningún await: dos peticiones
    // a la vez no pueden leer el mismo conteo.
    const ahora = Date.now();
    this.podar(ahora);
    const previo = this.bloqueo(
      llaves.map((l) => l.llave),
      ahora,
      p.mensaje,
    );
    if (previo) return previo;
    const cambios: Array<[string, EstadoLimite]> = [];
    let reintentarEn = 0;
    for (const l of llaves) {
      const e = contarIntento(
        this.memoria.get(l.llave),
        ahora,
        p.ventanaSeg,
        l.max,
        p.bloqueoSeg,
      );
      this.memoria.set(l.llave, e);
      cambios.push([l.llave, e]);
      if (e.hasta > ahora)
        reintentarEn = Math.max(
          reintentarEn,
          Math.ceil((e.hasta - ahora) / 1000),
        );
    }
    if (p.persistir) await this.guardar(cambios, ahora);
    return reintentarEn > 0 ? { mensaje: p.mensaje, reintentarEn } : null;
  }

  /** revisar() que responde 429 si no pasa. */
  async consumir(p: PoliticaLimite, reply?: FastifyReply): Promise<void> {
    const r = await this.revisar(p);
    if (r) lanzarRechazo(r, reply);
  }

  /* ─────────── Espera progresiva ─────────── */

  /** ¿Hay que esperar antes de otro intento? No cuenta nada. */
  async esperaPendiente(p: PoliticaProgresiva): Promise<Rechazo | null> {
    const llaves = this.llavesDe(p.ambito, p.dimensiones);
    if (llaves.length === 0) return null;
    if (p.persistir) await this.cargar(llaves.map((l) => l.llave));
    const ahora = Date.now();
    let espera = 0;
    for (const l of llaves) {
      const e = this.memoria.get(l.llave);
      if (e && e.hasta > ahora)
        espera = Math.max(espera, Math.ceil((e.hasta - ahora) / 1000));
    }
    return espera > 0 ? this.rechazoDeEspera(espera) : null;
  }

  /** Anota un fallo (contraseña equivocada) en cada dimensión. */
  async anotarFallo(p: PoliticaProgresiva): Promise<void> {
    const llaves = this.llavesDe(p.ambito, p.dimensiones);
    if (llaves.length === 0) return;
    if (p.persistir) await this.cargar(llaves.map((l) => l.llave));
    const ahora = Date.now();
    this.podar(ahora);
    const cambios: Array<[string, EstadoLimite]> = [];
    for (const l of llaves) {
      const e = anotarFalloProgresivo(this.memoria.get(l.llave), ahora, l.d);
      this.memoria.set(l.llave, e);
      cambios.push([l.llave, e]);
    }
    if (p.persistir) await this.guardar(cambios, ahora);
  }

  /** Borra el conteo de esas dimensiones (p. ej. al entrar bien). */
  async limpiar(
    ambito: string,
    dimensiones: Array<{ etiqueta: string; valor: string | null | undefined }>,
    persistir = true,
  ): Promise<void> {
    const llaves = this.llavesDe(ambito, dimensiones).map((l) => l.llave);
    if (llaves.length === 0) return;
    for (const l of llaves) this.memoria.delete(l);
    if (!persistir) return;
    try {
      await this.db.query(
        `DELETE FROM member_rate_limits WHERE key = ANY($1::text[])`,
        [llaves.map(hashDeLlave)],
      );
    } catch (e) {
      this.logger.warn(`No se pudo limpiar un límite: ${String(e)}`);
    }
  }

  /* ─────────── Interno ─────────── */

  private rechazoDeEspera(segundos: number): Rechazo {
    return {
      mensaje: `Demasiados intentos. Espera ${textoEspera(segundos)} y vuelve a intentar.`,
      reintentarEn: segundos,
    };
  }

  private bloqueo(
    llaves: string[],
    ahora: number,
    mensaje: string,
  ): Rechazo | null {
    let espera = 0;
    for (const l of llaves) {
      const e = this.memoria.get(l);
      if (e && e.hasta > ahora)
        espera = Math.max(espera, Math.ceil((e.hasta - ahora) / 1000));
    }
    return espera > 0 ? { mensaje, reintentarEn: espera } : null;
  }

  private llavesDe<
    D extends { etiqueta: string; valor: string | null | undefined },
  >(ambito: string, dimensiones: D[]) {
    const out: Array<D & { llave: string; d: D }> = [];
    for (const d of dimensiones) {
      const v = typeof d.valor === "string" ? d.valor.trim().toLowerCase() : "";
      if (!v) continue;
      out.push({ ...d, d, llave: `${ambito}|${d.etiqueta}|${v}` });
    }
    return out;
  }

  /**
   * Trae de la base las llaves que no están en memoria. Si dos peticiones
   * piden la misma a la vez, esperan la misma lectura.
   */
  private async cargar(llaves: string[]) {
    const faltan = llaves.filter((l) => !this.memoria.has(l));
    if (faltan.length === 0) return;
    const nuevas = faltan.filter((l) => !this.cargando.has(l));
    if (nuevas.length) {
      const lectura = this.leerDeLaBase(nuevas).finally(() => {
        for (const l of nuevas) this.cargando.delete(l);
      });
      for (const l of nuevas) this.cargando.set(l, lectura);
    }
    await Promise.all(
      faltan.map((l) => this.cargando.get(l) ?? Promise.resolve()),
    );
  }

  private async leerDeLaBase(llaves: string[]) {
    const porHash = new Map(llaves.map((l) => [hashDeLlave(l), l]));
    let filas: FilaLimite[] = [];
    try {
      filas = await this.db.query(
        `SELECT key, hits, "windowStartedAt", "blockedUntil", "expiresAt"
           FROM member_rate_limits WHERE key = ANY($1::text[]) AND "expiresAt" > now()`,
        [[...porHash.keys()]],
      );
    } catch (e) {
      // Sin base no hay mucho que hacer: se sigue con lo de la memoria.
      this.logger.warn(`No se pudieron leer los límites: ${String(e)}`);
      return;
    }
    for (const f of filas) {
      const llave = porHash.get(f.key);
      // Si mientras tanto otra petición ya la puso en memoria, gana esa.
      if (!llave || this.memoria.has(llave)) continue;
      this.memoria.set(llave, {
        n: Number(f.hits),
        desde: new Date(f.windowStartedAt).getTime(),
        hasta: f.blockedUntil ? new Date(f.blockedUntil).getTime() : 0,
        caduca: new Date(f.expiresAt).getTime(),
      });
    }
  }

  private async guardar(cambios: Array<[string, EstadoLimite]>, ahora: number) {
    const iso = (ms: number) => new Date(ms).toISOString();
    try {
      await this.db.query(
        `INSERT INTO member_rate_limits AS r (key, hits, "windowStartedAt", "blockedUntil", "expiresAt", "updatedAt")
         SELECT * FROM unnest($1::text[], $2::int[], $3::timestamptz[], $4::timestamptz[], $5::timestamptz[], $6::timestamptz[])
         ON CONFLICT (key) DO UPDATE
            SET hits = EXCLUDED.hits, "windowStartedAt" = EXCLUDED."windowStartedAt",
                "blockedUntil" = EXCLUDED."blockedUntil", "expiresAt" = EXCLUDED."expiresAt",
                "updatedAt" = EXCLUDED."updatedAt"
          WHERE r."updatedAt" <= EXCLUDED."updatedAt"`,
        [
          cambios.map(([l]) => hashDeLlave(l)),
          cambios.map(([, e]) => e.n),
          cambios.map(([, e]) => iso(e.desde)),
          cambios.map(([, e]) => (e.hasta > 0 ? iso(e.hasta) : null)),
          cambios.map(([, e]) => iso(e.caduca)),
          cambios.map(() => iso(ahora)),
        ],
      );
    } catch (e) {
      this.logger.warn(`No se pudo guardar un límite: ${String(e)}`);
    }
    if (ahora - this.ultimaPodaBase > 6 * 60 * 60 * 1000) {
      this.ultimaPodaBase = ahora;
      void this.db
        .query(`DELETE FROM member_rate_limits WHERE "expiresAt" < now()`)
        .catch(() => undefined);
    }
  }

  private podar(ahora: number) {
    if (ahora - this.ultimaPoda < 60_000) return;
    this.ultimaPoda = ahora;
    for (const [l, e] of this.memoria)
      if (e.caduca <= ahora) this.memoria.delete(l);
  }
}

function hashDeLlave(llave: string): string {
  return createHash("sha256").update(llave).digest("hex");
}
