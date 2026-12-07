'use client';

import Link from 'next/link';
import { useCallback, useEffect, useRef, useState } from 'react';

import {
  CATEGORIAS_MONITOREO,
  adminGetMonitoreo,
  type AdminMonitoreado,
  type VistaGeneralMonitoreo,
} from '@/app/lib/admin-monitoring';

import { SerieChart } from '../stats/SerieChart';
import { LineaDeTiempo } from './LineaDeTiempo';
import {
  BarraCategorias,
  Indicador,
  ListaAlertas,
  MapaCalor,
  TarjetaAdmin,
  haceCuanto,
  hoyColombia,
  num,
  restarDias,
} from './piezas';
import styles from './monitoreo.module.css';

type Rango = '7' | '30' | '90' | '365' | 'propio';

const RANGOS: Array<{ clave: Rango; etiqueta: string }> = [
  { clave: '7', etiqueta: '7 días' },
  { clave: '30', etiqueta: '30 días' },
  { clave: '90', etiqueta: '3 meses' },
  { clave: '365', etiqueta: '12 meses' },
];

/** Cada cuánto se refresca solo mientras la pestaña está a la vista. */
const REFRESCO_MS = 60_000;

const SERIES = [
  { clave: 'total', etiqueta: 'Todas', color: 'var(--gem-sapphire)', area: true },
  { clave: 'cambios', etiqueta: 'Cambios', color: 'var(--gem-emerald)' },
  { clave: 'ingresos', etiqueta: 'Ingresos', color: 'var(--gem-topaz)' },
  { clave: 'fallidos', etiqueta: 'Fallidos', color: 'var(--gem-ruby)' },
];

/** Comparativo: una barra por cuenta, partida por tipo de acción. */
function Comparativo({ admins }: { admins: AdminMonitoreado[] }) {
  const con = admins.filter((a) => a.totales.acciones > 0).sort((a, b) => b.totales.acciones - a.totales.acciones);
  if (con.length === 0) return <p className={styles.vacio}>Nadie ha hecho nada en el periodo.</p>;
  const max = Math.max(1, ...con.map((a) => a.totales.acciones));
  return (
    <ul className={styles.comparativo}>
      {con.map((a) => (
        <li key={a.id}>
          <Link href={`/admin/monitoreo/${a.id}`} className={styles.comparativoNombre}>
            {a.displayName}
          </Link>
          <span className={styles.comparativoPista}>
            <span className={styles.comparativoBarra} style={{ width: `${(a.totales.acciones / max) * 100}%` }}>
              {CATEGORIAS_MONITOREO.map((c) => {
                const n = a.porCategoria[c.clave] ?? 0;
                return n ? (
                  <span
                    key={c.clave}
                    style={{ flexGrow: n, background: c.color }}
                    title={`${c.etiqueta}: ${num(n)}`}
                  />
                ) : null;
              })}
            </span>
          </span>
          <span className={styles.comparativoValor}>{num(a.totales.acciones)}</span>
        </li>
      ))}
    </ul>
  );
}

/**
 * Monitoreo de los administradores, solo para la cuenta principal: quién está
 * en línea, qué hace cada uno, a qué horas, desde dónde, y lo que conviene
 * revisar (alertas). Todo sale del registro de acciones del panel.
 */
export function MonitoreoClient() {
  const hoy = hoyColombia();
  const [rango, setRango] = useState<Rango>('30');
  const [desde, setDesde] = useState(restarDias(hoy, 29));
  const [hasta, setHasta] = useState(hoy);
  const [datos, setDatos] = useState<VistaGeneralMonitoreo | null>(null);
  const [cargando, setCargando] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [version, setVersion] = useState(0);
  const [ahora, setAhora] = useState(() => Date.now());
  const [verInactivas, setVerInactivas] = useState(false);
  const pedido = useRef(0);

  const cargar = useCallback(async (d: string, h: string, silencioso = false) => {
    const n = ++pedido.current;
    if (!silencioso) setCargando(true);
    setError(null);
    try {
      const r = await adminGetMonitoreo(d, h);
      if (n !== pedido.current) return;
      setDatos(r);
      setAhora(Date.now());
    } catch (e) {
      if (n === pedido.current && !silencioso) {
        setError(e instanceof Error ? e.message : 'No se pudo cargar el monitoreo.');
      }
    } finally {
      if (n === pedido.current) setCargando(false);
    }
  }, []);

  useEffect(() => {
    void cargar(desde, hasta);
  }, [cargar, desde, hasta]);

  // Se pone al día solo cada minuto, y al volver a la pestaña.
  useEffect(() => {
    const refrescar = () => {
      if (document.visibilityState === 'visible') void cargar(desde, hasta, true);
    };
    const t = window.setInterval(refrescar, REFRESCO_MS);
    document.addEventListener('visibilitychange', refrescar);
    return () => {
      window.clearInterval(t);
      document.removeEventListener('visibilitychange', refrescar);
    };
  }, [cargar, desde, hasta]);

  function elegir(r: Rango) {
    setRango(r);
    if (r === 'propio') return;
    setDesde(restarDias(hoy, Number(r) - 1));
    setHasta(hoy);
  }

  function actualizar() {
    void cargar(desde, hasta);
    setVersion((v) => v + 1);
  }

  const admins = datos?.admins ?? [];
  const otras = admins.filter((a) => a.role !== 'ROOT');
  const activas = admins.filter((a) => a.estado !== 'desactivado');
  const tarjetas = verInactivas ? admins : admins.filter((a) => a.estado !== 'desactivado');
  const altas = datos?.alertas.filter((a) => a.nivel === 'alta').length ?? 0;
  const t = datos?.totales;

  return (
    <div className={styles.pagina}>
      <header className={styles.cabecera}>
        <div>
          <p className={styles.antetitulo}>Cuenta principal</p>
          <h1 className={styles.titulo}>Monitoreo</h1>
          <p className={styles.subtitulo}>
            Qué hace cada administrador, a qué horas y desde dónde. Sale del registro de acciones del
            panel; las horas son de Colombia.
          </p>
        </div>
        <div className={styles.rangos}>
          <div className={styles.segmentado} role="group" aria-label="Periodo">
            {RANGOS.map((r) => (
              <button key={r.clave} type="button" aria-pressed={rango === r.clave} onClick={() => elegir(r.clave)}>
                {r.etiqueta}
              </button>
            ))}
          </div>
          <div className={styles.fechas}>
            <label className={styles.campo}>
              <span>Desde</span>
              <input
                type="date"
                value={desde}
                max={hasta}
                onChange={(e) => {
                  if (!e.target.value) return;
                  setRango('propio');
                  setDesde(e.target.value);
                }}
              />
            </label>
            <label className={styles.campo}>
              <span>Hasta</span>
              <input
                type="date"
                value={hasta}
                min={desde}
                max={hoy}
                onChange={(e) => {
                  if (!e.target.value) return;
                  setRango('propio');
                  setHasta(e.target.value);
                }}
              />
            </label>
          </div>
          <div className={styles.vivo}>
            <span className={styles.vivoPunto} aria-hidden />
            <span>
              {datos ? `Actualizado ${haceCuanto(datos.generado, ahora).toLowerCase()}` : 'Cargando…'}
            </span>
            <button type="button" className={styles.botonTexto} onClick={actualizar} disabled={cargando}>
              Actualizar
            </button>
          </div>
        </div>
      </header>

      {error && <div className={styles.error}>{error}</div>}
      {cargando && !datos && <p className={styles.vacio}>Cargando el monitoreo…</p>}

      {datos && t && (
        <div className={`${styles.informe} ${cargando ? styles.recargando : ''}`}>
          <div className={styles.indicadores}>
            <Indicador
              etiqueta="En línea ahora"
              valor={num(t.enLinea)}
              sub={`De ${num(activas.length)} ${activas.length === 1 ? 'cuenta activa' : 'cuentas activas'}`}
              tono="esmeralda"
            />
            <Indicador
              etiqueta="Acciones"
              valor={num(t.acciones)}
              sub={`${num(t.cambios)} cambios · ${num(t.adminsConActividad)} ${t.adminsConActividad === 1 ? 'cuenta' : 'cuentas'} con actividad`}
              tono="zafiro"
            />
            <Indicador etiqueta="Ingresos" valor={num(t.ingresos)} sub="Inicios de sesión aprobados" tono="topacio" />
            <Indicador
              etiqueta="Intentos fallidos"
              valor={num(t.fallidos)}
              sub="Contraseña, bloqueos y accesos negados"
              tono="rubi"
            />
            <Indicador
              etiqueta="Alertas"
              valor={num(t.alertas)}
              sub={altas ? `${num(altas)} de nivel alto` : 'Ninguna de nivel alto'}
              tono="amatista"
            />
          </div>

          <div className={styles.dosColumnas}>
            <section className={styles.tarjetaSeccion}>
              <div className={styles.seccionCabeza}>
                <h2>Actividad por día</h2>
              </div>
              <SerieChart titulo="Acciones del panel por día" datos={datos.serie} series={SERIES} alto={260} />
            </section>
            <section className={styles.tarjetaSeccion}>
              <div className={styles.seccionCabeza}>
                <h2>Para revisar</h2>
                <span className={styles.seccionNota}>Alertas del periodo</span>
              </div>
              <ListaAlertas alertas={datos.alertas} />
            </section>
          </div>

          <div className={styles.dosColumnas}>
            <section className={styles.tarjetaSeccion}>
              <div className={styles.seccionCabeza}>
                <h2>Cuándo se trabaja</h2>
                <span className={styles.seccionNota}>Día de la semana y hora</span>
              </div>
              <MapaCalor mapa={datos.mapaCalor} />
            </section>
            <section className={styles.tarjetaSeccion}>
              <div className={styles.seccionCabeza}>
                <h2>Qué se hace</h2>
                <span className={styles.seccionNota}>Por tipo de acción</span>
              </div>
              <BarraCategorias
                porCategoria={Object.fromEntries(datos.categorias.map((c) => [c.clave, c.total]))}
                conLeyenda
              />
            </section>
          </div>

          <section className={styles.tarjetaSeccion}>
            <div className={styles.seccionCabeza}>
              <h2>Quién hace más</h2>
              <span className={styles.seccionNota}>Acciones de cada cuenta, partidas por tipo</span>
            </div>
            <Comparativo admins={admins} />
          </section>

          <section>
            <div className={styles.seccionCabeza}>
              <h2>Cuentas</h2>
              <span className={styles.seccionNota}>
                {num(otras.length)} {otras.length === 1 ? 'administrador' : 'administradores'} además de la
                principal
              </span>
              {admins.some((a) => a.estado === 'desactivado') && (
                <label className={styles.casilla}>
                  <input type="checkbox" checked={verInactivas} onChange={(e) => setVerInactivas(e.target.checked)} />
                  Mostrar desactivadas
                </label>
              )}
            </div>
            <div className={styles.tarjetas}>
              {tarjetas.map((a) => (
                <TarjetaAdmin key={a.id} admin={a} ahora={ahora} />
              ))}
            </div>
          </section>

          <section className={styles.tarjetaSeccion}>
            <div className={styles.seccionCabeza}>
              <h2>Registro</h2>
              <span className={styles.seccionNota}>Todo lo que se hizo en el panel, lo más reciente arriba</span>
            </div>
            <LineaDeTiempo
              desde={datos.desde}
              hasta={datos.hasta}
              version={version}
              cuentas={admins.map((a) => ({ id: a.id, nombre: `${a.displayName} (@${a.username})` }))}
            />
          </section>
        </div>
      )}
    </div>
  );
}
