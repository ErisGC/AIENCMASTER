'use client';

import Link from 'next/link';
import { useState } from 'react';

import {
  CATEGORIAS_MONITOREO,
  colorCategoria,
  type AdminMonitoreado,
  type AlertaMonitoreo,
  type CategoriaMonitoreo,
  type EstadoAdmin,
  type NivelAlerta,
} from '@/app/lib/admin-monitoring';
import { roleShortLabel } from '@/app/lib/i18n';

import styles from './monitoreo.module.css';

/* ─────────── Formatos ─────────── */

export const num = (n: number) => n.toLocaleString('es-CO');

const ZONA = 'America/Bogota';
const fmtHora = new Intl.DateTimeFormat('es-CO', { hour: 'numeric', minute: '2-digit', timeZone: ZONA });
const fmtFecha = new Intl.DateTimeFormat('es-CO', { day: 'numeric', month: 'short', timeZone: ZONA });
const fmtFechaAnio = new Intl.DateTimeFormat('es-CO', {
  day: 'numeric',
  month: 'short',
  year: 'numeric',
  timeZone: ZONA,
});
const fmtDiaLargo = new Intl.DateTimeFormat('es-CO', {
  weekday: 'long',
  day: 'numeric',
  month: 'long',
  timeZone: ZONA,
});
const fmtDiaClave = new Intl.DateTimeFormat('en-CA', {
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
  timeZone: ZONA,
});

/** Hoy en Colombia (AAAA-MM-DD). */
export function hoyColombia() {
  return fmtDiaClave.format(new Date());
}

export function restarDias(dia: string, n: number) {
  const [y, m, d] = dia.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d - n)).toISOString().slice(0, 10);
}

/** El día (AAAA-MM-DD, hora de Colombia) de una fecha ISO. */
export function diaDe(iso: string) {
  return fmtDiaClave.format(new Date(iso));
}

export function hora(iso: string) {
  // Intl separa con espacios finos que no todas las fuentes pintan igual.
  return fmtHora.format(new Date(iso)).replace(/[  ]/g, ' ');
}

/** "martes, 7 de diciembre" con la primera letra en mayúscula. */
export function diaLargo(dia: string) {
  const t = fmtDiaLargo.format(new Date(`${dia}T17:00:00Z`));
  return t.charAt(0).toUpperCase() + t.slice(1);
}

/** "hace 5 min", "hace 3 h", "ayer, 4:10 p. m.", "2 dic". */
export function haceCuanto(iso: string | null, ahora = Date.now()) {
  if (!iso) return 'Nunca';
  const t = new Date(iso).getTime();
  const seg = Math.max(0, Math.round((ahora - t) / 1000));
  if (seg < 60) return 'Hace un momento';
  const min = Math.round(seg / 60);
  if (min < 60) return `Hace ${min} min`;
  const h = Math.round(min / 60);
  const hoy = hoyColombia();
  const dia = diaDe(iso);
  if (dia === hoy) return `Hace ${h} h`;
  if (dia === restarDias(hoy, 1)) return `Ayer, ${hora(iso)}`;
  return dia.slice(0, 4) === hoy.slice(0, 4)
    ? fmtFecha.format(new Date(iso)).replace('.', '')
    : fmtFechaAnio.format(new Date(iso)).replace('.', '');
}

/* ─────────── Estado de la cuenta ─────────── */

const ESTADOS: Record<EstadoAdmin, string> = {
  en_linea: 'En línea',
  reciente: 'Activo esta semana',
  inactivo: 'Sin actividad reciente',
  desactivado: 'Cuenta desactivada',
};

export function Estado({ estado }: { estado: EstadoAdmin }) {
  return (
    <span className={styles.estado} data-estado={estado}>
      <span className={styles.estadoPunto} aria-hidden />
      {ESTADOS[estado]}
    </span>
  );
}

export function Avatar({ admin, grande = false }: { admin: Pick<AdminMonitoreado, 'displayName' | 'profilePhotoUrl' | 'estado'>; grande?: boolean }) {
  return (
    <span className={`${styles.avatar} ${grande ? styles.avatarGrande : ''}`} data-estado={admin.estado}>
      {admin.profilePhotoUrl ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={admin.profilePhotoUrl} alt="" />
      ) : (
        <span>{admin.displayName.trim().charAt(0).toUpperCase() || '?'}</span>
      )}
    </span>
  );
}

/* ─────────── Indicadores ─────────── */

export function Indicador({
  etiqueta,
  valor,
  sub,
  tono,
}: {
  etiqueta: string;
  valor: string;
  sub?: string;
  tono: 'zafiro' | 'esmeralda' | 'topacio' | 'rubi' | 'amatista';
}) {
  return (
    <div className={styles.indicador} data-tono={tono}>
      <span className={styles.indicadorEtiqueta}>{etiqueta}</span>
      <span className={styles.indicadorValor}>{valor}</span>
      {sub && <span className={styles.indicadorSub}>{sub}</span>}
    </div>
  );
}

/* ─────────── Minigráfica ─────────── */

/** Una línea pequeña con el área debajo: acciones por día. */
export function Minigrafica({ valores, etiqueta }: { valores: number[]; etiqueta: string }) {
  const ancho = 120;
  const alto = 32;
  const max = Math.max(1, ...valores);
  const n = valores.length;
  if (n === 0) return null;
  const x = (i: number) => (n > 1 ? (ancho * i) / (n - 1) : ancho / 2);
  const y = (v: number) => alto - 2 - ((alto - 4) * v) / max;
  const linea = valores.map((v, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`).join(' ');
  const total = valores.reduce((a, b) => a + b, 0);
  return (
    <svg
      className={styles.minigrafica}
      viewBox={`0 0 ${ancho} ${alto}`}
      preserveAspectRatio="none"
      role="img"
      aria-label={`${etiqueta}: ${num(total)} acciones en el periodo`}
    >
      <path d={`${linea} L${ancho},${alto} L0,${alto} Z`} className={styles.minigraficaArea} />
      <path d={linea} className={styles.minigraficaLinea} vectorEffect="non-scaling-stroke" />
    </svg>
  );
}

/* ─────────── Barra por categorías ─────────── */

/** Barra apilada con la proporción de cada tipo de acción. */
export function BarraCategorias({
  porCategoria,
  conLeyenda = false,
}: {
  porCategoria: Partial<Record<CategoriaMonitoreo, number>>;
  conLeyenda?: boolean;
}) {
  const partes = CATEGORIAS_MONITOREO.map((c) => ({ ...c, total: porCategoria[c.clave] ?? 0 })).filter(
    (c) => c.total > 0,
  );
  const total = partes.reduce((t, p) => t + p.total, 0);
  if (total === 0) return <div className={styles.barraVacia}>Sin acciones en el periodo</div>;
  return (
    <div>
      <div
        className={styles.barraApilada}
        role="img"
        aria-label={partes.map((p) => `${p.etiqueta}: ${num(p.total)}`).join(', ')}
      >
        {partes.map((p) => (
          <span
            key={p.clave}
            style={{ width: `${(p.total / total) * 100}%`, background: p.color }}
            title={`${p.etiqueta}: ${num(p.total)}`}
          />
        ))}
      </div>
      {conLeyenda && (
        <ul className={styles.leyenda}>
          {partes.map((p) => (
            <li key={p.clave}>
              <span className={styles.leyendaPunto} style={{ background: p.color }} />
              {p.etiqueta}
              <strong>{num(p.total)}</strong>
              <small>{Math.round((p.total / total) * 100)} %</small>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

/* ─────────── Mapa de calor ─────────── */

const DIAS_SEMANA = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
const DIAS_LARGOS = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];

function etiquetaHora(h: number) {
  if (h === 0) return '12 a. m.';
  if (h === 12) return '12 m.';
  return h < 12 ? `${h} a. m.` : `${h - 12} p. m.`;
}

/**
 * En qué días y a qué horas se trabaja: 7 filas (lunes a domingo) por 24
 * columnas. Más intenso, más acciones. Las horas de madrugada llevan una
 * marca, porque un cambio a esa hora merece una mirada.
 */
export function MapaCalor({ mapa }: { mapa: number[][] }) {
  const [foco, setFoco] = useState<{ d: number; h: number } | null>(null);
  const max = Math.max(1, ...mapa.flat());
  const total = mapa.flat().reduce((a, b) => a + b, 0);
  const porHora = Array.from({ length: 24 }, (_, h) => mapa.reduce((t, fila) => t + (fila[h] ?? 0), 0));
  const pico = total ? porHora.indexOf(Math.max(...porHora)) : null;
  const nivel = (v: number) => (v === 0 ? 0 : Math.min(5, 1 + Math.floor((v / max) * 4.999)));
  const enFoco = foco ? mapa[foco.d]?.[foco.h] ?? 0 : null;

  return (
    <div className={styles.calor}>
      <div
        className={styles.calorRejilla}
        role="img"
        aria-label={
          total
            ? `Mapa de actividad por día y hora. ${num(total)} acciones; la hora con más es ${etiquetaHora(pico ?? 0)}.`
            : 'Mapa de actividad por día y hora: sin acciones en el periodo.'
        }
        onPointerLeave={() => setFoco(null)}
      >
        <span />
        {Array.from({ length: 24 }, (_, h) => (
          <span key={`h${h}`} className={styles.calorHora} aria-hidden>
            {h % 3 === 0 ? (h === 0 ? '12a' : h === 12 ? '12m' : h < 12 ? `${h}a` : `${h - 12}p`) : ''}
          </span>
        ))}
        {mapa.map((fila, d) => (
          <div key={d} className={styles.calorFila}>
            <span className={styles.calorDia} aria-hidden>
              {DIAS_SEMANA[d]}
            </span>
            {fila.map((v, h) => (
              <span
                key={h}
                className={styles.calorCelda}
                data-nivel={nivel(v)}
                data-madrugada={h < 5 ? 'si' : undefined}
                data-foco={foco?.d === d && foco.h === h ? 'si' : undefined}
                onPointerEnter={() => setFoco({ d, h })}
                title={`${DIAS_LARGOS[d]}, ${etiquetaHora(h)}: ${num(v)} ${v === 1 ? 'acción' : 'acciones'}`}
              />
            ))}
          </div>
        ))}
      </div>
      <div className={styles.calorPie}>
        <span className={styles.calorLectura} aria-live="polite">
          {foco && enFoco !== null
            ? `${DIAS_LARGOS[foco.d].charAt(0).toUpperCase() + DIAS_LARGOS[foco.d].slice(1)} entre ${etiquetaHora(foco.h)} y ${etiquetaHora((foco.h + 1) % 24)}: ${num(enFoco)} ${enFoco === 1 ? 'acción' : 'acciones'}`
            : total
              ? `La hora con más movimiento: ${etiquetaHora(pico ?? 0)}`
              : 'Sin acciones en el periodo'}
        </span>
        <span className={styles.calorEscala} aria-hidden>
          Menos
          {[0, 1, 2, 3, 4, 5].map((n) => (
            <span key={n} className={styles.calorCelda} data-nivel={n} />
          ))}
          Más
        </span>
      </div>
    </div>
  );
}

/* ─────────── Reloj de 24 horas ─────────── */

/** Una franja de 24 horas con las acciones de cada hora, para el detalle. */
export function FranjaHoras({ mapa }: { mapa: number[][] }) {
  const porHora = Array.from({ length: 24 }, (_, h) => mapa.reduce((t, fila) => t + (fila[h] ?? 0), 0));
  const max = Math.max(1, ...porHora);
  return (
    <div className={styles.franja} role="img" aria-label="Acciones por hora del día">
      {porHora.map((v, h) => (
        <div key={h} className={styles.franjaHora} title={`${etiquetaHora(h)}: ${num(v)}`}>
          <span
            className={styles.franjaBarra}
            data-madrugada={h < 5 ? 'si' : undefined}
            style={{ height: `${Math.max(v ? 6 : 0, (v / max) * 100)}%` }}
          />
          <small>{h % 6 === 0 ? etiquetaHora(h) : ''}</small>
        </div>
      ))}
    </div>
  );
}

/* ─────────── Barras simples ─────────── */

export function Barras({
  filas,
  vacio = 'Nada en el periodo',
}: {
  filas: Array<{ clave: string; etiqueta: string; total: number; color?: string; href?: string }>;
  vacio?: string;
}) {
  if (filas.length === 0) return <p className={styles.vacio}>{vacio}</p>;
  const max = Math.max(1, ...filas.map((f) => f.total));
  return (
    <ul className={styles.barras}>
      {filas.map((f) => (
        <li key={f.clave}>
          <div className={styles.barrasTope}>
            {f.href ? (
              <Link href={f.href} className={styles.barrasEtiqueta}>
                {f.etiqueta}
              </Link>
            ) : (
              <span className={styles.barrasEtiqueta}>{f.etiqueta}</span>
            )}
            <span className={styles.barrasValor}>{num(f.total)}</span>
          </div>
          <span className={styles.barrasPista}>
            <span
              className={styles.barrasRelleno}
              style={{ width: `${(f.total / max) * 100}%`, ...(f.color ? { background: f.color } : {}) }}
            />
          </span>
        </li>
      ))}
    </ul>
  );
}

/* ─────────── Alertas ─────────── */

const NIVELES: Record<NivelAlerta, string> = { alta: 'Alta', media: 'Media', baja: 'Baja' };

export function ListaAlertas({
  alertas,
  conCuenta = true,
  vacio = 'Sin alertas en el periodo. Todo en orden.',
}: {
  alertas: AlertaMonitoreo[];
  conCuenta?: boolean;
  vacio?: string;
}) {
  const [nivel, setNivel] = useState<NivelAlerta | 'todas'>('todas');
  const [todas, setTodas] = useState(false);
  if (alertas.length === 0) return <p className={styles.vacio}>{vacio}</p>;
  const cuenta = (n: NivelAlerta) => alertas.filter((a) => a.nivel === n).length;
  const visibles = alertas.filter((a) => nivel === 'todas' || a.nivel === nivel);
  const mostradas = todas ? visibles : visibles.slice(0, 8);
  return (
    <div className={styles.alertas}>
      <div className={styles.chips} role="group" aria-label="Filtrar alertas por nivel">
        <button type="button" aria-pressed={nivel === 'todas'} onClick={() => setNivel('todas')}>
          Todas <strong>{num(alertas.length)}</strong>
        </button>
        {(['alta', 'media', 'baja'] as const).map((n) =>
          cuenta(n) ? (
            <button key={n} type="button" aria-pressed={nivel === n} data-nivel={n} onClick={() => setNivel(n)}>
              {NIVELES[n]} <strong>{num(cuenta(n))}</strong>
            </button>
          ) : null,
        )}
      </div>
      <ul className={styles.alertaLista}>
        {mostradas.map((a) => (
          <li key={a.id} className={styles.alerta} data-nivel={a.nivel}>
            <span className={styles.alertaNivel}>{NIVELES[a.nivel]}</span>
            <div className={styles.alertaTexto}>
              <strong>{a.titulo}</strong>
              <span>{a.detalle}</span>
              <small>
                {haceCuanto(a.createdAt)}
                {conCuenta && a.adminId && (
                  <>
                    {' · '}
                    <Link href={`/admin/monitoreo/${a.adminId}`}>Ver la cuenta</Link>
                  </>
                )}
              </small>
            </div>
          </li>
        ))}
      </ul>
      {visibles.length > 8 && (
        <button type="button" className={styles.botonTexto} onClick={() => setTodas((v) => !v)}>
          {todas ? 'Mostrar menos' : `Ver las ${num(visibles.length)} alertas`}
        </button>
      )}
    </div>
  );
}

/* ─────────── Tarjeta de una cuenta ─────────── */

export function TarjetaAdmin({ admin, ahora }: { admin: AdminMonitoreado; ahora: number }) {
  const iglesias = admin.iglesias.map((i) => i.name);
  return (
    <Link href={`/admin/monitoreo/${admin.id}`} className={styles.tarjeta} data-estado={admin.estado}>
      <div className={styles.tarjetaCabeza}>
        <Avatar admin={admin} />
        <div className={styles.tarjetaNombre}>
          <strong>{admin.displayName}</strong>
          <span>
            @{admin.username} · {roleShortLabel(admin.role)}
          </span>
        </div>
        <Estado estado={admin.estado} />
      </div>

      <p className={styles.tarjetaIglesias}>
        {admin.role === 'ROOT'
          ? 'Todas las iglesias'
          : iglesias.length
            ? iglesias.join(', ')
            : 'Sin iglesia asignada'}
      </p>

      <div className={styles.tarjetaNumeros}>
        <span>
          <strong>{num(admin.totales.acciones)}</strong> acciones
        </span>
        <span>
          <strong>{num(admin.totales.cambios)}</strong> cambios
        </span>
        <span>
          <strong>{num(admin.totales.ingresos)}</strong> ingresos
        </span>
        {admin.totales.fallidos > 0 && (
          <span className={styles.tarjetaFallidos}>
            <strong>{num(admin.totales.fallidos)}</strong> fallidos
          </span>
        )}
      </div>

      <Minigrafica valores={admin.serie} etiqueta={`Actividad de ${admin.displayName}`} />
      <BarraCategorias porCategoria={admin.porCategoria} />

      <div className={styles.tarjetaPie}>
        {admin.ultimaAccion ? (
          <span className={styles.tarjetaUltima}>
            <span className={styles.leyendaPunto} style={{ background: colorCategoria(admin.ultimaAccion.categoria) }} />
            {admin.ultimaAccion.etiqueta}
          </span>
        ) : (
          <span className={styles.tarjetaUltima}>Sin acciones en el periodo</span>
        )}
        <span>Última vez: {haceCuanto(admin.ultimaActividad, ahora)}</span>
        <span>
          {admin.dispositivos.web} {admin.dispositivos.web === 1 ? 'navegador' : 'navegadores'} ·{' '}
          {admin.dispositivos.app} {admin.dispositivos.app === 1 ? 'teléfono' : 'teléfonos'}
        </span>
      </div>
    </Link>
  );
}
