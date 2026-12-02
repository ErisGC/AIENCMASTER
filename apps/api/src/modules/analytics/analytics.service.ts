import { Injectable, Logger } from "@nestjs/common";
import { InjectDataSource } from "@nestjs/typeorm";
import { createHmac } from "node:crypto";
import { DataSource } from "typeorm";

import {
  GrupoConteo,
  NO_HUMANO,
  TIPOS_CONTEO,
  ZERO_UUID,
  diaBogota,
  validarConteo,
  validarUbicacion,
  type UbicacionValida,
} from "./analytics.kinds";
import { LugaresService } from "./analytics.places";

/** Una misma persona viendo lo mismo varias veces seguidas cuenta una vez. */
const VENTANA_REPETIDO_MS = 30 * 60 * 1000;
/** La zona de una persona cuenta una vez al día. */
const VENTANA_UBICACION_MS = 20 * 60 * 60 * 1000;
/** Lo más largo que se puede consultar de una vez. */
const MAX_DIAS = 366;
/** Las huellas de visitantes se guardan algo más de un año. */
const RETENCION_VISITANTES_DIAS = 400;

/*
 * Topes del contador público. El endpoint no pide autenticación y el
 * identificador de visitante (`v`) lo elige el navegador: sin estos topes un
 * script con un `v` y un objetivo distintos en cada envío sumaba visitas
 * falsas, creaba filas sin fin en la base (que en el plan gratuito de Neon
 * bloquean las escrituras de toda la plataforma al llenarse) y hacía crecer
 * sin límite el mapa de repetidos en memoria.
 */

/** Visitantes distintos que cuentan como tales desde una misma IP al día. */
export const MAX_VISITANTES_POR_IP_DIA = 20;
/** Conteos que suma una misma IP al día (una persona real no llega ni cerca). */
export const MAX_CONTEOS_POR_IP_DIA = 1000;
/** Zonas distintas que puede reportar una IP al día. */
export const MAX_ZONAS_POR_IP_DIA = 10;
/** Huellas de visitante nuevas al día en toda la plataforma. */
export const MAX_VISITANTES_DIA = 20_000;
/** Celdas del mapa nuevas al día (y por tanto consultas al geocodificador). */
export const MAX_CELDAS_NUEVAS_DIA = 300;
/** IPs que se siguen a la vez para los topes diarios. */
const MAX_IPS_SEGUIDAS = 20_000;
/** Entradas del mapa de repetidos. */
export const MAX_VISTOS = 50_000;
/** La lista de anuncios, iglesias y estudios se refresca cada 5 minutos. */
const OBJETIVOS_VIGENCIA_MS = 5 * 60 * 1000;
/** Ante un identificador desconocido, se vuelve a mirar como mucho cada minuto. */
const OBJETIVOS_REINTENTO_MS = 60 * 1000;

type FamiliaObjetivo = "anuncio" | "iglesia" | "estudio";

const FAMILIA_DE: Record<string, FamiliaObjetivo> = {
  anuncio: "anuncio",
  descarga_anuncio: "anuncio",
  video_anuncio: "anuncio",
  iglesia: "iglesia",
  descarga_iglesia: "iglesia",
  estudio: "estudio",
};

interface CuentaDeIp {
  dia: string;
  conteos: number;
  zonas: number;
  /** Huellas cortas (32 bits) de los `v` vistos hoy desde esta IP. */
  visitantes: Set<number>;
}

/** FNV-1a de 32 bits: basta para distinguir unos pocos `v` por IP. */
function huellaCorta(texto: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < texto.length; i++) {
    h ^= texto.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h;
}

const DIA = /^\d{4}-\d{2}-\d{2}$/;

function sumarDias(dia: string, n: number): string {
  const [y, m, d] = dia.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d + n)).toISOString().slice(0, 10);
}

function diasEntre(desde: string, hasta: string): number {
  const a = Date.parse(`${desde}T00:00:00Z`);
  const b = Date.parse(`${hasta}T00:00:00Z`);
  return Math.round((b - a) / 86_400_000);
}

@Injectable()
export class AnalyticsService {
  private readonly logger = new Logger(AnalyticsService.name);
  private readonly vistos = new Map<string, number>();
  private ultimoBarrido = 0;
  private ultimaLimpieza = "";
  /** Topes diarios por IP (se reinician al cambiar el día). */
  private readonly porIp = new Map<string, CuentaDeIp>();
  /** Topes diarios de toda la plataforma. */
  private diario = { dia: "", visitantes: 0, celdas: new Set<string>() };
  /** Anuncios, iglesias activas y estudios publicados que se pueden contar. */
  private objetivos: Record<FamiliaObjetivo, Set<string>> | null = null;
  private objetivosEn = 0;
  private cargandoObjetivos: Promise<void> | null = null;

  constructor(
    @InjectDataSource() private readonly db: DataSource,
    private readonly lugares: LugaresService,
  ) {}

  /* ── Conteo público ── */

  /**
   * Suma uno a lo que el navegador dice que se vio o descargó. Ignora en
   * silencio lo que no es de una persona, no está en la lista, no existe o
   * pasa de los topes.
   */
  async registrar(
    raw: unknown,
    userAgent: string | undefined,
    ip: string | null,
  ) {
    const ua = (userAgent ?? "").trim();
    if (!ua || NO_HUMANO.test(ua)) return false;
    const zona = validarUbicacion(raw);
    if (zona) return this.registrarZona(zona, ip);
    const conteo = validarConteo(raw);
    if (!conteo) return false;

    // Sólo cuenta lo que existe y es público: un identificador inventado ya
    // no crea filas nuevas en la base.
    if (
      conteo.objetivo !== ZERO_UUID &&
      !(await this.objetivoConocido(conteo.tipo, conteo.objetivo))
    ) {
      return false;
    }

    const dia = diaBogota();
    const ahora = Date.now();
    const cuenta = this.cuentaDe(ip, dia);
    if (cuenta.conteos >= MAX_CONTEOS_POR_IP_DIA) return false;

    // El `v` del navegador se cree sólo hasta cierto número de visitantes por
    // IP al día; pasado eso, lo que llegue de esa IP cuenta como una sola
    // persona (se deduplica por IP y no suma visitantes únicos).
    let visitante = conteo.visitante;
    if (visitante) {
      const h = huellaCorta(visitante);
      if (!cuenta.visitantes.has(h)) {
        if (cuenta.visitantes.size >= MAX_VISITANTES_POR_IP_DIA)
          visitante = null;
        else cuenta.visitantes.add(h);
      }
    }

    const quien = visitante ?? `ip:${ip ?? "?"}`;
    const clave = `${quien}|${conteo.tipo}|${conteo.objetivo}`;
    if (!this.recordar(clave, ahora, VENTANA_REPETIDO_MS)) return false;
    cuenta.conteos++;

    await this.db.query(
      `INSERT INTO analytics_daily (day, kind, "targetId", count)
       VALUES ($1, $2, $3, 1)
       ON CONFLICT (day, kind, "targetId")
       DO UPDATE SET count = analytics_daily.count + 1`,
      [dia, conteo.tipo, conteo.objetivo],
    );

    if (
      visitante &&
      TIPOS_CONTEO[conteo.tipo].grupo === "visita" &&
      this.hayCupoDeVisitantes(dia)
    ) {
      const huella = createHmac(
        "sha256",
        process.env.ADMIN_SESSION_SECRET ?? "aienc",
      )
        .update(`${dia}|${visitante}`)
        .digest("base64url")
        .slice(0, 32);
      await this.db.query(
        `INSERT INTO analytics_visitors (day, "visitorHash") VALUES ($1, $2)
         ON CONFLICT DO NOTHING`,
        [dia, huella],
      );
    }

    if (this.ultimaLimpieza !== dia) {
      this.ultimaLimpieza = dia;
      await this.db
        .query(`DELETE FROM analytics_visitors WHERE day < $1`, [
          sumarDias(dia, -RETENCION_VISITANTES_DIAS),
        ])
        .catch((e: unknown) => this.logger.warn(`Limpieza: ${String(e)}`));
    }
    return true;
  }

  /** Una persona que aceptó compartir su zona: suma uno a esa celda del día. */
  private async registrarZona(zona: UbicacionValida, ip: string | null) {
    const ahora = Date.now();
    const dia = diaBogota();
    const cuenta = this.cuentaDe(ip, dia);
    if (cuenta.zonas >= MAX_ZONAS_POR_IP_DIA) return false;

    const clave = `${zona.visitante ?? `ip:${ip ?? "?"}`}|ubicacion`;
    if (!this.recordar(clave, ahora, VENTANA_UBICACION_MS)) return false;

    // Una celda que hoy no ha aparecido crea filas nuevas (y una consulta al
    // geocodificador): hay un tope diario para toda la plataforma.
    this.reiniciarDiario(dia);
    const celda = `${zona.lat10},${zona.lon10}`;
    if (!this.diario.celdas.has(celda)) {
      if (this.diario.celdas.size >= MAX_CELDAS_NUEVAS_DIA) return false;
      this.diario.celdas.add(celda);
    }
    cuenta.zonas++;

    await this.db.query(
      `INSERT INTO analytics_places_daily (day, lat10, lon10, count)
       VALUES ($1, $2, $3, 1)
       ON CONFLICT (day, lat10, lon10)
       DO UPDATE SET count = analytics_places_daily.count + 1`,
      [dia, zona.lat10, zona.lon10],
    );
    await this.lugares.conocer(zona.lat10, zona.lon10);
    return true;
  }

  /**
   * Anota una clave en el mapa de repetidos. Devuelve false si ya se vio
   * dentro de la ventana.
   *
   * El mapa tiene tope (se descartan las más antiguas) y el barrido completo
   * se hace como mucho una vez por minuto. Antes, pasadas 20 000 entradas,
   * cada visita recorría el mapa entero, que además no dejaba de crecer.
   */
  private recordar(clave: string, ahora: number, ventana: number): boolean {
    const antes = this.vistos.get(clave);
    if (antes !== undefined && ahora - antes < ventana) return false;
    // Borrar y volver a poner deja la clave al final: el orden del mapa es el
    // de uso, y lo primero es lo más viejo.
    this.vistos.delete(clave);
    this.vistos.set(clave, ahora);
    while (this.vistos.size > MAX_VISTOS) {
      const masVieja = this.vistos.keys().next().value;
      if (masVieja === undefined) break;
      this.vistos.delete(masVieja);
    }
    if (ahora - this.ultimoBarrido >= 60_000) {
      this.ultimoBarrido = ahora;
      this.olvidarViejos(ahora);
    }
    return true;
  }

  private olvidarViejos(ahora: number) {
    for (const [k, t] of this.vistos) {
      const ventana = k.endsWith("|ubicacion")
        ? VENTANA_UBICACION_MS
        : VENTANA_REPETIDO_MS;
      if (ahora - t >= ventana) this.vistos.delete(k);
    }
  }

  /** Topes del día de una IP; el mapa no pasa de MAX_IPS_SEGUIDAS entradas. */
  private cuentaDe(ip: string | null, dia: string): CuentaDeIp {
    const clave = ip ?? "?";
    let cuenta = this.porIp.get(clave);
    if (!cuenta || cuenta.dia !== dia) {
      cuenta = { dia, conteos: 0, zonas: 0, visitantes: new Set() };
    }
    this.porIp.delete(clave);
    this.porIp.set(clave, cuenta);
    while (this.porIp.size > MAX_IPS_SEGUIDAS) {
      const masVieja = this.porIp.keys().next().value;
      if (masVieja === undefined) break;
      this.porIp.delete(masVieja);
    }
    return cuenta;
  }

  private reiniciarDiario(dia: string) {
    if (this.diario.dia !== dia) {
      this.diario = { dia, visitantes: 0, celdas: new Set() };
    }
  }

  private hayCupoDeVisitantes(dia: string): boolean {
    this.reiniciarDiario(dia);
    if (this.diario.visitantes >= MAX_VISITANTES_DIA) return false;
    this.diario.visitantes++;
    return true;
  }

  /**
   * Si el identificador corresponde a algo publicado de esa clase: un
   * anuncio, una iglesia activa o un estudio de una iglesia activa.
   */
  private async objetivoConocido(tipo: string, id: string): Promise<boolean> {
    const familia = FAMILIA_DE[tipo];
    if (!familia) return false;
    if (
      !this.objetivos ||
      Date.now() - this.objetivosEn > OBJETIVOS_VIGENCIA_MS
    ) {
      await this.cargarObjetivos();
    }
    if (this.objetivos?.[familia].has(id)) return true;
    // Algo recién publicado puede no estar aún en la lista. Se vuelve a mirar,
    // pero como mucho una vez por minuto: identificadores inventados no
    // pueden forzar una consulta por envío.
    if (Date.now() - this.objetivosEn >= OBJETIVOS_REINTENTO_MS) {
      await this.cargarObjetivos();
      return this.objetivos?.[familia].has(id) ?? false;
    }
    return false;
  }

  private cargarObjetivos(): Promise<void> {
    this.cargandoObjetivos ??= (async () => {
      try {
        const ids = async (sql: string) =>
          new Set(
            (await this.db.query<Array<{ id: string }>>(sql)).map((f) =>
              String(f.id).toLowerCase(),
            ),
          );
        const [anuncio, iglesia, estudio] = await Promise.all([
          ids(`SELECT id::text AS id FROM announcements`),
          ids(`SELECT id::text AS id FROM churches WHERE "isActive" = true`),
          ids(
            `SELECT s.id::text AS id FROM church_studies s
               JOIN churches c ON c.id = s."churchId"
              WHERE c."isActive" = true`,
          ),
        ]);
        this.objetivos = { anuncio, iglesia, estudio };
      } catch (e) {
        this.logger.warn(`Lista de objetivos: ${String(e)}`);
        this.objetivos ??= {
          anuncio: new Set(),
          iglesia: new Set(),
          estudio: new Set(),
        };
      } finally {
        // También tras un fallo: así no se reintenta en cada envío.
        this.objetivosEn = Date.now();
        this.cargandoObjetivos = null;
      }
    })();
    return this.cargandoObjetivos;
  }

  /* ── Reporte para la cuenta principal ── */

  rango(desde?: string, hasta?: string) {
    const hoy = diaBogota();
    let fin = hasta && DIA.test(hasta) ? hasta : hoy;
    if (fin > hoy) fin = hoy;
    let inicio = desde && DIA.test(desde) ? desde : sumarDias(fin, -29);
    if (inicio > fin) inicio = fin;
    if (diasEntre(inicio, fin) >= MAX_DIAS)
      inicio = sumarDias(fin, -(MAX_DIAS - 1));
    const dias: string[] = [];
    for (let d = inicio; d <= fin; d = sumarDias(d, 1)) dias.push(d);
    return { inicio, fin, dias };
  }

  async reporte(desde?: string, hasta?: string) {
    const { inicio, fin, dias } = this.rango(desde, hasta);
    const [publico, panel, ubicaciones] = await Promise.all([
      this.publico(inicio, fin, dias),
      this.panel(inicio, fin, dias),
      this.ubicaciones(inicio, fin),
    ]);
    return { from: inicio, to: fin, publico, panel, ubicaciones };
  }

  /** Zonas desde donde visitan, de quienes aceptaron compartirla. */
  private async ubicaciones(inicio: string, fin: string) {
    const filas = await this.db.query<
      Array<{
        lat10: number;
        lon10: number;
        n: number;
        city: string | null;
        region: string | null;
        country: string | null;
        countryCode: string | null;
        resolvedAt: Date | null;
        ok: boolean;
      }>
    >(
      `SELECT d.lat10, d.lon10, SUM(d.count)::int AS n,
              p.city, p.region, p.country, p."countryCode", p."resolvedAt", COALESCE(p.ok, false) AS ok
         FROM analytics_places_daily d
         LEFT JOIN analytics_places p ON p.lat10 = d.lat10 AND p.lon10 = d.lon10
        WHERE d.day BETWEEN $1 AND $2
        GROUP BY d.lat10, d.lon10, p.city, p.region, p.country, p."countryCode", p."resolvedAt", p.ok
        ORDER BY n DESC
        LIMIT 500`,
      [inicio, fin],
    );
    // Las que aún no tienen nombre se piden ahora; saldrán en la próxima consulta.
    this.lugares.pendientes(filas);
    return {
      total: filas.reduce((t, f) => t + f.n, 0),
      lugares: filas.map((f) => ({
        lat: f.lat10 / 10,
        lon: f.lon10 / 10,
        ciudad: f.city,
        region: f.region,
        pais: f.country,
        codigoPais: f.countryCode,
        personas: f.n,
      })),
    };
  }

  private async publico(inicio: string, fin: string, dias: string[]) {
    const porDia = await this.db.query<
      Array<{ dia: string; kind: string; n: number }>
    >(
      `SELECT day::text AS dia, kind, SUM(count)::int AS n
         FROM analytics_daily
        WHERE day BETWEEN $1 AND $2
        GROUP BY day, kind`,
      [inicio, fin],
    );
    const visitantes = await this.db.query<Array<{ dia: string; n: number }>>(
      `SELECT day::text AS dia, COUNT(*)::int AS n
         FROM analytics_visitors
        WHERE day BETWEEN $1 AND $2
        GROUP BY day`,
      [inicio, fin],
    );
    const porObjetivo = await this.db.query<
      Array<{ kind: string; objetivo: string; n: number }>
    >(
      `SELECT kind, "targetId" AS objetivo, SUM(count)::int AS n
         FROM analytics_daily
        WHERE day BETWEEN $1 AND $2 AND "targetId" <> $3
        GROUP BY kind, "targetId"`,
      [inicio, fin, ZERO_UUID],
    );

    const vacio = () => ({
      visitas: 0,
      visitantes: 0,
      descargas: 0,
      reproducciones: 0,
    });
    const serie = new Map(dias.map((d) => [d, { dia: d, ...vacio() }]));
    const secciones = new Map<string, number>();
    const totales = { visitas: 0, descargas: 0, reproducciones: 0, apk: 0 };
    const campo: Record<
      GrupoConteo,
      "visitas" | "descargas" | "reproducciones"
    > = {
      visita: "visitas",
      descarga: "descargas",
      reproduccion: "reproducciones",
    };
    for (const f of porDia) {
      const def = TIPOS_CONTEO[f.kind];
      if (!def) continue;
      const fila = serie.get(f.dia);
      if (fila) fila[campo[def.grupo]] += f.n;
      totales[campo[def.grupo]] += f.n;
      if (f.kind === "apk") totales.apk += f.n;
      secciones.set(f.kind, (secciones.get(f.kind) ?? 0) + f.n);
    }
    let sumaVisitantes = 0;
    let maxVisitantes = 0;
    for (const v of visitantes) {
      const fila = serie.get(v.dia);
      if (fila) fila.visitantes = v.n;
      sumaVisitantes += v.n;
      maxVisitantes = Math.max(maxVisitantes, v.n);
    }

    // Nombres de lo contado: anuncios, iglesias y estudios.
    const ids = (k: string[]) => [
      ...new Set(
        porObjetivo.filter((p) => k.includes(p.kind)).map((p) => p.objetivo),
      ),
    ];
    const idsAnuncios = ids(["anuncio", "descarga_anuncio", "video_anuncio"]);
    const idsEstudios = ids(["estudio"]);
    const estudios = idsEstudios.length
      ? await this.db.query<
          Array<{
            id: string;
            titulo: string;
            iglesia: string;
            nombre: string | null;
          }>
        >(
          `SELECT s.id, s.topic AS titulo, s."churchId" AS iglesia, c.name AS nombre
             FROM church_studies s LEFT JOIN churches c ON c.id = s."churchId"
            WHERE s.id = ANY($1)`,
          [idsEstudios],
        )
      : [];
    const idsIglesias = [
      ...new Set([
        ...ids(["iglesia", "descarga_iglesia"]),
        ...estudios.map((e) => e.iglesia),
      ]),
    ];
    const anuncios = idsAnuncios.length
      ? await this.db.query<Array<{ id: string; title: string }>>(
          `SELECT id, title FROM announcements WHERE id = ANY($1)`,
          [idsAnuncios],
        )
      : [];
    const iglesias = idsIglesias.length
      ? await this.db.query<Array<{ id: string; name: string }>>(
          `SELECT id, name FROM churches WHERE id = ANY($1)`,
          [idsIglesias],
        )
      : [];

    // Búsqueda en un mapa: antes era `find` sobre la lista, tres veces por
    // objetivo, y con miles de objetivos falsos ver las estadísticas
    // congelaba la API entera durante segundos o minutos.
    const conteoPor = new Map(
      porObjetivo.map((p) => [`${p.kind}|${p.objetivo}`, p.n]),
    );
    const n = (k: string, id: string) => conteoPor.get(`${k}|${id}`) ?? 0;
    const tituloAnuncio = new Map(anuncios.map((a) => [a.id, a.title]));
    const nombreIglesia = new Map(iglesias.map((c) => [c.id, c.name]));

    const topAnuncios = idsAnuncios
      .map((id) => ({
        id,
        titulo: tituloAnuncio.get(id) ?? "Anuncio eliminado",
        vistas: n("anuncio", id),
        descargas: n("descarga_anuncio", id),
        reproducciones: n("video_anuncio", id),
      }))
      .sort((a, b) => b.vistas + b.descargas - (a.vistas + a.descargas))
      .slice(0, 10);

    const topEstudios = estudios
      .map((e) => ({
        id: e.id,
        titulo: e.titulo,
        iglesia: e.nombre ?? "",
        reproducciones: n("estudio", e.id),
      }))
      .sort((a, b) => b.reproducciones - a.reproducciones)
      .slice(0, 10);

    const playsPorIglesia = new Map<string, number>();
    for (const e of estudios) {
      playsPorIglesia.set(
        e.iglesia,
        (playsPorIglesia.get(e.iglesia) ?? 0) + n("estudio", e.id),
      );
    }
    const topIglesias = idsIglesias
      .map((id) => ({
        id,
        nombre: nombreIglesia.get(id) ?? "Iglesia eliminada",
        vistas: n("iglesia", id),
        descargas: n("descarga_iglesia", id),
        reproducciones: playsPorIglesia.get(id) ?? 0,
      }))
      .sort(
        (a, b) =>
          b.vistas +
          b.descargas +
          b.reproducciones -
          (a.vistas + a.descargas + a.reproducciones),
      )
      .slice(0, 10);

    // El promedio se toma desde el primer día con datos: si el conteo empezó
    // hace poco, los días anteriores (en cero) no deben bajarlo.
    const filasSerie = [...serie.values()];
    const primero = filasSerie.findIndex(
      (f) => f.visitas + f.visitantes + f.descargas + f.reproducciones > 0,
    );
    const diasConDatos = primero < 0 ? 0 : filasSerie.length - primero;
    return {
      totales: {
        ...totales,
        visitantesPromedio: diasConDatos
          ? Math.round(sumaVisitantes / diasConDatos)
          : 0,
        visitantesMax: maxVisitantes,
      },
      serie: filasSerie,
      secciones: Object.entries(TIPOS_CONTEO)
        .map(([clave, def]) => ({
          clave,
          etiqueta: def.etiqueta,
          grupo: def.grupo,
          total: secciones.get(clave) ?? 0,
        }))
        .sort((a, b) => b.total - a.total),
      anuncios: topAnuncios,
      iglesias: topIglesias,
      estudios: topEstudios,
    };
  }

  /** Actividad del panel, sacada de lo que ya se guarda. */
  private async panel(inicio: string, fin: string, dias: string[]) {
    const desde = `($1::date)::timestamp AT TIME ZONE 'America/Bogota'`;
    const hasta = `($2::date + 1)::timestamp AT TIME ZONE 'America/Bogota'`;
    const dia = `("createdAt" AT TIME ZONE 'America/Bogota')::date::text`;
    const consultas: Record<string, string> = {
      // Un ingreso es un inicio de sesión que quedó activo: directo, o
      // aprobado después (con el número en la app o por la principal).
      ingresos: `SELECT ${dia} AS dia, COUNT(*)::int AS n FROM admin_action_logs
                  WHERE "actionType" IN ('LOGIN_SUCCEEDED', 'LOGIN_SUCCEEDED_DEVICE_VERIFICATION_DISABLED',
                                         'ACCESS_REQUEST_APPROVED', 'ACCESS_REQUEST_APPROVED_BY_APP',
                                         'ROOT_BOOTSTRAPPED')
                    AND "createdAt" >= ${desde} AND "createdAt" < ${hasta} GROUP BY 1`,
      fallidos: `SELECT ${dia} AS dia, COUNT(*)::int AS n FROM admin_action_logs
                  WHERE "actionType" IN ('LOGIN_FAILED', 'LOGIN_BLOCKED_INACTIVE_ACCOUNT',
                                         'LOGIN_BLOCKED_DEVICE_CONFLICT', 'ACCESS_REQUEST_CODE_MISMATCH')
                    AND "createdAt" >= ${desde} AND "createdAt" < ${hasta} GROUP BY 1`,
      informes: `SELECT ${dia} AS dia, COUNT(*)::int AS n FROM reports
                  WHERE "createdAt" >= ${desde} AND "createdAt" < ${hasta} GROUP BY 1`,
      anuncios: `SELECT dia, SUM(n)::int AS n FROM (
                    SELECT ${dia} AS dia, COUNT(*) AS n FROM announcements
                     WHERE "createdAt" >= ${desde} AND "createdAt" < ${hasta} GROUP BY 1
                    UNION ALL
                    SELECT ${dia} AS dia, COUNT(*) AS n FROM church_announcements
                     WHERE "createdAt" >= ${desde} AND "createdAt" < ${hasta} GROUP BY 1
                  ) x GROUP BY dia`,
      eventos: `SELECT ${dia} AS dia, COUNT(DISTINCT COALESCE("seriesId", id))::int AS n FROM events
                  WHERE "createdAt" >= ${desde} AND "createdAt" < ${hasta} GROUP BY 1`,
      mensajes: `SELECT ${dia} AS dia, COUNT(*)::int AS n FROM support_messages
                  WHERE "senderKind" = 'AUTHOR'
                    AND "createdAt" >= ${desde} AND "createdAt" < ${hasta} GROUP BY 1`,
    };
    const claves = Object.keys(consultas) as Array<
      "ingresos" | "fallidos" | "informes" | "anuncios" | "eventos" | "mensajes"
    >;
    const resultados = await Promise.all(
      claves.map((k) =>
        this.db
          .query(consultas[k], [inicio, fin])
          .then((r: Array<{ dia: string; n: number }>) => r)
          .catch((e: unknown) => {
            this.logger.warn(`Actividad ${k}: ${String(e)}`);
            return [] as Array<{ dia: string; n: number }>;
          }),
      ),
    );
    const serie = new Map(
      dias.map((d) => [
        d,
        {
          dia: d,
          ingresos: 0,
          fallidos: 0,
          informes: 0,
          anuncios: 0,
          eventos: 0,
          mensajes: 0,
        },
      ]),
    );
    const totales = {
      ingresos: 0,
      fallidos: 0,
      informes: 0,
      anuncios: 0,
      eventos: 0,
      mensajes: 0,
    };
    claves.forEach((k, i) => {
      for (const f of resultados[i]) {
        const fila = serie.get(f.dia);
        if (fila) fila[k] += f.n;
        totales[k] += f.n;
      }
    });
    return { totales, serie: [...serie.values()] };
  }
}
