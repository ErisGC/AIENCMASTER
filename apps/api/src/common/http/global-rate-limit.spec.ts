import Fastify, { type FastifyInstance } from "fastify";

import {
  LIMITE_GLOBAL_POR_DEFECTO,
  MENSAJE_LIMITE_GLOBAL,
  fueraDelLimiteGlobal,
  limiteGlobalDesdeEntorno,
  registrarLimiteGlobal,
} from "./global-rate-limit";
import {
  CABECERA_IP_PROXY,
  firmarIpDelProxy,
  registrarIpDelProxy,
} from "./proxy-client-ip";
import { confiarEnUnProxy } from './confianza-proxy';

/**
 * Freno global por IP, probado con Fastify real (`trustProxy: 1`, como en
 * main.ts) y con el gancho de la IP del proxy registrado antes, igual que en
 * el arranque.
 */
const SECRETO = "z".repeat(40);
const TOPE = 5;

async function servidor(): Promise<FastifyInstance> {
  const app = Fastify({ trustProxy: confiarEnUnProxy });
  registrarIpDelProxy(app, SECRETO);
  registrarLimiteGlobal(app, {
    maxPorMinuto: TOPE,
    excluir: fueraDelLimiteGlobal,
  });
  app.get("/announcements", () => ({ ok: true }));
  app.get("/m/chat/stream", () => ({ ok: true }));
  app.post("/admin/announcements", () => ({ ok: true }));
  await app.ready();
  return app;
}

const desde = (
  app: FastifyInstance,
  ip: string,
  url = "/announcements",
  method: "GET" | "POST" | "OPTIONS" = "GET",
  headers: Record<string, string> = {},
) =>
  app.inject({
    method,
    url,
    remoteAddress: "10.0.0.5",
    headers: { "x-forwarded-for": ip, ...headers },
  });

describe("Freno global por IP", () => {
  let app: FastifyInstance;
  beforeEach(async () => {
    app = await servidor();
  });
  afterEach(async () => {
    await app.close();
  });

  it("deja pasar hasta el tope y después responde 429 en español", async () => {
    for (let i = 0; i < TOPE; i++) {
      expect((await desde(app, "198.51.100.1")).statusCode).toBe(200);
    }
    const res = await desde(app, "198.51.100.1");
    expect(res.statusCode).toBe(429);
    expect(res.json<{ message: string }>().message).toBe(MENSAJE_LIMITE_GLOBAL);
    expect(Number(res.headers["retry-after"])).toBeGreaterThan(0);
  });

  it("cada IP tiene su propia cuenta", async () => {
    for (let i = 0; i <= TOPE; i++) await desde(app, "198.51.100.2");
    expect((await desde(app, "198.51.100.3")).statusCode).toBe(200);
  });

  it("detrás del proxy de la web cuenta la IP firmada de cada visitante", async () => {
    const VERCEL = "34.201.10.20";
    const ahora = Math.floor(Date.now() / 1000);
    const via = (cliente: string) =>
      desde(app, VERCEL, "/announcements", "GET", {
        [CABECERA_IP_PROXY]: firmarIpDelProxy(SECRETO, cliente, ahora),
      });
    for (let i = 0; i <= TOPE; i++) await via("203.0.113.10");
    expect((await via("203.0.113.10")).statusCode).toBe(429);
    // Otro visitante que sale por la MISMA IP de Vercel no queda bloqueado.
    expect((await via("203.0.113.11")).statusCode).toBe(200);
  });

  it("el canal en vivo del chat y las cargas de archivos no cuentan", async () => {
    for (let i = 0; i < TOPE * 3; i++) {
      expect(
        (await desde(app, "198.51.100.4", "/m/chat/stream")).statusCode,
      ).toBe(200);
      expect(
        (await desde(app, "198.51.100.4", "/admin/announcements", "POST"))
          .statusCode,
      ).toBe(200);
    }
    // Y no gastaron la cuenta de esa IP.
    expect((await desde(app, "198.51.100.4")).statusCode).toBe(200);
  });

  it("lee el tope del entorno: vacío usa el de siempre, 0 lo apaga", () => {
    expect(limiteGlobalDesdeEntorno(undefined)).toBe(LIMITE_GLOBAL_POR_DEFECTO);
    expect(limiteGlobalDesdeEntorno("")).toBe(LIMITE_GLOBAL_POR_DEFECTO);
    expect(limiteGlobalDesdeEntorno("1200")).toBe(1200);
    expect(limiteGlobalDesdeEntorno("0")).toBe(0);
    expect(limiteGlobalDesdeEntorno("mucho")).toBe(LIMITE_GLOBAL_POR_DEFECTO);
  });

  it("con tope 0 no registra nada", async () => {
    const otra = Fastify();
    const addHook = jest.spyOn(otra, "addHook");
    registrarLimiteGlobal(otra, { maxPorMinuto: 0 });
    expect(addHook).not.toHaveBeenCalled();
    await otra.close();
  });
});
