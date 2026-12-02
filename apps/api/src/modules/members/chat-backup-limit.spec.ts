import { Body, Controller, Put } from "@nestjs/common";
import {
  FastifyAdapter,
  type NestFastifyApplication,
} from "@nestjs/platform-fastify";
import { Test } from "@nestjs/testing";
import type { DataSource } from "typeorm";

import {
  ampliarLimiteDelRespaldo,
  LIMITE_CUERPO_RESPALDO,
  MAX_RESPALDOS_A_LA_VEZ,
} from "./chat-backup-limit";
import { MemberAuthService } from "./member-auth";
import { MemberRateLimitService } from "./member-rate-limit";
import { LIMITES } from "./members.limits";

/** Lo que hace esperar al controlador de prueba (para simular subidas en curso). */
const espera: { promesa: Promise<void> | null; entro: () => void } = {
  promesa: null,
  entro: () => undefined,
};

/** Misma ruta que el respaldo real, sin base de datos detrás. */
@Controller("m/chat")
class RespaldoDePrueba {
  static llamadas = 0;

  @Put("backup")
  async guardar(@Body() body: { blob: string }) {
    RespaldoDePrueba.llamadas++;
    espera.entro();
    if (espera.promesa) await espera.promesa;
    return { largo: body.blob.length };
  }
}

/** Cualquier otra ruta con JSON: debe seguir con el tope de 1 MiB. */
@Controller("m/otra")
class OtraRuta {
  @Put()
  guardar(@Body() body: { blob: string }) {
    return { largo: body.blob.length };
  }
}

const MiB = 1024 * 1024;

/** Cada token es una persona distinta, para que los límites no se crucen. */
const cuentas: Record<
  string,
  { id: string; status: string; mustChangePassword: boolean }
> = {};
function cuenta(token: string, status = "ACTIVE", mustChangePassword = false) {
  cuentas[token] = { id: `id-${token}`, status, mustChangePassword };
  return token;
}

describe("respaldo del chat: tope del cuerpo y revisión antes de leerlo", () => {
  let app: NestFastifyApplication;
  let limites: MemberRateLimitService;
  const resolve = jest.fn((token: string) =>
    Promise.resolve(
      cuentas[token]
        ? {
            member: { ...cuentas[token], tempPasswordExpiresAt: null },
            session: {},
          }
        : null,
    ),
  );

  beforeAll(async () => {
    limites = new MemberRateLimitService({
      query: jest.fn(() => Promise.resolve([])),
    } as unknown as DataSource);
    const mod = await Test.createTestingModule({
      controllers: [RespaldoDePrueba, OtraRuta],
      providers: [
        { provide: MemberAuthService, useValue: { resolve } },
        { provide: MemberRateLimitService, useValue: limites },
      ],
    }).compile();
    app = mod.createNestApplication<NestFastifyApplication>(
      new FastifyAdapter(),
      { logger: false },
    );
    ampliarLimiteDelRespaldo(app);
    await app.init();
    await app.getHttpAdapter().getInstance().ready();
  });

  afterAll(() => app.close());
  beforeEach(() => {
    resolve.mockClear();
    RespaldoDePrueba.llamadas = 0;
  });

  const cuerpo = (n: number) =>
    JSON.stringify({ blob: "a".repeat(n), password: "x" });
  const poner = (url: string, payload: string, token?: string) =>
    app.inject({
      method: "PUT",
      url,
      payload,
      headers: {
        "content-type": "application/json",
        ...(token ? { authorization: `Bearer ${token}` } : {}),
      },
    });

  it("las demás rutas siguen cortando en 1 MiB", async () => {
    const r = await poner("/m/otra", cuerpo(2 * MiB), cuenta("otra-ruta-1"));
    expect(r.statusCode).toBe(413);
  });

  it("un respaldo de varios MB entra con una cuenta activa", async () => {
    const t = cuenta("activa-grande");
    const r = await poner("/m/chat/backup", cuerpo(5 * MiB), t);
    expect(r.statusCode).toBe(200);
    expect(r.json()).toEqual({ largo: 5 * MiB });
    expect(resolve).toHaveBeenCalledWith(t);
  });

  it("sin sesión responde 401 antes de leer el cuerpo grande", async () => {
    const sin = await poner("/m/chat/backup", cuerpo(3 * MiB));
    expect(sin.statusCode).toBe(401);
    expect(sin.json()).toMatchObject({ code: "MEMBER_SESSION_INVALID" });
    expect(resolve).not.toHaveBeenCalled();
    const mala = await poner("/m/chat/backup", cuerpo(3 * MiB), "otro-token");
    expect(mala.statusCode).toBe(401);
  });

  it("una cuenta pendiente recibe 403 sin que se lea el cuerpo (ni siquiera uno gigante)", async () => {
    const t = cuenta("pendiente", "PENDING");
    // Más grande que el tope: si se leyera, la respuesta sería 413.
    const r = await poner(
      "/m/chat/backup",
      cuerpo(LIMITE_CUERPO_RESPALDO + 10),
      t,
    );
    expect(r.statusCode).toBe(403);
    expect(r.json()).toMatchObject({ code: "MEMBER_PENDING" });
    expect(RespaldoDePrueba.llamadas).toBe(0);
    const s = await poner(
      "/m/chat/backup",
      cuerpo(10),
      cuenta("suspendida", "SUSPENDED"),
    );
    expect(s.statusCode).toBe(403);
    expect(s.json()).toMatchObject({ code: "MEMBER_SUSPENDED" });
  });

  it("con la contraseña temporal sin cambiar, 403 antes de leer", async () => {
    const r = await poner(
      "/m/chat/backup",
      cuerpo(LIMITE_CUERPO_RESPALDO + 10),
      cuenta("temporal", "ACTIVE", true),
    );
    expect(r.statusCode).toBe(403);
    expect(r.json()).toMatchObject({ code: "MEMBER_MUST_CHANGE_PASSWORD" });
  });

  it("por encima del tope del respaldo sigue siendo 413", async () => {
    const r = await poner(
      "/m/chat/backup",
      cuerpo(LIMITE_CUERPO_RESPALDO + 10),
      cuenta("activa-tope"),
    );
    expect(r.statusCode).toBe(413);
  });

  it("la séptima subida en una hora responde 429 sin leer el cuerpo", async () => {
    const t = cuenta("seis-por-hora");
    for (let i = 0; i < 6; i++) {
      expect((await poner("/m/chat/backup", cuerpo(10), t)).statusCode).toBe(
        200,
      );
    }
    const r = await poner("/m/chat/backup", cuerpo(2 * MiB), t);
    expect(r.statusCode).toBe(429);
    expect(r.headers["retry-after"]).toBeDefined();
    expect(RespaldoDePrueba.llamadas).toBe(6);
  });

  it("con la contraseña del respaldo bloqueada, 429 antes de leer el cuerpo", async () => {
    const t = cuenta("clave-agotada");
    // Cinco intentos de contraseña ya gastados (y uno más que bloquea).
    for (let i = 0; i < 6; i++)
      await limites.revisar(LIMITES.claveDeRespaldo(`id-${t}`, "127.0.0.1"));
    const r = await poner("/m/chat/backup", cuerpo(2 * MiB), t);
    expect(r.statusCode).toBe(429);
    expect(r.json()).toMatchObject({
      message: "Demasiados intentos. Espera una hora.",
    });
    expect(RespaldoDePrueba.llamadas).toBe(0);
  });

  it("una subida a la vez por persona y pocas en todo el proceso", async () => {
    let soltar: () => void = () => undefined;
    const entradas: Array<() => void> = [];
    espera.promesa = new Promise<void>((r) => (soltar = r));
    espera.entro = () => entradas.shift()?.();
    const entro = () => new Promise<void>((r) => entradas.push(r));

    const t1 = cuenta("en-curso-1");
    const yaEntro = entro();
    const primera = poner("/m/chat/backup", cuerpo(10), t1);
    await yaEntro;
    const segunda = await poner("/m/chat/backup", cuerpo(10), t1);
    expect(segunda.statusCode).toBe(429);
    expect(segunda.json()).toMatchObject({ code: "BACKUP_BUSY" });

    // Llenan el proceso otras personas.
    const otras: Array<Promise<unknown>> = [];
    for (let i = 2; i <= MAX_RESPALDOS_A_LA_VEZ; i++) {
      const listo = entro();
      otras.push(poner("/m/chat/backup", cuerpo(10), cuenta(`en-curso-${i}`)));
      await listo;
    }
    const llena = await poner(
      "/m/chat/backup",
      cuerpo(10),
      cuenta("en-curso-extra"),
    );
    expect(llena.statusCode).toBe(429);

    soltar();
    expect((await primera).statusCode).toBe(200);
    await Promise.all(otras);
    espera.promesa = null;
    espera.entro = () => undefined;
    // Terminada la primera, el turno queda libre.
    expect((await poner("/m/chat/backup", cuerpo(10), t1)).statusCode).toBe(
      200,
    );
  });
});
