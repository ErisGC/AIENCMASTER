import { HttpException } from "@nestjs/common";
import type { DataSource } from "typeorm";

import {
  anotarFalloProgresivo,
  claveDeIp,
  contarIntento,
  esperaTrasFallos,
  MemberRateLimitService,
  textoEspera,
  type EstadoLimite,
  type PoliticaLimite,
} from "./member-rate-limit";
import { LIMITES } from "./members.limits";

/**
 * La tabla member_rate_limits de mentiras: entiende las cuatro consultas del
 * servicio. Sobrevive entre instancias del servicio, como Postgres entre
 * reinicios de la API.
 */
function tablaFalsa() {
  const filas = new Map<
    string,
    {
      key: string;
      hits: number;
      windowStartedAt: Date;
      blockedUntil: Date | null;
      expiresAt: Date;
      updatedAt: Date;
    }
  >();
  const query = jest.fn((sql: string, p: unknown[] = []) => {
    const q = sql.replace(/\s+/g, " ").trim();
    const ahora = Date.now();
    if (q.startsWith("SELECT key, hits")) {
      const llaves = p[0] as string[];
      return Promise.resolve(
        [...filas.values()].filter(
          (f) => llaves.includes(f.key) && f.expiresAt.getTime() > ahora,
        ),
      );
    }
    if (q.startsWith("INSERT INTO member_rate_limits")) {
      const [keys, hits, desde, hasta, caduca, cambio] = p as [
        string[],
        number[],
        string[],
        Array<string | null>,
        string[],
        string[],
      ];
      keys.forEach((k, i) => {
        const previa = filas.get(k);
        if (previa && previa.updatedAt > new Date(cambio[i])) return;
        filas.set(k, {
          key: k,
          hits: hits[i],
          windowStartedAt: new Date(desde[i]),
          blockedUntil: hasta[i] ? new Date(hasta[i]) : null,
          expiresAt: new Date(caduca[i]),
          updatedAt: new Date(cambio[i]),
        });
      });
      return Promise.resolve([]);
    }
    if (q.startsWith("DELETE FROM member_rate_limits WHERE key")) {
      for (const k of p[0] as string[]) filas.delete(k);
      return Promise.resolve([]);
    }
    if (q.startsWith(`DELETE FROM member_rate_limits WHERE "expiresAt"`)) {
      return Promise.resolve([]);
    }
    return Promise.reject(new Error(`Consulta no prevista: ${q}`));
  });
  return { db: { query } as unknown as DataSource, filas, query };
}

let reloj = Date.UTC(2026, 11, 1, 15, 0, 0);
beforeEach(() => {
  reloj = Date.UTC(2026, 11, 1, 15, 0, 0);
  jest.spyOn(Date, "now").mockImplementation(() => reloj);
});
afterEach(() => jest.restoreAllMocks());
const avanzar = (seg: number) => (reloj += seg * 1000);

const politica = (persistir = true): PoliticaLimite => ({
  ambito: "prueba",
  ventanaSeg: 900,
  bloqueoSeg: 900,
  mensaje: "Demasiados intentos con la contraseña. Espera unos minutos.",
  dimensiones: [
    { etiqueta: "member", valor: "ana", max: 5 },
    { etiqueta: "ip", valor: "10.0.0.1", max: 20 },
  ],
  persistir,
});

describe("reglas puras", () => {
  it("ventana fija: pasa del tope y bloquea; al terminar el bloqueo empieza de cero", () => {
    let e: EstadoLimite | undefined;
    for (let i = 1; i <= 5; i++) {
      e = contarIntento(e, 1000, 900, 5, 900);
      expect(e.hasta).toBe(0);
    }
    e = contarIntento(e, 2000, 900, 5, 900);
    expect(e.n).toBe(6);
    expect(e.hasta).toBe(2000 + 900_000);
    e = contarIntento(e, 2000 + 900_000, 900, 5, 900);
    expect(e).toMatchObject({ n: 1, hasta: 0 });
  });

  it("espera progresiva: libres, luego se duplica hasta el tope", () => {
    const d = {
      etiqueta: "x",
      valor: "x",
      libres: 5,
      baseSeg: 2,
      topeSeg: 900,
      olvidoSeg: 3600,
    };
    expect([5, 6, 7, 8, 20, 99].map((n) => esperaTrasFallos(n, d))).toEqual([
      0, 2, 4, 8, 900, 900,
    ]);
    let e = anotarFalloProgresivo(undefined, 0, d);
    for (let i = 0; i < 9; i++) e = anotarFalloProgresivo(e, 1000, d);
    expect(e.n).toBe(10);
    // Una hora sin fallos: se olvida.
    expect(anotarFalloProgresivo(e, 1000 + 3_600_000, d).n).toBe(1);
  });

  it("las IP: IPv4 completa, IPv6 por su /64", () => {
    expect(claveDeIp("190.25.3.4")).toBe("190.25.3.4");
    expect(claveDeIp("::ffff:190.25.3.4")).toBe("190.25.3.4");
    expect(claveDeIp("2800:e2:2a80:1f2::1")).toBe("2800:e2:2a80:1f2::/64");
    expect(claveDeIp("2800:00e2:2a80:01f2:abcd:1:2:3")).toBe(
      "2800:e2:2a80:1f2::/64",
    );
    expect(claveDeIp("2800:e2::5")).toBe("2800:e2:0:0::/64");
    expect(claveDeIp(undefined)).toBeNull();
  });

  it("el mensaje dice cuánto esperar", () => {
    expect(textoEspera(1)).toBe("1 segundo");
    expect(textoEspera(45)).toBe("45 segundos");
    expect(textoEspera(120)).toBe("2 minutos");
    expect(textoEspera(3600)).toBe("1 hora");
  });
});

describe("límite por ventana", () => {
  it("el sexto intento responde 429 y los bloqueados no se cuentan", async () => {
    const t = tablaFalsa();
    const s = new MemberRateLimitService(t.db);
    for (let i = 0; i < 5; i++)
      await expect(s.consumir(politica())).resolves.toBeUndefined();
    const e = await s.consumir(politica()).catch((x: unknown) => x);
    expect(e).toBeInstanceOf(HttpException);
    expect((e as HttpException).getStatus()).toBe(429);
    expect((e as HttpException).getResponse()).toMatchObject({
      message: "Demasiados intentos con la contraseña. Espera unos minutos.",
      retryAfter: 900,
    });
    // Ya bloqueado: se rechaza sin sumar en la IP.
    for (let i = 0; i < 30; i++) await s.revisar(politica());
    avanzar(901);
    // Pasado el bloqueo vuelve a dejar; la IP no se llenó con los rechazados.
    await expect(s.consumir(politica())).resolves.toBeUndefined();
  });

  it("cien peticiones a la vez: pasan exactamente cinco (el conteo no se cruza)", async () => {
    const s = new MemberRateLimitService(tablaFalsa().db);
    const r = await Promise.all(
      Array.from({ length: 100 }, () => s.revisar(politica())),
    );
    expect(r.filter((x) => x === null)).toHaveLength(5);
  });

  it("sobrevive a un reinicio de la API (se guarda en la base)", async () => {
    const t = tablaFalsa();
    const antes = new MemberRateLimitService(t.db);
    for (let i = 0; i < 6; i++) await antes.revisar(politica());
    // Proceso nuevo, memoria vacía, misma base.
    const despues = new MemberRateLimitService(t.db);
    const r = await despues.revisar(politica());
    expect(r?.reintentarEn).toBeGreaterThan(800);
  });

  it("sin persistir no toca la base", async () => {
    const t = tablaFalsa();
    const s = new MemberRateLimitService(t.db);
    await s.revisar(politica(false));
    expect(t.query).not.toHaveBeenCalled();
  });

  it("en la base no quedan correos ni IPs en claro", async () => {
    const t = tablaFalsa();
    const s = new MemberRateLimitService(t.db);
    await s.anotarFallo(LIMITES.ingreso("ana@prueba.co", "190.25.3.4"));
    const llaves = [...t.filas.keys()];
    expect(llaves).toHaveLength(3);
    for (const k of llaves) {
      expect(k).toMatch(/^[0-9a-f]{64}$/);
      expect(k).not.toContain("ana");
    }
  });
});

describe("ingreso: espera progresiva sin bloquear a la dueña de la cuenta", () => {
  const EMAIL = "victima@prueba.co";

  it("desde la conexión del atacante la espera crece hasta 15 minutos", async () => {
    const s = new MemberRateLimitService(tablaFalsa().db);
    const p = LIMITES.ingreso(EMAIL, "200.1.1.1");
    for (let i = 0; i < 5; i++) {
      expect(await s.esperaPendiente(p)).toBeNull();
      await s.anotarFallo(p);
    }
    await s.anotarFallo(p);
    expect((await s.esperaPendiente(p))?.reintentarEn).toBe(2);
    for (let i = 0; i < 20; i++) {
      avanzar(1000);
      await s.anotarFallo(p);
    }
    const r = await s.esperaPendiente(p);
    expect(r?.reintentarEn).toBe(900);
    expect(r?.mensaje).toBe(
      "Demasiados intentos. Espera 15 minutos y vuelve a intentar.",
    );
  });

  it("un extraño con muchos fallos no deja a la dueña esperando más de un minuto", async () => {
    const s = new MemberRateLimitService(tablaFalsa().db);
    // El atacante, desde muchas IPs, falla 200 veces con el correo de ella.
    for (let i = 0; i < 200; i++)
      await s.anotarFallo(LIMITES.ingreso(EMAIL, `200.1.${i % 250}.9`));
    const suya = LIMITES.ingreso(EMAIL, "181.50.1.1");
    const r = await s.esperaPendiente(suya);
    expect(r === null || r.reintentarEn <= 60).toBe(true);
    avanzar(61);
    expect(await s.esperaPendiente(suya)).toBeNull();
  });

  it("al entrar bien se borra la cuenta de esa conexión", async () => {
    const s = new MemberRateLimitService(tablaFalsa().db);
    const p = LIMITES.ingreso(EMAIL, "181.50.1.1");
    for (let i = 0; i < 8; i++) await s.anotarFallo(p);
    expect(await s.esperaPendiente(p)).not.toBeNull();
    await s.limpiar(p.ambito, [p.dimensiones[0]]);
    expect(await s.esperaPendiente(p)).toBeNull();
  });
});
