import Fastify, { type FastifyInstance } from "fastify";

import {
  CABECERA_IP_PROXY,
  firmarIpDelProxy,
  registrarIpDelProxy,
  verificarIpDelProxy,
} from "./proxy-client-ip";
import { limitarCuerpoDeRutas } from "./route-body-limit";
import { confiarEnUnProxy } from './confianza-proxy';

/**
 * La web llama a la API desde el proxy de Vercel: sin esto, `request.ip` era
 * la IP de salida de Vercel, compartida por todos. Se prueba con una instancia
 * real de Fastify con la misma `trustProxy: 1` de main.ts, y con `inject`,
 * que recorre los mismos ganchos que una petición de verdad.
 */
const SECRETO =
  "s".repeat(16) + "-secreto-del-proxy-de-prueba-" + "x".repeat(8);
const RAILWAY = "10.0.0.5"; // el único proxy de confianza (el socket)
const VERCEL = "34.201.10.20"; // IP de salida de la función de Vercel
const CLIENTE = "203.0.113.9"; // quien navega de verdad
const ahora = () => Math.floor(Date.now() / 1000);

async function servidor(secreto: string | undefined, avisos: string[] = []) {
  const app = Fastify({ trustProxy: confiarEnUnProxy });
  registrarIpDelProxy(app, secreto, (m) => avisos.push(m));
  app.get("/ip", (req) => ({
    ip: req.ip,
    ips: req.ips,
    cabecera: req.headers[CABECERA_IP_PROXY] ?? null,
  }));
  await app.ready();
  return app;
}

async function pedir(
  app: FastifyInstance,
  cabeceras: Record<string, string> = {},
) {
  const res = await app.inject({
    method: "GET",
    url: "/ip",
    remoteAddress: RAILWAY,
    headers: { "x-forwarded-for": VERCEL, ...cabeceras },
  });
  return res.json<{ ip: string; ips: string[]; cabecera: string | null }>();
}

describe("IP del cliente detrás del proxy de la web", () => {
  let app: FastifyInstance;
  afterEach(async () => {
    await app?.close();
  });

  it("sin cabecera, request.ip es la que ve Railway (como antes)", async () => {
    app = await servidor(SECRETO);
    expect((await pedir(app)).ip).toBe(VERCEL);
  });

  it("con la cabecera firmada, request.ip pasa a ser la del cliente", async () => {
    app = await servidor(SECRETO);
    const r = await pedir(app, {
      [CABECERA_IP_PROXY]: firmarIpDelProxy(SECRETO, CLIENTE, ahora()),
    });
    expect(r.ip).toBe(CLIENTE);
    expect(r.ips[r.ips.length - 1]).toBe(CLIENTE);
    // Ningún módulo puede leerla después.
    expect(r.cabecera).toBeNull();
  });

  it("también funciona con IPv6", async () => {
    app = await servidor(SECRETO);
    const ip = "2001:db8::42";
    const r = await pedir(app, {
      [CABECERA_IP_PROXY]: firmarIpDelProxy(SECRETO, ip, ahora()),
    });
    expect(r.ip).toBe(ip);
  });

  it("una firma falsa no cambia nada y la cabecera se borra", async () => {
    app = await servidor(SECRETO);
    const r = await pedir(app, {
      [CABECERA_IP_PROXY]: firmarIpDelProxy(
        "otro-secreto".repeat(4),
        CLIENTE,
        ahora(),
      ),
    });
    expect(r.ip).toBe(VERCEL);
    expect(r.cabecera).toBeNull();
  });

  it("no se puede cambiar la IP de una cabecera ya firmada", async () => {
    app = await servidor(SECRETO);
    const firmada = firmarIpDelProxy(SECRETO, CLIENTE, ahora());
    const alterada = firmada.replace(CLIENTE, "198.51.100.1");
    expect((await pedir(app, { [CABECERA_IP_PROXY]: alterada })).ip).toBe(
      VERCEL,
    );
  });

  it("una cabecera de hace más de 60 s no vale (ni una del futuro)", async () => {
    app = await servidor(SECRETO);
    for (const ts of [ahora() - 61, ahora() + 61]) {
      const r = await pedir(app, {
        [CABECERA_IP_PROXY]: firmarIpDelProxy(SECRETO, CLIENTE, ts),
      });
      expect(r.ip).toBe(VERCEL);
    }
  });

  it("una IP mal formada, aunque esté firmada, no se acepta", async () => {
    app = await servidor(SECRETO);
    const r = await pedir(app, {
      [CABECERA_IP_PROXY]: firmarIpDelProxy(SECRETO, "999.1.1.1", ahora()),
    });
    expect(r.ip).toBe(VERCEL);
  });

  it("sin PROXY_IP_SECRET en la API todo sigue como hoy y la cabecera se borra", async () => {
    app = await servidor(undefined);
    const r = await pedir(app, {
      [CABECERA_IP_PROXY]: firmarIpDelProxy(SECRETO, CLIENTE, ahora()),
    });
    expect(r.ip).toBe(VERCEL);
    expect(r.cabecera).toBeNull();
  });

  it("un secreto demasiado corto se ignora con un aviso", async () => {
    const avisos: string[] = [];
    app = await servidor("corto", avisos);
    const r = await pedir(app, {
      [CABECERA_IP_PROXY]: firmarIpDelProxy("corto", CLIENTE, ahora()),
    });
    expect(r.ip).toBe(VERCEL);
    expect(avisos[0]).toMatch(/PROXY_IP_SECRET/);
  });

  it("verificarIpDelProxy rechaza basura sin lanzar", () => {
    for (const v of [
      undefined,
      "",
      "1.2.3.4",
      "1.2.3.4.abc.firma",
      ["a", "b"],
      `${CLIENTE}.${ahora()}.${"A".repeat(43)}`,
    ]) {
      expect(verificarIpDelProxy(v, SECRETO)).toBeNull();
    }
  });
});

describe("limitarCuerpoDeRutas", () => {
  it("rechaza (413) un cuerpo grande sólo en la ruta indicada", async () => {
    const app = Fastify();
    limitarCuerpoDeRutas(app, { "/analytics/hit": 4 * 1024 });
    app.post("/analytics/hit", () => ({ ok: true }));
    app.post("/otra", () => ({ ok: true }));
    await app.ready();
    const grande = "x".repeat(8 * 1024);
    const enviar = (url: string, payload: string) =>
      app.inject({
        method: "POST",
        url,
        payload,
        headers: { "content-type": "text/plain" },
      });
    expect((await enviar("/analytics/hit", grande)).statusCode).toBe(413);
    expect((await enviar("/analytics/hit", '{"k":"inicio"}')).statusCode).toBe(
      200,
    );
    expect((await enviar("/otra", grande)).statusCode).toBe(200);
    await app.close();
  });
});
