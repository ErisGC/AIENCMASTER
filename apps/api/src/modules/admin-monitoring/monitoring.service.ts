import { Injectable, Logger, NotFoundException } from "@nestjs/common";
import { InjectDataSource } from "@nestjs/typeorm";
import { DataSource } from "typeorm";

import { diaBogota } from "../analytics/analytics.kinds";
import {
  CATEGORIAS,
  type Categoria,
  categoriaDe,
  condicionCategoria,
  esBorrado,
  esCambio,
  esIngreso,
  etiquetaDe,
  navegadorDe,
} from "./monitoring.catalog";

/*
 * Monitoreo de administradores para la cuenta principal. Todo sale de lo que
 * ya se guarda (historial de acciones, cuentas, dispositivos e iglesias): no
 * hay tablas nuevas ni se registra nada aparte.
 */

/** Lo más largo que se puede consultar de una vez. */
const MAX_DIAS = 366;
/** Tope de renglones del historial que se leen para una vista general. */
const MAX_FILAS = 60_000;
const DIA = /^\d{4}-\d{2}-\d{2}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/** Un dispositivo visto en estos últimos minutos cuenta como en línea. */
const EN_LINEA_MS = 5 * 60_000;
const RECIENTE_MS = 7 * 86_400_000;
const SIN_ACTIVIDAD_MS = 30 * 86_400_000;
/** Desde cuántos intentos fallidos en un día se avisa. */
const FALLIDOS_ALERTA = 3;
/** Desde cuántos borrados en un día se avisa. */
const BORRADOS_ALERTA = 5;
/** Cambios hechos antes de esta hora cuentan como fuera de horario. */
const HORA_MADRUGADA = 5;

/** Expresión de Postgres: hora local de Colombia de la columna createdAt. */
const LOCAL = `(l."createdAt" AT TIME ZONE 'America/Bogota')`;
const DESDE = (n: number) => `($${n}::date)::timestamp AT TIME ZONE 'America/Bogota'`;
const HASTA = (n: number) => `($${n}::date + 1)::timestamp AT TIME ZONE 'America/Bogota'`;

type Fila = {
  id: string;
  actor: string | null;
  device: string | null;
  actionType: string;
  targetType: string;
  targetId: string | null;
  description: string;
  ip: string | null;
  userAgent: string | null;
  metadata: Record<string, unknown> | null;
  createdAt: Date;
  dia: string;
  /** 0 = lunes … 6 = domingo. */
  dow: number;
  hora: number;
  minuto: number;
};

type CuentaBD = {
  id: string;
  username: string;
  displayName: string;
  role: "ROOT" | "ADMIN";
  isActive: boolean;
  profilePhotoUrl: string | null;
  createdAt: Date;
  lastLoginAt: Date | null;
  globalPermissions: unknown;
};

type DispositivoBD = {
  id: string;
  adminAccountId: string | null;
  deviceName: string;
  customName: string | null;
  browser: string;
  userAgent: string;
  ipLastSeen: string | null;
  status: string;
  clientKind: "WEB" | "APP";
  lastSeenAt: Date | null;
  signedOutAt: Date | null;
  windowClosedAt: Date | null;
  pausedAt: Date | null;
  revokedAt: Date | null;
  createdAt: Date;
};

type AsignacionBD = {
  adminAccountId: string;
  churchId: string;
  name: string;
  permissions: unknown;
};

export type Nivel = "alta" | "media" | "baja";

export type Alerta = {
  id: string;
  nivel: Nivel;
  tipo: string;
  titulo: string;
  detalle: string;
  adminId: string | null;
  adminNombre: string | null;
  createdAt: string;
};

type Totales = { acciones: number; cambios: number; ingresos: number; fallidos: number };

const vacioTotales = (): Totales => ({ acciones: 0, cambios: 0, ingresos: 0, fallidos: 0 });

function sumarDias(dia: string, n: number): string {
  const [y, m, d] = dia.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d + n)).toISOString().slice(0, 10);
}

function diasEntre(desde: string, hasta: string): number {
  return Math.round((Date.parse(`${hasta}T00:00:00Z`) - Date.parse(`${desde}T00:00:00Z`)) / 86_400_000);
}

const lista = (valor: unknown): string[] =>
  Array.isArray(valor) ? valor.filter((v): v is string => typeof v === "string") : [];

const dosCifras = (n: number) => String(n).padStart(2, "0");

/** "7 de diciembre" a partir de "2026-12-07". */
function fechaLarga(dia: string) {
  const [y, m, d] = dia.split("-").map(Number);
  return new Intl.DateTimeFormat("es-CO", { day: "numeric", month: "long", timeZone: "UTC" }).format(
    new Date(Date.UTC(y, m - 1, d)),
  );
}

const NIVEL_ORDEN: Record<Nivel, number> = { alta: 0, media: 1, baja: 2 };

/** Un dispositivo aprobado que se vio hace poco y no cerró ni pausó su sesión. */
export function dispositivoEnLinea(d: DispositivoBD, ahora: number) {
  if (d.status !== "APPROVED" || !d.lastSeenAt || d.pausedAt) return false;
  const visto = d.lastSeenAt.getTime();
  if (ahora - visto > EN_LINEA_MS) return false;
  if (d.signedOutAt && d.signedOutAt.getTime() >= visto) return false;
  if (d.windowClosedAt && d.windowClosedAt.getTime() >= visto) return false;
  return true;
}

@Injectable()
export class MonitoringService {
  private readonly logger = new Logger(MonitoringService.name);

  constructor(@InjectDataSource() private readonly db: DataSource) {}

  /* ─────────── Rango ─────────── */

  rango(desde?: string, hasta?: string) {
    const hoy = diaBogota();
    let fin = hasta && DIA.test(hasta) ? hasta : hoy;
    if (fin > hoy) fin = hoy;
    let inicio = desde && DIA.test(desde) ? desde : sumarDias(fin, -29);
    if (inicio > fin) inicio = fin;
    if (diasEntre(inicio, fin) >= MAX_DIAS) inicio = sumarDias(fin, -(MAX_DIAS - 1));
    const dias: string[] = [];
    for (let d = inicio; d <= fin; d = sumarDias(d, 1)) dias.push(d);
    return { inicio, fin, dias };
  }

  /* ─────────── Lecturas ─────────── */

  private async filas(inicio: string, fin: string, actor?: string): Promise<Fila[]> {
    const params: unknown[] = [inicio, fin];
    let filtro = "";
    if (actor) {
      params.push(actor);
      filtro = ` AND l."actorAdminAccountId" = $3`;
    }
    const filas = (await this.db.query(
      `SELECT l.id, l."actorAdminAccountId" AS actor, l."actorDeviceId" AS device,
              l."actionType", l."targetType", l."targetId", l.description, l.ip,
              l."userAgent", l.metadata, l."createdAt",
              to_char(${LOCAL}, 'YYYY-MM-DD') AS dia,
              (EXTRACT(ISODOW FROM ${LOCAL})::int - 1) AS dow,
              EXTRACT(HOUR FROM ${LOCAL})::int AS hora,
              EXTRACT(MINUTE FROM ${LOCAL})::int AS minuto
         FROM admin_action_logs l
        WHERE l."createdAt" >= ${DESDE(1)} AND l."createdAt" < ${HASTA(2)}${filtro}
        ORDER BY l."createdAt" DESC
        LIMIT ${MAX_FILAS}`,
      params,
    )) as Fila[];
    if (filas.length === MAX_FILAS) {
      this.logger.warn(`Monitoreo: el rango ${inicio}..${fin} pasó de ${MAX_FILAS} renglones; se recortó.`);
    }
    return filas.map((f) => ({ ...f, createdAt: new Date(f.createdAt) }));
  }

  private async cuentas(id?: string): Promise<CuentaBD[]> {
    return (await this.db.query(
      `SELECT id, username, "displayName", role, "isActive", "profilePhotoUrl",
              "createdAt", "lastLoginAt", "globalPermissions"
         FROM admin_accounts ${id ? "WHERE id = $1" : ""}
        ORDER BY "createdAt" ASC`,
      id ? [id] : [],
    )) as CuentaBD[];
  }

  private async dispositivos(cuenta?: string): Promise<DispositivoBD[]> {
    const filas = (await this.db.query(
      `SELECT id, "adminAccountId", "deviceName", "customName", browser, "userAgent",
              "ipLastSeen", status, "clientKind", "lastSeenAt", "signedOutAt",
              "windowClosedAt", "pausedAt", "revokedAt", "createdAt"
         FROM admin_devices
        WHERE "adminAccountId" IS NOT NULL ${cuenta ? `AND "adminAccountId" = $1` : ""}`,
      cuenta ? [cuenta] : [],
    )) as DispositivoBD[];
    const fecha = (v: Date | string | null) => (v ? new Date(v) : null);
    return filas.map((d) => ({
      ...d,
      lastSeenAt: fecha(d.lastSeenAt),
      signedOutAt: fecha(d.signedOutAt),
      windowClosedAt: fecha(d.windowClosedAt),
      pausedAt: fecha(d.pausedAt),
      revokedAt: fecha(d.revokedAt),
      createdAt: new Date(d.createdAt),
    }));
  }

  private async asignaciones(cuenta?: string): Promise<AsignacionBD[]> {
    return (await this.db.query(
      `SELECT a."adminAccountId", a."churchId", c.name, a.permissions
         FROM admin_church_assignments a
         JOIN churches c ON c.id = a."churchId"
        ${cuenta ? `WHERE a."adminAccountId" = $1` : ""}
        ORDER BY c.name ASC`,
      cuenta ? [cuenta] : [],
    )) as AsignacionBD[];
  }

  /**
   * Iglesia de cada renglón: la que trae en metadata, la ficha misma, o la de
   * lo que tocó (informe, directivo, evento...). Para lo ya borrado se busca
   * en otros renglones del mismo objetivo que sí la anotaron.
   */
  private async iglesiasDe(filas: Fila[]) {
    const porObjetivo = new Map<string, string>();
    const resultado = new Map<string, string>();
    for (const f of filas) {
      const meta = f.metadata?.churchId;
      if (typeof meta === "string" && UUID.test(meta) && f.targetId) porObjetivo.set(f.targetId, meta);
    }
    const faltan = new Set<string>();
    for (const f of filas) {
      const meta = f.metadata?.churchId;
      if (typeof meta === "string" && UUID.test(meta)) resultado.set(f.id, meta);
      else if (f.targetType === "CHURCH" && f.targetId && UUID.test(f.targetId)) resultado.set(f.id, f.targetId);
      else if (f.targetId && porObjetivo.has(f.targetId)) resultado.set(f.id, porObjetivo.get(f.targetId)!);
      else if (f.targetId && UUID.test(f.targetId)) faltan.add(f.targetId);
    }
    if (faltan.size) {
      try {
        const ids = [...faltan];
        const encontrados = (await this.db.query(
          `SELECT id::text AS id, "churchId"::text AS iglesia FROM reports WHERE id = ANY($1::uuid[])
           UNION ALL SELECT id::text, "churchId"::text FROM church_directors WHERE id = ANY($1::uuid[])
           UNION ALL SELECT id::text, "churchId"::text FROM church_announcements WHERE id = ANY($1::uuid[])
           UNION ALL SELECT id::text, "churchId"::text FROM church_studies WHERE id = ANY($1::uuid[])
           UNION ALL SELECT id::text, "churchId"::text FROM events WHERE id = ANY($1::uuid[]) AND "churchId" IS NOT NULL`,
          [ids],
        )) as Array<{ id: string; iglesia: string }>;
        for (const e of encontrados) porObjetivo.set(e.id, e.iglesia);
        for (const f of filas) {
          if (!resultado.has(f.id) && f.targetId && porObjetivo.has(f.targetId)) {
            resultado.set(f.id, porObjetivo.get(f.targetId)!);
          }
        }
      } catch (e) {
        this.logger.warn(`Monitoreo: no se pudo ubicar la iglesia de algunos renglones: ${String(e)}`);
      }
    }
    const nombres = new Map<string, string>();
    const usadas = [...new Set(resultado.values())];
    if (usadas.length) {
      const filasNombre = (await this.db.query(
        `SELECT id::text AS id, name FROM churches WHERE id = ANY($1::uuid[])`,
        [usadas],
      )) as Array<{ id: string; name: string }>;
      for (const n of filasNombre) nombres.set(n.id, n.name);
    }
    return { porFila: resultado, nombres };
  }

  /* ─────────── Piezas comunes ─────────── */

  private mapaCalor(filas: Fila[]) {
    const mapa = Array.from({ length: 7 }, () => new Array<number>(24).fill(0));
    for (const f of filas) {
      if (f.dow >= 0 && f.dow < 7 && f.hora >= 0 && f.hora < 24) mapa[f.dow][f.hora] += 1;
    }
    return mapa;
  }

  private serie(filas: Fila[], dias: string[]) {
    const porDia = new Map(dias.map((d) => [d, { dia: d, total: 0, cambios: 0, ingresos: 0, fallidos: 0 }]));
    for (const f of filas) {
      const fila = porDia.get(f.dia);
      if (!fila) continue;
      fila.total += 1;
      if (esCambio(f.actionType)) fila.cambios += 1;
      if (esIngreso(f.actionType)) fila.ingresos += 1;
      if (categoriaDe(f.actionType) === "fallido") fila.fallidos += 1;
    }
    return [...porDia.values()];
  }

  private porCategoria(filas: Fila[]) {
    const cuenta = new Map<Categoria, number>();
    for (const f of filas) {
      const c = categoriaDe(f.actionType);
      cuenta.set(c, (cuenta.get(c) ?? 0) + 1);
    }
    return CATEGORIAS.map((c) => ({ clave: c.clave, etiqueta: c.etiqueta, total: cuenta.get(c.clave) ?? 0 }));
  }

  private resumenCuenta(
    cuenta: CuentaBD,
    filas: Fila[],
    dispositivos: DispositivoBD[],
    asignaciones: AsignacionBD[],
    dias: string[],
    ahora: number,
  ) {
    const totales = vacioTotales();
    const porCategoria: Partial<Record<Categoria, number>> = {};
    const porDia = new Map(dias.map((d, i) => [d, i]));
    const serie = new Array<number>(dias.length).fill(0);
    const ips = new Set<string>();
    for (const f of filas) {
      totales.acciones += 1;
      const c = categoriaDe(f.actionType);
      porCategoria[c] = (porCategoria[c] ?? 0) + 1;
      if (esCambio(f.actionType)) totales.cambios += 1;
      if (esIngreso(f.actionType)) totales.ingresos += 1;
      if (c === "fallido") totales.fallidos += 1;
      const i = porDia.get(f.dia);
      if (i !== undefined) serie[i] += 1;
      if (f.ip) ips.add(f.ip);
    }
    // Las filas llegan de la más nueva a la más vieja.
    const ultima = filas.find((f) => categoriaDe(f.actionType) !== "fallido") ?? filas[0] ?? null;
    const vistos = dispositivos
      .map((d) => d.lastSeenAt?.getTime() ?? 0)
      .concat(filas.length ? [filas[0].createdAt.getTime()] : []);
    const ultimaActividad = Math.max(0, ...vistos);
    const enLinea = cuenta.isActive && dispositivos.some((d) => dispositivoEnLinea(d, ahora));
    const estado = !cuenta.isActive
      ? "desactivado"
      : enLinea
        ? "en_linea"
        : ultimaActividad && ahora - ultimaActividad <= RECIENTE_MS
          ? "reciente"
          : "inactivo";
    const activos = dispositivos.filter((d) => d.status === "APPROVED");
    return {
      id: cuenta.id,
      username: cuenta.username,
      displayName: cuenta.displayName,
      role: cuenta.role,
      isActive: cuenta.isActive,
      profilePhotoUrl: cuenta.profilePhotoUrl,
      creado: new Date(cuenta.createdAt).toISOString(),
      ultimoIngreso: cuenta.lastLoginAt ? new Date(cuenta.lastLoginAt).toISOString() : null,
      ultimaActividad: ultimaActividad ? new Date(ultimaActividad).toISOString() : null,
      estado,
      iglesias: asignaciones.map((a) => ({ id: a.churchId, name: a.name })),
      permisos: {
        globales: cuenta.role === "ROOT" ? ["TODOS"] : lista(cuenta.globalPermissions),
        porIglesia: asignaciones.reduce((t, a) => t + lista(a.permissions).length, 0),
      },
      dispositivos: {
        total: dispositivos.length,
        activos: activos.length,
        web: activos.filter((d) => d.clientKind === "WEB").length,
        app: activos.filter((d) => d.clientKind === "APP").length,
      },
      totales,
      porCategoria,
      serie,
      ultimaAccion: ultima
        ? {
            actionType: ultima.actionType,
            etiqueta: etiquetaDe(ultima.actionType),
            descripcion: ultima.description,
            categoria: categoriaDe(ultima.actionType),
            createdAt: ultima.createdAt.toISOString(),
          }
        : null,
      ips: ips.size,
      _enLinea: enLinea,
      _ultima: ultimaActividad,
    };
  }

  /**
   * Alertas del rango. `previas` son las direcciones con las que cada cuenta
   * ya había entrado antes del rango (para avisar de una nueva).
   */
  private alertas(
    filas: Fila[],
    cuentas: CuentaBD[],
    dispositivos: DispositivoBD[],
    previas: Map<string, Set<string>>,
    inicio: string,
    ahora: number,
  ): Alerta[] {
    const nombre = new Map(cuentas.map((c) => [c.id, c.displayName || c.username]));
    const usuario = new Map(cuentas.map((c) => [c.id, c.username]));
    const alertas: Alerta[] = [];
    type Grupo = { filas: Fila[]; actor: string | null; quien: string; dia: string };
    const agrupar = (seleccion: Fila[], clave: (f: Fila) => string | null) => {
      const grupos = new Map<string, Grupo>();
      for (const f of seleccion) {
        const quien = clave(f);
        if (!quien) continue;
        const k = `${quien}|${f.dia}`;
        let g = grupos.get(k);
        if (!g) {
          g = { filas: [], actor: f.actor, quien, dia: f.dia };
          grupos.set(k, g);
        }
        g.filas.push(f);
      }
      return [...grupos.values()];
    };
    const deQuien = (g: Grupo) => {
      if (g.actor && nombre.has(g.actor)) return nombre.get(g.actor)!;
      return g.quien.startsWith("@") ? g.quien : `@${g.quien}`;
    };
    const horas = (g: Grupo) => {
      const ordenadas = [...g.filas].sort((a, b) => a.createdAt.getTime() - b.createdAt.getTime());
      const h = (f: Fila) => `${dosCifras(f.hora)}:${dosCifras(f.minuto)}`;
      const a = h(ordenadas[0]);
      const b = h(ordenadas[ordenadas.length - 1]);
      return a === b ? `a las ${a}` : `entre las ${a} y las ${b}`;
    };
    const direcciones = (g: Grupo) => {
      const ips = [...new Set(g.filas.map((f) => f.ip).filter((x): x is string => !!x))];
      if (!ips.length) return "";
      return ips.length === 1 ? ` Desde ${ips[0]}.` : ` Desde ${ips.length} direcciones distintas.`;
    };
    const crear = (g: Grupo, tipo: string, nivel: Nivel, titulo: string, detalle: string) => {
      const ultima = g.filas.reduce((m, f) => (f.createdAt > m ? f.createdAt : m), g.filas[0].createdAt);
      alertas.push({
        id: `${tipo}:${g.quien}:${g.dia}`,
        nivel,
        tipo,
        titulo,
        detalle,
        adminId: g.actor && nombre.has(g.actor) ? g.actor : null,
        adminNombre: g.actor ? (nombre.get(g.actor) ?? null) : null,
        createdAt: ultima.toISOString(),
      });
    };
    const porActorOUsuario = (f: Fila) => {
      if (f.actor) return f.actor;
      const u = f.metadata?.username;
      return typeof u === "string" && u ? `@${u}` : f.ip ? `ip ${f.ip}` : null;
    };

    // Intentos fallidos repetidos.
    for (const g of agrupar(filas.filter((f) => f.actionType === "LOGIN_FAILED"), porActorOUsuario)) {
      if (g.filas.length < FALLIDOS_ALERTA) continue;
      crear(
        g,
        "fallidos_repetidos",
        "alta",
        `${g.filas.length} intentos fallidos de ${deQuien(g)}`,
        `El ${fechaLarga(g.dia)}, ${horas(g)}.${direcciones(g)}`,
      );
    }

    const simples: Array<{ tipo: string; nivel: Nivel; prueba: (t: string) => boolean; titulo: (q: string, n: number) => string }> = [
      {
        tipo: "acceso_denegado",
        nivel: "media",
        prueba: (t) => /^ROOT_ACCESS_DENIED_|^ADMIN_ORIGIN_REJECTED$/.test(t),
        titulo: (q, n) => `${q} intentó entrar a secciones de la principal${n > 1 ? ` (${n} veces)` : ""}`,
      },
      {
        tipo: "numero_equivocado",
        nivel: "media",
        prueba: (t) => t === "ACCESS_REQUEST_CODE_MISMATCH",
        titulo: (q, n) => `${q} eligió el número equivocado al aprobar un ingreso${n > 1 ? ` (${n} veces)` : ""}`,
      },
      {
        tipo: "cuenta_desactivada",
        nivel: "media",
        prueba: (t) => t === "LOGIN_BLOCKED_INACTIVE_ACCOUNT",
        titulo: (q, n) => `${q} intentó entrar con la cuenta desactivada${n > 1 ? ` (${n} veces)` : ""}`,
      },
      {
        tipo: "demasiados_intentos",
        nivel: "media",
        prueba: (t) => /_RATE_LIMITED$/.test(t),
        titulo: (q, n) => `Freno por demasiados intentos: ${q}${n > 1 ? ` (${n} veces)` : ""}`,
      },
    ];
    for (const s of simples) {
      for (const g of agrupar(filas.filter((f) => s.prueba(f.actionType)), porActorOUsuario)) {
        crear(g, s.tipo, s.nivel, s.titulo(deQuien(g), g.filas.length), `El ${fechaLarga(g.dia)}, ${horas(g)}.${direcciones(g)}`);
      }
    }

    // Borrados en lote.
    for (const g of agrupar(filas.filter((f) => f.actor && esBorrado(f.actionType)), (f) => f.actor)) {
      if (g.filas.length < BORRADOS_ALERTA) continue;
      const tipos = [...new Set(g.filas.map((f) => etiquetaDe(f.actionType).toLowerCase()))].slice(0, 3);
      crear(
        g,
        "borrados_en_lote",
        "media",
        `${deQuien(g)} hizo ${g.filas.length} borrados en un día`,
        `El ${fechaLarga(g.dia)}, ${horas(g)}: ${tipos.join(", ")}.`,
      );
    }

    // Cambios de madrugada.
    for (const g of agrupar(
      filas.filter((f) => f.actor && f.hora < HORA_MADRUGADA && esCambio(f.actionType)),
      (f) => f.actor,
    )) {
      crear(
        g,
        "fuera_de_horario",
        "baja",
        `${deQuien(g)} hizo cambios de madrugada`,
        `${g.filas.length} ${g.filas.length === 1 ? "cambio" : "cambios"} el ${fechaLarga(g.dia)}, ${horas(g)}.`,
      );
    }

    // Dispositivos vinculados dentro del rango.
    const inicioMs = Date.parse(`${inicio}T05:00:00Z`); // medianoche en Colombia
    for (const d of dispositivos) {
      if (!d.adminAccountId || d.createdAt.getTime() < inicioMs) continue;
      if (d.status === "PENDING" || d.status === "REJECTED") continue;
      const quien = nombre.get(d.adminAccountId) ?? "Una cuenta";
      const dia = diaBogota(d.createdAt);
      alertas.push({
        id: `dispositivo_nuevo:${d.id}`,
        nivel: "baja",
        tipo: "dispositivo_nuevo",
        titulo: `${quien} vinculó un dispositivo nuevo`,
        detalle: `${d.customName ?? d.deviceName}${navegadorDe(d.userAgent) ? ` (${navegadorDe(d.userAgent)})` : ""}, el ${fechaLarga(dia)}.`,
        adminId: d.adminAccountId,
        adminNombre: nombre.get(d.adminAccountId) ?? null,
        createdAt: d.createdAt.toISOString(),
      });
    }

    // Direcciones nuevas al entrar (solo si la cuenta ya tenía historial).
    const vistas = new Map<string, Set<string>>();
    for (const [k, v] of previas) vistas.set(k, new Set(v));
    const ingresos = filas
      .filter((f) => f.actor && f.ip && esIngreso(f.actionType))
      .sort((a, b) => a.createdAt.getTime() - b.createdAt.getTime());
    for (const f of ingresos) {
      const conocidas = vistas.get(f.actor!);
      if (!conocidas || conocidas.size === 0) {
        vistas.set(f.actor!, new Set([f.ip!]));
        continue;
      }
      if (conocidas.has(f.ip!)) continue;
      conocidas.add(f.ip!);
      alertas.push({
        id: `ip_nueva:${f.actor}:${f.ip}`,
        nivel: "baja",
        tipo: "ip_nueva",
        titulo: `${nombre.get(f.actor!) ?? "Una cuenta"} entró desde una dirección nueva`,
        detalle: `${f.ip}${navegadorDe(f.userAgent) ? `, ${navegadorDe(f.userAgent)}` : ""}, el ${fechaLarga(f.dia)} a las ${dosCifras(f.hora)}:${dosCifras(f.minuto)}.`,
        adminId: f.actor,
        adminNombre: nombre.get(f.actor!) ?? null,
        createdAt: f.createdAt.toISOString(),
      });
    }

    // Cuentas activas que no se han movido en un mes.
    const ultimoPorCuenta = new Map<string, number>();
    for (const d of dispositivos) {
      if (!d.adminAccountId || !d.lastSeenAt) continue;
      ultimoPorCuenta.set(d.adminAccountId, Math.max(ultimoPorCuenta.get(d.adminAccountId) ?? 0, d.lastSeenAt.getTime()));
    }
    for (const f of filas) {
      if (f.actor) ultimoPorCuenta.set(f.actor, Math.max(ultimoPorCuenta.get(f.actor) ?? 0, f.createdAt.getTime()));
    }
    for (const c of cuentas) {
      if (!c.isActive || c.role === "ROOT") continue;
      const ultimo = ultimoPorCuenta.get(c.id) ?? 0;
      if (ultimo && ahora - ultimo < SIN_ACTIVIDAD_MS) continue;
      const desde = ultimo || new Date(c.createdAt).getTime();
      if (ahora - desde < SIN_ACTIVIDAD_MS) continue;
      const dias = Math.floor((ahora - desde) / 86_400_000);
      alertas.push({
        id: `sin_actividad:${c.id}`,
        nivel: "baja",
        tipo: "sin_actividad",
        titulo: `${c.displayName || c.username} no ha usado el panel en ${dias} días`,
        detalle: ultimo
          ? `Su última actividad fue el ${fechaLarga(diaBogota(new Date(ultimo)))}. La cuenta sigue activa (@${usuario.get(c.id)}).`
          : `Nunca ha entrado desde que se creó la cuenta (@${usuario.get(c.id)}).`,
        adminId: c.id,
        adminNombre: c.displayName || c.username,
        createdAt: new Date(desde).toISOString(),
      });
    }

    return alertas
      .sort((a, b) => NIVEL_ORDEN[a.nivel] - NIVEL_ORDEN[b.nivel] || b.createdAt.localeCompare(a.createdAt))
      .slice(0, 120);
  }

  /** Direcciones con las que cada cuenta entró antes del rango. */
  private async direccionesPrevias(inicio: string, cuenta?: string) {
    const params: unknown[] = [inicio];
    if (cuenta) params.push(cuenta);
    const filas = (await this.db.query(
      `SELECT DISTINCT l."actorAdminAccountId" AS actor, l.ip
         FROM admin_action_logs l
        WHERE l."createdAt" < ${DESDE(1)}
          AND l.ip IS NOT NULL AND l."actorAdminAccountId" IS NOT NULL
          AND l."actionType" IN ('LOGIN_SUCCEEDED', 'LOGIN_SUCCEEDED_DEVICE_VERIFICATION_DISABLED',
                                 'ACCESS_REQUEST_APPROVED_BY_APP', 'ROOT_BOOTSTRAPPED')
          ${cuenta ? `AND l."actorAdminAccountId" = $2` : ""}`,
      params,
    )) as Array<{ actor: string; ip: string }>;
    const mapa = new Map<string, Set<string>>();
    for (const f of filas) {
      let s = mapa.get(f.actor);
      if (!s) mapa.set(f.actor, (s = new Set()));
      s.add(f.ip);
    }
    return mapa;
  }

  /* ─────────── Vista general ─────────── */

  async vistaGeneral(desde?: string, hasta?: string) {
    const { inicio, fin, dias } = this.rango(desde, hasta);
    const ahora = Date.now();
    const [filas, cuentas, dispositivos, asignaciones, previas] = await Promise.all([
      this.filas(inicio, fin),
      this.cuentas(),
      this.dispositivos(),
      this.asignaciones(),
      this.direccionesPrevias(inicio),
    ]);

    const filasDe = new Map<string, Fila[]>();
    for (const f of filas) {
      if (!f.actor) continue;
      let l = filasDe.get(f.actor);
      if (!l) filasDe.set(f.actor, (l = []));
      l.push(f);
    }
    const agrupar = <T extends { adminAccountId: string | null }>(xs: T[]) => {
      const m = new Map<string, T[]>();
      for (const x of xs) {
        if (!x.adminAccountId) continue;
        let l = m.get(x.adminAccountId);
        if (!l) m.set(x.adminAccountId, (l = []));
        l.push(x);
      }
      return m;
    };
    const dispositivosDe = agrupar(dispositivos);
    const asignacionesDe = agrupar(asignaciones);

    const admins = cuentas
      .map((c) =>
        this.resumenCuenta(c, filasDe.get(c.id) ?? [], dispositivosDe.get(c.id) ?? [], asignacionesDe.get(c.id) ?? [], dias, ahora),
      )
      .sort((a, b) => Number(b._enLinea) - Number(a._enLinea) || b._ultima - a._ultima)
      .map(({ _enLinea, _ultima, ...resto }) => resto);

    const alertas = this.alertas(filas, cuentas, dispositivos, previas, inicio, ahora);
    const serie = this.serie(filas, dias);
    const totales = serie.reduce(
      (t, d) => ({
        acciones: t.acciones + d.total,
        cambios: t.cambios + d.cambios,
        ingresos: t.ingresos + d.ingresos,
        fallidos: t.fallidos + d.fallidos,
      }),
      vacioTotales(),
    );

    return {
      desde: inicio,
      hasta: fin,
      generado: new Date(ahora).toISOString(),
      dias,
      categorias: this.porCategoria(filas),
      totales: {
        ...totales,
        adminsConActividad: admins.filter((a) => a.totales.acciones > 0).length,
        enLinea: admins.filter((a) => a.estado === "en_linea").length,
        alertas: alertas.length,
      },
      serie,
      mapaCalor: this.mapaCalor(filas),
      admins,
      alertas,
    };
  }

  /* ─────────── Una cuenta ─────────── */

  async detalleCuenta(id: string, desde?: string, hasta?: string) {
    if (!UUID.test(id)) throw new NotFoundException("Cuenta no encontrada");
    const [cuenta] = await this.cuentas(id);
    if (!cuenta) throw new NotFoundException("Cuenta no encontrada");
    const { inicio, fin, dias } = this.rango(desde, hasta);
    const ahora = Date.now();
    const [filas, dispositivos, asignaciones, previas] = await Promise.all([
      this.filas(inicio, fin, id),
      this.dispositivos(id),
      this.asignaciones(id),
      this.direccionesPrevias(inicio, id),
    ]);
    const { _enLinea, _ultima, ...admin } = this.resumenCuenta(cuenta, filas, dispositivos, asignaciones, dias, ahora);

    const acciones = new Map<string, number>();
    for (const f of filas) acciones.set(f.actionType, (acciones.get(f.actionType) ?? 0) + 1);

    const { porFila, nombres } = await this.iglesiasDe(filas);
    const porIglesia = new Map<string, number>();
    for (const igl of porFila.values()) porIglesia.set(igl, (porIglesia.get(igl) ?? 0) + 1);

    const ips = new Map<string, { veces: number; ultima: number }>();
    for (const f of filas) {
      if (!f.ip) continue;
      const v = ips.get(f.ip) ?? { veces: 0, ultima: 0 };
      v.veces += 1;
      v.ultima = Math.max(v.ultima, f.createdAt.getTime());
      ips.set(f.ip, v);
    }

    // Horario: lo más temprano y lo más tarde que trabajó (sin contar intentos fallidos).
    const propias = filas.filter((f) => categoriaDe(f.actionType) !== "fallido");
    const minutos = propias.map((f) => f.hora * 60 + f.minuto);
    const porHora = new Array<number>(24).fill(0);
    for (const f of propias) porHora[f.hora] += 1;
    const pico = porHora.some((n) => n > 0) ? porHora.indexOf(Math.max(...porHora)) : null;
    const hm = (m: number) => `${dosCifras(Math.floor(m / 60))}:${dosCifras(m % 60)}`;

    return {
      admin,
      dias,
      desde: inicio,
      hasta: fin,
      serie: this.serie(filas, dias),
      mapaCalor: this.mapaCalor(filas),
      porCategoria: this.porCategoria(filas).filter((c) => c.total > 0),
      acciones: [...acciones.entries()]
        .map(([actionType, total]) => ({ actionType, etiqueta: etiquetaDe(actionType), total }))
        .sort((a, b) => b.total - a.total)
        .slice(0, 12),
      iglesias: [...porIglesia.entries()]
        .map(([iglesia, total]) => ({ id: iglesia, name: nombres.get(iglesia) ?? "Iglesia borrada", total }))
        .sort((a, b) => b.total - a.total),
      dispositivos: dispositivos
        .sort((a, b) => (b.lastSeenAt?.getTime() ?? 0) - (a.lastSeenAt?.getTime() ?? 0))
        .map((d) => ({
          id: d.id,
          nombre: d.customName ?? d.deviceName,
          tipo: d.clientKind,
          estado: d.status,
          navegador: navegadorDe(d.userAgent) ?? (d.browser || null),
          ip: d.ipLastSeen,
          ultimaVez: d.lastSeenAt?.toISOString() ?? null,
          creado: d.createdAt.toISOString(),
          enLinea: dispositivoEnLinea(d, ahora),
        })),
      ips: [...ips.entries()]
        .map(([ip, v]) => ({ ip, veces: v.veces, ultimaVez: new Date(v.ultima).toISOString() }))
        .sort((a, b) => b.ultimaVez.localeCompare(a.ultimaVez)),
      horario: {
        primeraHora: minutos.length ? hm(Math.min(...minutos)) : null,
        ultimaHora: minutos.length ? hm(Math.max(...minutos)) : null,
        horaPico: pico,
        diasActivos: new Set(propias.map((f) => f.dia)).size,
      },
      alertas: this.alertas(filas, [cuenta], dispositivos, previas, inicio, ahora),
    };
  }

  /* ─────────── Línea de tiempo ─────────── */

  async lineaDeTiempo(q: {
    from?: string;
    to?: string;
    actor?: string;
    categoria?: string;
    q?: string;
    soloAlertas?: string;
    antes?: string;
    limite?: string;
  }) {
    const { inicio, fin } = this.rango(q.from, q.to);
    const limite = Math.min(200, Math.max(1, Number.parseInt(q.limite ?? "", 10) || 50));
    const params: unknown[] = [inicio, fin];
    const condiciones = [`l."createdAt" >= ${DESDE(1)}`, `l."createdAt" < ${HASTA(2)}`];
    if (q.actor && UUID.test(q.actor)) {
      params.push(q.actor);
      condiciones.push(`l."actorAdminAccountId" = $${params.length}`);
    }
    const categoria = CATEGORIAS.find((c) => c.clave === q.categoria)?.clave;
    if (categoria) {
      const c = condicionCategoria(categoria, `l."actionType"`, params.length + 1);
      params.push(...c.params);
      condiciones.push(c.sql);
    }
    const texto = (q.q ?? "").trim().slice(0, 80);
    if (texto) {
      params.push(`%${texto.replace(/[\\%_]/g, (m) => `\\${m}`)}%`);
      const n = params.length;
      condiciones.push(
        `(l.description ILIKE $${n} OR l.ip ILIKE $${n} OR a."displayName" ILIKE $${n} OR a.username ILIKE $${n})`,
      );
    }
    const soloAlertas = q.soloAlertas === "1" || q.soloAlertas === "true";
    if (soloAlertas) {
      const c = condicionCategoria("fallido", `l."actionType"`, params.length + 1);
      params.push(...c.params);
      condiciones.push(`(${c.sql} OR EXTRACT(HOUR FROM ${LOCAL}) < ${HORA_MADRUGADA})`);
    }
    // El cursor lleva microsegundos, como la base: con milisegundos se
    // saltaría lo registrado en el mismo milisegundo que el último renglón.
    if (q.antes && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?Z$/.test(q.antes)) {
      params.push(q.antes);
      condiciones.push(`l."createdAt" < $${params.length}::timestamptz`);
    }
    const filas = (await this.db.query(
      `SELECT l.id, l."actorAdminAccountId" AS actor, l."actorDeviceId" AS device,
              l."actionType", l."targetType", l."targetId", l.description, l.ip,
              l."userAgent", l.metadata, l."createdAt",
              to_char(${LOCAL}, 'YYYY-MM-DD') AS dia,
              (EXTRACT(ISODOW FROM ${LOCAL})::int - 1) AS dow,
              EXTRACT(HOUR FROM ${LOCAL})::int AS hora,
              EXTRACT(MINUTE FROM ${LOCAL})::int AS minuto,
              to_char(l."createdAt" AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') AS cursor,
              a.id AS "aId", a."displayName" AS "aNombre", a.username AS "aUsuario", a.role AS "aRol",
              d.id AS "dId", d."deviceName" AS "dNombre", d."customName" AS "dPropio", d."clientKind" AS "dTipo"
         FROM admin_action_logs l
         LEFT JOIN admin_accounts a ON a.id = l."actorAdminAccountId"
         LEFT JOIN admin_devices d ON d.id = l."actorDeviceId"
        WHERE ${condiciones.join(" AND ")}
        ORDER BY l."createdAt" DESC
        LIMIT ${limite + 1}`,
      params,
    )) as Array<
      Fila & {
        cursor: string;
        aId: string | null;
        aNombre: string | null;
        aUsuario: string | null;
        aRol: string | null;
        dId: string | null;
        dNombre: string | null;
        dPropio: string | null;
        dTipo: "WEB" | "APP" | null;
      }
    >;
    const hayMas = filas.length > limite;
    const pagina = filas.slice(0, limite).map((f) => ({ ...f, createdAt: new Date(f.createdAt) }));
    const { porFila, nombres } = await this.iglesiasDe(pagina);
    return {
      items: pagina.map((f) => {
        const categoria = categoriaDe(f.actionType);
        const iglesia = porFila.get(f.id);
        return {
          id: f.id,
          createdAt: f.createdAt.toISOString(),
          actionType: f.actionType,
          etiqueta: etiquetaDe(f.actionType),
          categoria,
          descripcion: f.description,
          targetType: f.targetType,
          targetId: f.targetId,
          iglesia: iglesia ? { id: iglesia, name: nombres.get(iglesia) ?? "Iglesia borrada" } : null,
          actor: f.aId
            ? { id: f.aId, displayName: f.aNombre ?? "", username: f.aUsuario ?? "", role: f.aRol ?? "ADMIN" }
            : null,
          dispositivo: f.dId ? { id: f.dId, nombre: f.dPropio ?? f.dNombre ?? "", tipo: f.dTipo ?? "WEB" } : null,
          ip: f.ip,
          navegador: navegadorDe(f.userAgent),
          // Igual que el filtro "solo alertas": intentos fallidos y cualquier
          // cosa hecha de madrugada.
          alerta: categoria === "fallido" || f.hora < HORA_MADRUGADA,
        };
      }),
      siguiente: hayMas && pagina.length ? pagina[pagina.length - 1].cursor : null,
    };
  }
}
