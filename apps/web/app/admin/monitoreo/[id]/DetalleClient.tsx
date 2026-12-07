'use client';

import Link from 'next/link';
import { useCallback, useEffect, useRef, useState } from 'react';

import { adminGetMonitoreoCuenta, colorCategoria, type DetalleMonitoreo } from '@/app/lib/admin-monitoring';
import { roleShortLabel } from '@/app/lib/i18n';

import { SerieChart } from '../../stats/SerieChart';
import { LineaDeTiempo } from '../LineaDeTiempo';
import {
  Avatar,
  Barras,
  BarraCategorias,
  Estado,
  FranjaHoras,
  Indicador,
  ListaAlertas,
  MapaCalor,
  haceCuanto,
  hoyColombia,
  num,
  restarDias,
} from '../piezas';
import styles from '../monitoreo.module.css';

type Rango = '7' | '30' | '90' | '365';

const RANGOS: Array<{ clave: Rango; etiqueta: string }> = [
  { clave: '7', etiqueta: '7 días' },
  { clave: '30', etiqueta: '30 días' },
  { clave: '90', etiqueta: '3 meses' },
  { clave: '365', etiqueta: '12 meses' },
];

const SERIES = [
  { clave: 'total', etiqueta: 'Todas', color: 'var(--gem-sapphire)', area: true },
  { clave: 'cambios', etiqueta: 'Cambios', color: 'var(--gem-emerald)' },
  { clave: 'ingresos', etiqueta: 'Ingresos', color: 'var(--gem-topaz)' },
  { clave: 'fallidos', etiqueta: 'Fallidos', color: 'var(--gem-ruby)' },
];

const PERMISOS_GLOBALES: Record<string, string> = {
  TODOS: 'Todo (cuenta principal)',
  MANAGE_GLOBAL_ANNOUNCEMENTS: 'Anuncios generales',
  MANAGE_CHURCHES: 'Todas las iglesias',
  VIEW_ALL_REPORTS: 'Informes de todas las iglesias',
  MANAGE_GLOBAL_EVENTS: 'Eventos generales',
  MANAGE_ADMINS: 'Administradores',
};

function horaPico(h: number | null) {
  if (h === null) return 'Sin datos';
  const f = (x: number) => (x === 0 ? '12 a. m.' : x === 12 ? '12 m.' : x < 12 ? `${x} a. m.` : `${x - 12} p. m.`);
  return `${f(h)} a ${f((h + 1) % 24)}`;
}

/** Todo lo de una cuenta: actividad, horario, iglesias, dispositivos, direcciones y registro. */
export function DetalleClient({ id }: { id: string }) {
  const hoy = hoyColombia();
  const [rango, setRango] = useState<Rango>('30');
  const [datos, setDatos] = useState<DetalleMonitoreo | null>(null);
  const [cargando, setCargando] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const pedido = useRef(0);
  const desde = restarDias(hoy, Number(rango) - 1);

  const cargar = useCallback(async () => {
    const n = ++pedido.current;
    setCargando(true);
    setError(null);
    try {
      const r = await adminGetMonitoreoCuenta(id, desde, hoy);
      if (n === pedido.current) setDatos(r);
    } catch (e) {
      if (n === pedido.current) setError(e instanceof Error ? e.message : 'No se pudo cargar la cuenta.');
    } finally {
      if (n === pedido.current) setCargando(false);
    }
  }, [id, desde, hoy]);

  useEffect(() => {
    void cargar();
  }, [cargar]);

  const a = datos?.admin;

  return (
    <div className={styles.pagina}>
      <nav className={styles.migas} aria-label="Ruta">
        <Link href="/admin/monitoreo">Monitoreo</Link>
        <span aria-hidden>/</span>
        <span>{a?.displayName ?? 'Cuenta'}</span>
      </nav>

      {error && <div className={styles.error}>{error}</div>}
      {cargando && !datos && <p className={styles.vacio}>Cargando la cuenta…</p>}

      {datos && a && (
        <>
          <header className={styles.perfil}>
            <Avatar admin={a} grande />
            <div className={styles.perfilTexto}>
              <h1 className={styles.titulo}>{a.displayName}</h1>
              <p className={styles.perfilLinea}>
                @{a.username} · {roleShortLabel(a.role)} · creada {haceCuanto(a.creado).toLowerCase()}
              </p>
              <Estado estado={a.estado} />
            </div>
            <div className={styles.perfilAcciones}>
              <div className={styles.segmentado} role="group" aria-label="Periodo">
                {RANGOS.map((r) => (
                  <button key={r.clave} type="button" aria-pressed={rango === r.clave} onClick={() => setRango(r.clave)}>
                    {r.etiqueta}
                  </button>
                ))}
              </div>
              {a.role !== 'ROOT' && (
                <Link href={`/admin/security/accounts/${a.id}`} className={styles.botonSecundario}>
                  Permisos y dispositivos
                </Link>
              )}
            </div>
          </header>

          <div className={`${styles.informe} ${cargando ? styles.recargando : ''}`}>
            <div className={styles.indicadores}>
              <Indicador
                etiqueta="Acciones"
                valor={num(a.totales.acciones)}
                sub={`${num(a.totales.cambios)} cambios`}
                tono="zafiro"
              />
              <Indicador
                etiqueta="Días con actividad"
                valor={num(datos.horario.diasActivos)}
                sub={`De ${num(datos.dias.length)} en el periodo`}
                tono="esmeralda"
              />
              <Indicador
                etiqueta="Horario"
                valor={
                  datos.horario.primeraHora && datos.horario.ultimaHora
                    ? `${datos.horario.primeraHora} – ${datos.horario.ultimaHora}`
                    : 'Sin datos'
                }
                sub={`Más movimiento: ${horaPico(datos.horario.horaPico)}`}
                tono="topacio"
              />
              <Indicador
                etiqueta="Intentos fallidos"
                valor={num(a.totales.fallidos)}
                sub={`${num(a.totales.ingresos)} ingresos aprobados`}
                tono="rubi"
              />
              <Indicador
                etiqueta="Última vez"
                valor={haceCuanto(a.ultimaActividad)}
                sub={a.ultimoIngreso ? `Último ingreso: ${haceCuanto(a.ultimoIngreso).toLowerCase()}` : 'Nunca ha ingresado'}
                tono="amatista"
              />
            </div>

            <div className={styles.dosColumnas}>
              <section className={styles.tarjetaSeccion}>
                <div className={styles.seccionCabeza}>
                  <h2>Actividad por día</h2>
                </div>
                <SerieChart titulo={`Acciones de ${a.displayName} por día`} datos={datos.serie} series={SERIES} alto={240} />
              </section>
              <section className={styles.tarjetaSeccion}>
                <div className={styles.seccionCabeza}>
                  <h2>Para revisar</h2>
                </div>
                <ListaAlertas alertas={datos.alertas} conCuenta={false} vacio="Sin alertas para esta cuenta en el periodo." />
              </section>
            </div>

            <div className={styles.dosColumnas}>
              <section className={styles.tarjetaSeccion}>
                <div className={styles.seccionCabeza}>
                  <h2>Cuándo trabaja</h2>
                </div>
                <MapaCalor mapa={datos.mapaCalor} />
                <FranjaHoras mapa={datos.mapaCalor} />
              </section>
              <section className={styles.tarjetaSeccion}>
                <div className={styles.seccionCabeza}>
                  <h2>Qué hace</h2>
                </div>
                <BarraCategorias
                  porCategoria={Object.fromEntries(datos.porCategoria.map((c) => [c.clave, c.total]))}
                  conLeyenda
                />
                <h3 className={styles.subseccion}>Acciones más frecuentes</h3>
                <Barras
                  filas={datos.acciones.map((x) => ({ clave: x.actionType, etiqueta: x.etiqueta, total: x.total }))}
                  vacio="Sin acciones en el periodo."
                />
              </section>
            </div>

            <div className={styles.dosColumnas}>
              <section className={styles.tarjetaSeccion}>
                <div className={styles.seccionCabeza}>
                  <h2>Iglesias</h2>
                  <span className={styles.seccionNota}>Dónde hizo cambios</span>
                </div>
                <Barras
                  filas={datos.iglesias.map((i) => ({
                    clave: i.id,
                    etiqueta: i.name,
                    total: i.total,
                    color: 'var(--gem-amethyst)',
                    href: `/admin/churches/${i.id}`,
                  }))}
                  vacio="No tocó ninguna iglesia en el periodo."
                />
                <h3 className={styles.subseccion}>Permisos</h3>
                <ul className={styles.etiquetas}>
                  {a.permisos.globales.map((p) => (
                    <li key={p}>{PERMISOS_GLOBALES[p] ?? p}</li>
                  ))}
                  {a.role !== 'ROOT' &&
                    a.iglesias.map((i) => (
                      <li key={i.id} data-tipo="iglesia">
                        {i.name}
                      </li>
                    ))}
                  {a.role !== 'ROOT' && a.permisos.globales.length === 0 && a.iglesias.length === 0 && (
                    <li>Sin permisos asignados</li>
                  )}
                </ul>
                {a.role !== 'ROOT' && (
                  <p className={styles.nota}>
                    {num(a.permisos.porIglesia)} {a.permisos.porIglesia === 1 ? 'permiso' : 'permisos'} repartidos
                    entre sus iglesias.
                  </p>
                )}
              </section>

              <section className={styles.tarjetaSeccion}>
                <div className={styles.seccionCabeza}>
                  <h2>Dispositivos</h2>
                  <span className={styles.seccionNota}>
                    {num(a.dispositivos.activos)} {a.dispositivos.activos === 1 ? 'aprobado' : 'aprobados'} de{' '}
                    {num(a.dispositivos.total)}
                  </span>
                </div>
                {datos.dispositivos.length === 0 ? (
                  <p className={styles.vacio}>Sin dispositivos vinculados.</p>
                ) : (
                  <ul className={styles.dispositivos}>
                    {datos.dispositivos.map((d) => (
                      <li key={d.id} data-en-linea={d.enLinea ? 'si' : undefined} data-estado={d.estado}>
                        <span className={styles.dispositivoIcono} aria-hidden>
                          {d.tipo === 'APP' ? (
                            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8">
                              <rect x="6" y="2.5" width="12" height="19" rx="2.5" />
                              <path d="M10.5 18.5h3" strokeLinecap="round" />
                            </svg>
                          ) : (
                            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8">
                              <rect x="3" y="4" width="18" height="12" rx="2" />
                              <path d="M8 20h8M12 16v4" strokeLinecap="round" />
                            </svg>
                          )}
                        </span>
                        <div>
                          <strong>{d.nombre}</strong>
                          <span>
                            {d.navegador ?? (d.tipo === 'APP' ? 'App AIENC' : 'Navegador')}
                            {d.ip ? ` · ${d.ip}` : ''}
                          </span>
                          <small>
                            {d.enLinea
                              ? 'En línea ahora'
                              : d.estado === 'APPROVED'
                                ? `Visto ${haceCuanto(d.ultimaVez).toLowerCase()}`
                                : d.estado === 'REVOKED'
                                  ? 'Revocado'
                                  : d.estado === 'PENDING'
                                    ? 'Esperando aprobación'
                                    : 'Rechazado'}
                          </small>
                        </div>
                      </li>
                    ))}
                  </ul>
                )}
                <h3 className={styles.subseccion}>Direcciones IP del periodo</h3>
                {datos.ips.length === 0 ? (
                  <p className={styles.vacio}>Sin direcciones registradas.</p>
                ) : (
                  <table className={styles.tabla}>
                    <thead>
                      <tr>
                        <th scope="col">Dirección</th>
                        <th scope="col">Veces</th>
                        <th scope="col">Última vez</th>
                      </tr>
                    </thead>
                    <tbody>
                      {datos.ips.slice(0, 12).map((ip) => (
                        <tr key={ip.ip}>
                          <td>
                            <code>{ip.ip}</code>
                          </td>
                          <td>{num(ip.veces)}</td>
                          <td>{haceCuanto(ip.ultimaVez)}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                )}
              </section>
            </div>

            <section className={styles.tarjetaSeccion}>
              <div className={styles.seccionCabeza}>
                <h2>Registro de {a.displayName}</h2>
                {a.ultimaAccion && (
                  <span className={styles.seccionNota}>
                    <span className={styles.leyendaPunto} style={{ background: colorCategoria(a.ultimaAccion.categoria) }} />
                    Lo último: {a.ultimaAccion.etiqueta.toLowerCase()}, {haceCuanto(a.ultimaAccion.createdAt).toLowerCase()}
                  </span>
                )}
              </div>
              <LineaDeTiempo desde={datos.desde} hasta={datos.hasta} actorFijo={a.id} />
            </section>
          </div>
        </>
      )}
    </div>
  );
}
