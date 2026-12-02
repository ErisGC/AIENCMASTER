import { Test } from "@nestjs/testing";
import { getDataSourceToken } from "@nestjs/typeorm";

import { LugaresService } from "./analytics.places";
import {
  AnalyticsService,
  MAX_CELDAS_NUEVAS_DIA,
  MAX_CONTEOS_POR_IP_DIA,
  MAX_VISITANTES_POR_IP_DIA,
  MAX_VISTOS,
  MAX_ZONAS_POR_IP_DIA,
} from "./analytics.service";

/**
 * Regresión de abuso del contador público (/analytics/hit, sin
 * autenticación): el identificador de visitante y el objetivo los elegía el
 * navegador. Un script podía inflar las estadísticas, llenar la base con
 * filas de objetivos inventados, hacer crecer sin fin el mapa en memoria y,
 * con miles de objetivos falsos, congelar la API al abrir las estadísticas.
 */
const UA =
  "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36";
const ANUNCIO = "2f1c8a3e-9b7d-4c1a-8e2f-3a4b5c6d7e8f";
const NUEVO = "7a7a7a7a-1111-4222-8333-444444444444";
const INVENTADO = "0b0b0b0b-1111-4222-8333-555555555555";
const IGLESIA = "9c9c9c9c-1111-4222-8333-666666666666";

describe("AnalyticsService — contador público", () => {
  let service: AnalyticsService;
  let anuncios: string[];
  let ahora: number;
  const db = { query: jest.fn() };
  const lugares = { conocer: jest.fn(), pendientes: jest.fn() };

  const llamadas = () => db.query.mock.calls as Array<[string, unknown?]>;
  const insertsDe = (tabla: string) =>
    llamadas().filter(
      ([sql]) => sql.includes("INSERT") && sql.includes(`INTO ${tabla} `),
    );
  const cargasDeObjetivos = () =>
    llamadas().filter(([sql]) => sql.includes("FROM announcements")).length;

  const hit = (cuerpo: Record<string, unknown>, ip = "203.0.113.1") =>
    service.registrar(JSON.stringify(cuerpo), UA, ip);

  beforeEach(async () => {
    jest.clearAllMocks();
    anuncios = [ANUNCIO];
    ahora = 1_800_000_000_000;
    jest.spyOn(Date, "now").mockImplementation(() => ahora);
    db.query.mockImplementation((sql: string) => {
      if (sql.includes("FROM announcements"))
        return Promise.resolve(anuncios.map((id) => ({ id })));
      if (sql.includes('FROM churches WHERE "isActive"'))
        return Promise.resolve([{ id: IGLESIA }]);
      return Promise.resolve([]);
    });
    const module = await Test.createTestingModule({
      providers: [
        AnalyticsService,
        { provide: getDataSourceToken(), useValue: db },
        { provide: LugaresService, useValue: lugares },
      ],
    }).compile();
    service = module.get(AnalyticsService);
  });

  afterEach(() => jest.restoreAllMocks());

  it("cuenta una visita normal a un anuncio que existe", async () => {
    await expect(
      hit({ k: "anuncio", t: ANUNCIO, v: "visitante-1" }),
    ).resolves.toBe(true);
    expect(insertsDe("analytics_daily")).toHaveLength(1);
    expect(insertsDe("analytics_visitors")).toHaveLength(1);
  });

  it("ignora objetivos inventados: no crean filas", async () => {
    for (let i = 0; i < 50; i++) {
      const t = `0b0b0b0b-1111-4222-8333-${String(i).padStart(12, "0")}`;
      await hit({ k: "anuncio", t, v: `visitante-${i}` });
    }
    expect(insertsDe("analytics_daily")).toHaveLength(0);
    // Y no fuerzan una consulta por envío: una carga inicial y nada más.
    expect(cargasDeObjetivos()).toBe(1);
  });

  it("una iglesia inactiva o desconocida no cuenta; una activa sí", async () => {
    await hit({ k: "iglesia", t: INVENTADO });
    expect(insertsDe("analytics_daily")).toHaveLength(0);
    await hit({ k: "descarga_iglesia", t: IGLESIA });
    expect(insertsDe("analytics_daily")).toHaveLength(1);
  });

  it("algo recién publicado empieza a contar tras refrescar la lista", async () => {
    await hit({ k: "anuncio", t: NUEVO, v: "visitante-1" });
    expect(insertsDe("analytics_daily")).toHaveLength(0);
    anuncios.push(NUEVO);
    ahora += 61_000;
    await hit({ k: "anuncio", t: NUEVO, v: "visitante-1" });
    expect(insertsDe("analytics_daily")).toHaveLength(1);
  });

  it("rotar el identificador de visitante desde una IP no infla visitas", async () => {
    for (let i = 0; i < 200; i++) {
      await hit({ k: "anuncio", t: ANUNCIO, v: `falso-${i}-xxxx` });
    }
    // Los primeros cuentan como visitantes distintos; después, la IP cuenta
    // como una sola persona y se deduplica.
    expect(insertsDe("analytics_daily")).toHaveLength(
      MAX_VISITANTES_POR_IP_DIA + 1,
    );
    expect(insertsDe("analytics_visitors")).toHaveLength(
      MAX_VISITANTES_POR_IP_DIA,
    );
  });

  it("otra IP (otra familia, otro equipo) sigue contando", async () => {
    for (let i = 0; i < 40; i++) {
      await hit({ k: "inicio", v: `falso-${i}-xxxx` }, "198.51.100.1");
    }
    const antes = insertsDe("analytics_daily").length;
    await hit({ k: "inicio", v: "visitante-real" }, "198.51.100.2");
    expect(insertsDe("analytics_daily").length).toBe(antes + 1);
  });

  it("una IP no suma más de un tope diario de conteos", async () => {
    for (let i = 0; i < MAX_CONTEOS_POR_IP_DIA + 50; i++) {
      ahora += 31 * 60 * 1000; // pasa la ventana de repetidos
      await hit({ k: "inicio", v: "el-mismo-visitante" });
    }
    expect(insertsDe("analytics_daily")).toHaveLength(MAX_CONTEOS_POR_IP_DIA);
  });

  it("una IP no reporta más de unas pocas zonas al día", async () => {
    for (let i = 0; i < 40; i++) {
      await hit({
        k: "ubicacion",
        la: 4 + i / 10,
        lo: -74,
        v: `zona-${i}-xxxx`,
      });
    }
    expect(insertsDe("analytics_places_daily")).toHaveLength(
      MAX_ZONAS_POR_IP_DIA,
    );
    expect(lugares.conocer).toHaveBeenCalledTimes(MAX_ZONAS_POR_IP_DIA);
  });

  it("hay un tope diario de celdas nuevas del mapa (y de geocodificación)", async () => {
    for (let i = 0; i < MAX_CELDAS_NUEVAS_DIA + 40; i++) {
      await hit(
        { k: "ubicacion", la: -60 + i / 10, lo: 10 },
        `10.1.${Math.floor(i / 200)}.${i % 200}`,
      );
    }
    expect(lugares.conocer).toHaveBeenCalledTimes(MAX_CELDAS_NUEVAS_DIA);
    // Una celda ya conocida hoy sigue sumando.
    await hit({ k: "ubicacion", la: -60, lo: 10 }, "10.9.9.9");
    expect(insertsDe("analytics_places_daily")).toHaveLength(
      MAX_CELDAS_NUEVAS_DIA + 1,
    );
  });

  it("el mapa de repetidos tiene tope", () => {
    const interno = service as unknown as {
      recordar(c: string, a: number, v: number): boolean;
      vistos: Map<string, number>;
    };
    for (let i = 0; i < MAX_VISTOS + 500; i++) {
      interno.recordar(`clave-${i}`, ahora, 30 * 60 * 1000);
    }
    expect(interno.vistos.size).toBe(MAX_VISTOS);
    // Lo más viejo se fue; lo reciente sigue deduplicándose.
    expect(interno.vistos.has("clave-0")).toBe(false);
    expect(interno.recordar(`clave-${MAX_VISTOS + 499}`, ahora, 60_000)).toBe(
      false,
    );
  });

  it("las estadísticas con miles de objetivos se calculan sin congelar la API", async () => {
    const filas = Array.from({ length: 20_000 }, (_, i) => ({
      kind: "anuncio",
      objetivo: `00000000-0000-4000-8000-${String(i).padStart(12, "0")}`,
      n: 1,
    }));
    db.query.mockImplementation((sql: string) => {
      if (sql.includes('"targetId" AS objetivo')) return Promise.resolve(filas);
      return Promise.resolve([]);
    });
    const inicio = performance.now();
    const r = await service.reporte();
    expect(performance.now() - inicio).toBeLessThan(2000);
    expect(r.publico.anuncios).toHaveLength(10);
    expect(r.publico.anuncios[0]).toMatchObject({
      titulo: "Anuncio eliminado",
      vistas: 1,
    });
  });
});
