'use client';

import Link from 'next/link';
import { useCallback, useEffect, useRef, useState } from 'react';

import {
  CATEGORIAS_MONITOREO,
  adminGetLineaDeTiempo,
  colorCategoria,
  type RenglonMonitoreo,
} from '@/app/lib/admin-monitoring';

import { diaDe, diaLargo, hora, num } from './piezas';
import styles from './monitoreo.module.css';

type Props = {
  desde: string;
  hasta: string;
  /** Cuentas para el filtro. Sin esto (detalle de una cuenta) no se muestra. */
  cuentas?: Array<{ id: string; nombre: string }>;
  /** Fija la cuenta (en el detalle). */
  actorFijo?: string;
  /** Cambia cuando se pide recargar todo (por ejemplo, el botón Actualizar). */
  version?: number;
};

const POR_PAGINA = 50;

/** Comillas para CSV: todo entre comillas dobles, las internas duplicadas. */
const celda = (v: string | null | undefined) => `"${(v ?? '').replace(/"/g, '""')}"`;

/**
 * El registro de todo lo que se hizo en el panel, del más reciente al más
 * viejo, agrupado por día. Se filtra por cuenta, tipo de acción, texto y
 * "solo alertas"; carga de 50 en 50 y lo cargado se puede bajar en CSV.
 */
export function LineaDeTiempo({ desde, hasta, cuentas, actorFijo, version = 0 }: Props) {
  const [actor, setActor] = useState('');
  const [categoria, setCategoria] = useState('');
  const [texto, setTexto] = useState('');
  const [busqueda, setBusqueda] = useState('');
  const [soloAlertas, setSoloAlertas] = useState(false);
  const [items, setItems] = useState<RenglonMonitoreo[]>([]);
  const [siguiente, setSiguiente] = useState<string | null>(null);
  const [cargando, setCargando] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [abierto, setAbierto] = useState<string | null>(null);
  const pedido = useRef(0);

  // La búsqueda espera a que se deje de escribir.
  useEffect(() => {
    const t = window.setTimeout(() => setBusqueda(texto), 350);
    return () => window.clearTimeout(t);
  }, [texto]);

  const filtro = useCallback(
    (antes: string | null) => ({
      from: desde,
      to: hasta,
      actor: actorFijo ?? (actor || undefined),
      categoria: categoria || undefined,
      q: busqueda,
      soloAlertas,
      antes,
      limite: POR_PAGINA,
    }),
    [desde, hasta, actorFijo, actor, categoria, busqueda, soloAlertas],
  );

  useEffect(() => {
    const n = ++pedido.current;
    setCargando(true);
    setError(null);
    adminGetLineaDeTiempo(filtro(null))
      .then((r) => {
        if (n !== pedido.current) return;
        setItems(r.items);
        setSiguiente(r.siguiente);
      })
      .catch((e: unknown) => {
        if (n !== pedido.current) return;
        setError(e instanceof Error ? e.message : 'No se pudo cargar el registro.');
        setItems([]);
        setSiguiente(null);
      })
      .finally(() => {
        if (n === pedido.current) setCargando(false);
      });
  }, [filtro, version]);

  async function verMas() {
    if (!siguiente) return;
    const n = ++pedido.current;
    setCargando(true);
    try {
      const r = await adminGetLineaDeTiempo(filtro(siguiente));
      if (n !== pedido.current) return;
      setItems((prev) => [...prev, ...r.items]);
      setSiguiente(r.siguiente);
    } catch (e) {
      if (n === pedido.current) setError(e instanceof Error ? e.message : 'No se pudo cargar más.');
    } finally {
      if (n === pedido.current) setCargando(false);
    }
  }

  function exportar() {
    const cabecera = ['Fecha', 'Hora', 'Cuenta', 'Usuario', 'Acción', 'Tipo', 'Detalle', 'Iglesia', 'Dispositivo', 'Navegador', 'Dirección IP', 'Alerta'];
    const filas = items.map((r) =>
      [
        diaDe(r.createdAt),
        hora(r.createdAt),
        r.actor?.displayName ?? 'Sin cuenta',
        r.actor ? `@${r.actor.username}` : '',
        r.etiqueta,
        CATEGORIAS_MONITOREO.find((c) => c.clave === r.categoria)?.etiqueta ?? r.categoria,
        r.descripcion,
        r.iglesia?.name ?? '',
        r.dispositivo?.nombre ?? '',
        r.navegador ?? '',
        r.ip ?? '',
        r.alerta ? 'Sí' : '',
      ]
        .map(celda)
        .join(','),
    );
    // El BOM hace que Excel abra las tildes bien.
    const blob = new Blob(['﻿' + [cabecera.map(celda).join(','), ...filas].join('\r\n')], {
      type: 'text/csv;charset=utf-8',
    });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `registro-panel-${desde}-a-${hasta}.csv`;
    document.body.appendChild(a);
    a.click();
    a.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
  }

  // Agrupado por día, en el orden en que llegan (más reciente primero).
  const grupos: Array<{ dia: string; filas: RenglonMonitoreo[] }> = [];
  for (const r of items) {
    const dia = diaDe(r.createdAt);
    const ultimo = grupos[grupos.length - 1];
    if (ultimo && ultimo.dia === dia) ultimo.filas.push(r);
    else grupos.push({ dia, filas: [r] });
  }

  const hayFiltros = Boolean(actor || categoria || busqueda || soloAlertas);

  return (
    <div className={styles.linea}>
      <div className={styles.lineaFiltros}>
        {cuentas && !actorFijo && (
          <label className={styles.campo}>
            <span>Cuenta</span>
            <select value={actor} onChange={(e) => setActor(e.target.value)}>
              <option value="">Todas</option>
              {cuentas.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.nombre}
                </option>
              ))}
            </select>
          </label>
        )}
        <label className={styles.campo}>
          <span>Tipo</span>
          <select value={categoria} onChange={(e) => setCategoria(e.target.value)}>
            <option value="">Todos</option>
            {CATEGORIAS_MONITOREO.map((c) => (
              <option key={c.clave} value={c.clave}>
                {c.etiqueta}
              </option>
            ))}
          </select>
        </label>
        <label className={`${styles.campo} ${styles.campoAncho}`}>
          <span>Buscar</span>
          <input
            type="search"
            value={texto}
            onChange={(e) => setTexto(e.target.value)}
            placeholder="Título, nombre, dirección IP…"
            maxLength={80}
          />
        </label>
        <label className={styles.casilla}>
          <input type="checkbox" checked={soloAlertas} onChange={(e) => setSoloAlertas(e.target.checked)} />
          Solo alertas
        </label>
        <div className={styles.lineaAcciones}>
          {hayFiltros && (
            <button
              type="button"
              className={styles.botonTexto}
              onClick={() => {
                setActor('');
                setCategoria('');
                setTexto('');
                setBusqueda('');
                setSoloAlertas(false);
              }}
            >
              Quitar filtros
            </button>
          )}
          <button type="button" className={styles.botonSecundario} onClick={exportar} disabled={items.length === 0}>
            Descargar CSV ({num(items.length)})
          </button>
        </div>
      </div>

      {error && <div className={styles.error}>{error}</div>}

      {!cargando && !error && items.length === 0 && (
        <p className={styles.vacio}>
          {hayFiltros ? 'Nada coincide con esos filtros en el periodo.' : 'No hay movimientos en el periodo.'}
        </p>
      )}

      <div className={cargando && items.length ? styles.recargando : undefined}>
        {grupos.map((g) => (
          <section key={g.dia} className={styles.lineaDia}>
            <h4 className={styles.lineaDiaTitulo}>
              {diaLargo(g.dia)}
              <small>
                {num(g.filas.length)} {g.filas.length === 1 ? 'movimiento' : 'movimientos'}
                {siguiente && g === grupos[grupos.length - 1] ? ' cargados' : ''}
              </small>
            </h4>
            <ol className={styles.lineaLista}>
              {g.filas.map((r) => {
                const abiertoEste = abierto === r.id;
                return (
                  <li key={r.id} className={styles.renglon} data-alerta={r.alerta ? 'si' : undefined}>
                    <span className={styles.renglonHora}>{hora(r.createdAt)}</span>
                    <span
                      className={styles.renglonPunto}
                      style={{ background: colorCategoria(r.categoria) }}
                      aria-hidden
                    />
                    <div className={styles.renglonCuerpo}>
                      <button
                        type="button"
                        className={styles.renglonTitulo}
                        aria-expanded={abiertoEste}
                        onClick={() => setAbierto(abiertoEste ? null : r.id)}
                      >
                        <strong>{r.etiqueta}</strong>
                        {r.alerta && <span className={styles.marcaAlerta}>Alerta</span>}
                      </button>
                      <span className={styles.renglonDetalle}>{r.descripcion}</span>
                      <span className={styles.renglonMeta}>
                        {r.actor ? (
                          actorFijo ? (
                            <span>{r.actor.displayName}</span>
                          ) : (
                            <Link href={`/admin/monitoreo/${r.actor.id}`}>{r.actor.displayName}</Link>
                          )
                        ) : (
                          <span>Sin cuenta</span>
                        )}
                        {r.iglesia && <span>{r.iglesia.name}</span>}
                        {(r.navegador || r.dispositivo) && (
                          <span>{r.navegador ?? (r.dispositivo?.tipo === 'APP' ? 'App' : 'Navegador')}</span>
                        )}
                      </span>
                      {abiertoEste && (
                        <dl className={styles.renglonMas}>
                          <dt>Dirección IP</dt>
                          <dd>{r.ip ?? 'Sin dato'}</dd>
                          <dt>Dispositivo</dt>
                          <dd>{r.dispositivo ? `${r.dispositivo.nombre} (${r.dispositivo.tipo === 'APP' ? 'app' : 'web'})` : 'Sin dato'}</dd>
                          <dt>Código de la acción</dt>
                          <dd>
                            <code>{r.actionType}</code>
                          </dd>
                          {r.targetType && (
                            <>
                              <dt>Sobre</dt>
                              <dd>
                                <code>
                                  {r.targetType}
                                  {r.targetId ? ` ${r.targetId.slice(0, 8)}` : ''}
                                </code>
                              </dd>
                            </>
                          )}
                        </dl>
                      )}
                    </div>
                  </li>
                );
              })}
            </ol>
          </section>
        ))}
      </div>

      {cargando && items.length === 0 && <p className={styles.vacio}>Cargando el registro…</p>}

      {siguiente && (
        <button type="button" className={styles.botonSecundario} onClick={() => void verMas()} disabled={cargando}>
          {cargando ? 'Cargando…' : 'Ver más'}
        </button>
      )}
    </div>
  );
}
