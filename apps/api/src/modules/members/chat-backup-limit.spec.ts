import { Body, Controller, Put } from "@nestjs/common";
import {
  FastifyAdapter,
  type NestFastifyApplication,
} from "@nestjs/platform-fastify";
import { Test } from "@nestjs/testing";

import {
  ampliarLimiteDelRespaldo,
  LIMITE_CUERPO_RESPALDO,
} from "./chat-backup-limit";
import { MemberAuthService } from "./member-auth";

/** Misma ruta que el respaldo real, sin base de datos detrás. */
@Controller("m/chat")
class RespaldoDePrueba {
  @Put("backup")
  guardar(@Body() body: { blob: string }) {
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

const TOKEN = "token-de-prueba-valido-123456";
const MiB = 1024 * 1024;

describe("tope del cuerpo del respaldo del chat", () => {
  let app: NestFastifyApplication;
  const resolve = jest.fn((token: string) =>
    Promise.resolve(token === TOKEN ? { member: {}, session: {} } : null),
  );

  beforeAll(async () => {
    const mod = await Test.createTestingModule({
      controllers: [RespaldoDePrueba, OtraRuta],
      providers: [{ provide: MemberAuthService, useValue: { resolve } }],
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
  beforeEach(() => resolve.mockClear());

  const cuerpo = (n: number) => JSON.stringify({ blob: "a".repeat(n) });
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

  it("las demás rutas siguen cortando en 1 MiB (por eso fallaba el respaldo)", async () => {
    const r = await poner("/m/otra", cuerpo(2 * MiB), TOKEN);
    expect(r.statusCode).toBe(413);
  });

  it("un respaldo de varios MB entra con sesión", async () => {
    const r = await poner("/m/chat/backup", cuerpo(5 * MiB), TOKEN);
    expect(r.statusCode).toBe(200);
    expect(r.json()).toEqual({ largo: 5 * MiB });
    expect(resolve).toHaveBeenCalledWith(TOKEN);
  });

  it("sin sesión responde 401 antes de leer el cuerpo grande", async () => {
    const sin = await poner("/m/chat/backup", cuerpo(3 * MiB));
    expect(sin.statusCode).toBe(401);
    expect(sin.json()).toMatchObject({ code: "MEMBER_SESSION_INVALID" });
    expect(resolve).not.toHaveBeenCalled();

    const mala = await poner("/m/chat/backup", cuerpo(3 * MiB), "otro-token");
    expect(mala.statusCode).toBe(401);
  });

  it("por encima del tope del respaldo sigue siendo 413", async () => {
    const r = await poner(
      "/m/chat/backup",
      cuerpo(LIMITE_CUERPO_RESPALDO + 10),
      TOKEN,
    );
    expect(r.statusCode).toBe(413);
  });
});
