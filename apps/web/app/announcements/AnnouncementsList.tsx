'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';

import { Announcement, firmaDe } from '@/app/lib/announcements';
import { API_BASE_URL } from '@/app/lib/api';
import { NuevoBadge } from '@/app/components/NuevoBadge';
import { formatDateTime } from '@/app/lib/formatDate';

import { FiltersPanel } from './FiltersPanel';
import styles from './AnnouncementsList.module.css';

interface Props {
  initialItems: Announcement[];
  pageSize: number;
}

const EXCERPT_LIMIT = 180;

function buildExcerpt(text: string): string {
  if (text.length <= EXCERPT_LIMIT) return text;
  const sliced = text.slice(0, EXCERPT_LIMIT);
  const lastSpace = sliced.lastIndexOf(' ');
  const safe = lastSpace > 0 ? sliced.slice(0, lastSpace) : sliced;
  return `${safe}…`;
}

export function AnnouncementsList({ initialItems, pageSize }: Props) {
  const [items, setItems] = useState<Announcement[]>(initialItems);
  const [offset, setOffset] = useState(initialItems.length);
  const [hasMore, setHasMore] = useState(initialItems.length === pageSize);
  const [loading, setLoading] = useState(false);
  const [loadingMore, setLoadingMore] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const [showFilters, setShowFilters] = useState(false);

  const [titleEnabled, setTitleEnabled] = useState(false);
  const [title, setTitle] = useState('');
  // El título se consulta cuando la persona deja de escribir, no con cada
  // tecla (antes cada letra lanzaba una consulta y vaciaba la cuadrícula).
  const [debouncedTitle, setDebouncedTitle] = useState('');
  useEffect(() => {
    const timer = window.setTimeout(() => setDebouncedTitle(title), 350);
    return () => window.clearTimeout(timer);
  }, [title]);

  // Solo vale la respuesta de la consulta más reciente: si una vieja llega
  // tarde, no pisa los resultados nuevos.
  const requestId = useRef(0);
  // Si el último fallo fue al traer "más", reintentar continúa desde ahí.
  const [retryReset, setRetryReset] = useState(true);

  const [dateEnabled, setDateEnabled] = useState(false);
  const [fromDate, setFromDate] = useState('');
  const [toDate, setToDate] = useState('');

  const loadPage = useCallback(
    async (reset: boolean, currentOffset: number, query: string) => {
      const id = ++requestId.current;
      if (reset) {
        setLoading(true);
      } else {
        setLoadingMore(true);
      }
      setError(null);

      try {
        const res = await fetch(
          `${API_BASE_URL}/announcements?${query}&offset=${currentOffset}`,
          { cache: 'no-store' },
        );

        if (!res.ok) {
          throw new Error(`HTTP ${res.status}`);
        }

        const data: Announcement[] = await res.json();
        if (id !== requestId.current) return;

        setItems((prev) => (reset ? data : [...prev, ...data]));
        setOffset(reset ? data.length : currentOffset + data.length);
        setHasMore(data.length === pageSize);
      } catch {
        if (id !== requestId.current) return;
        setRetryReset(reset);
        setError(
          reset
            ? 'No se pudieron cargar los anuncios. Intenta de nuevo.'
            : 'No se pudieron traer más anuncios. Intenta de nuevo.',
        );
        // No borramos lo que ya estaba visible: si una re-consulta falla,
        // el usuario conserva lo último que cargó bien (incluido lo que ya
        // había renderizado el servidor). Antes hacíamos setItems([]) aquí,
        // lo que tiraba a la basura datos buenos ante un fallo transitorio.
      } finally {
        if (id === requestId.current) {
          setLoading(false);
          setLoadingMore(false);
        }
      }
    },
    [pageSize],
  );

  const buildQuery = useCallback(() => {
    const params = new URLSearchParams();
    params.set('limit', String(pageSize));

    if (titleEnabled && debouncedTitle.trim()) {
      params.set('title', debouncedTitle.trim());
    }
    if (dateEnabled && fromDate) {
      params.set('fromDate', fromDate);
      if (toDate) params.set('toDate', toDate);
    }
    return params.toString();
  }, [pageSize, titleEnabled, debouncedTitle, dateEnabled, fromDate, toDate]);

  const isFirstRun = useRef(true);
  useEffect(() => {
    // En el primer render confiamos en lo que ya trajo el servidor
    // (initialItems): así la home y esta página se comportan igual y una
    // re-consulta fallida del navegador no borra los anuncios ya cargados.
    // Solo si el servidor no trajo nada intentamos cargar desde el cliente.
    if (isFirstRun.current) {
      isFirstRun.current = false;
      if (initialItems.length > 0) return;
    }
    setHasMore(true);
    void loadPage(true, 0, buildQuery());
  }, [loadPage, buildQuery, initialItems.length]);

  const handleLoadMore = () => {
    void loadPage(false, offset, buildQuery());
  };

  const filtersActive =
    (titleEnabled && title.trim().length > 0) ||
    (dateEnabled && fromDate.length > 0);

  const resultLabel =
    items.length === 1 ? '1 anuncio visible' : `${items.length} anuncios visibles`;

  return (
    <section className={styles.section}>
      <div className={styles.toolbar}>
        <div className={styles.toolbarCopy}>
          <span className={styles.kicker}>Explorar</span>
          <p className={styles.resultText}>{resultLabel}</p>
        </div>

        <button
          type="button"
          className={`${styles.filterBtn} ${showFilters ? styles.filterActive : ''}`}
          onClick={() => setShowFilters((value) => !value)}
          aria-expanded={showFilters}
          aria-controls="filters-panel"
        >
          {showFilters ? 'Ocultar filtros' : filtersActive ? 'Filtros activos' : 'Filtrar'}
        </button>
      </div>

      {showFilters && (
        <div className={styles.filtersWrap} id="filters-panel">
          <FiltersPanel
            titleEnabled={titleEnabled}
            setTitleEnabled={setTitleEnabled}
            title={title}
            setTitle={setTitle}
            dateEnabled={dateEnabled}
            setDateEnabled={setDateEnabled}
            fromDate={fromDate}
            setFromDate={setFromDate}
            toDate={toDate}
            setToDate={setToDate}
          />
        </div>
      )}

      {/* El error va como aviso encima: lo que ya estaba cargado sigue a la
          vista (antes cualquier fallo, incluso en "Mostrar más", lo ocultaba). */}
      {error && (
        <div className={styles.errorBanner} role="alert">
          <span>{error}</span>
          <button
            type="button"
            className={styles.errorRetry}
            onClick={() =>
              retryReset
                ? void loadPage(true, 0, buildQuery())
                : void loadPage(false, offset, buildQuery())
            }
          >
            Reintentar
          </button>
        </div>
      )}

      {loading && items.length === 0 ? (
        <div className={styles.grid}>
          {Array.from({ length: pageSize }).map((_, i) => (
            <div
              key={i}
              className={styles.card}
              aria-busy="true"
              style={{ minHeight: 180, opacity: 0.5 }}
            />
          ))}
        </div>
      ) : items.length > 0 ? (
        <section
          className={`${styles.grid} ${loading ? styles.gridBusy : ''}`}
          aria-busy={loading}
        >
          {items.map((announcement) => (
            <Link
              key={announcement.id}
              href={`/announcements/${announcement.id}`}
              className={styles.linkWrapper}
            >
              <article className={styles.card}>
                <div className={styles.cardHeader}>
                  <span className={styles.cardTags}>
                    <span className={styles.cardBadge}>Publicación</span>
                    <NuevoBadge fecha={announcement.createdAt} />
                  </span>
                  <span className={styles.cardDate}>
                    {formatDateTime(announcement.createdAt)}
                  </span>
                </div>

                <h3 className={styles.cardTitle}>{announcement.title}</h3>

                <p className={styles.excerpt}>
                  {buildExcerpt(announcement.description)}
                </p>

                <footer className={styles.footer}>
                  <span>{firmaDe(announcement)}</span>
                  <span className={styles.readMore}>Abrir detalle</span>
                </footer>
              </article>
            </Link>
          ))}
        </section>
      ) : !error && !loading ? (
        <div className={styles.emptyState}>
          {filtersActive ? (
            <>
              <h2 className={styles.emptyTitle}>No hay anuncios con esos filtros</h2>
              <p className={styles.emptyText}>
                Prueba con otra palabra del título o amplía el rango de fechas.
              </p>
            </>
          ) : (
            <>
              <h2 className={styles.emptyTitle}>Todavía no hay anuncios publicados</h2>
              <p className={styles.emptyText}>
                Cuando la administración publique un comunicado, aparecerá aquí.
              </p>
            </>
          )}
        </div>
      ) : null}

      {hasMore && !loading && items.length > 0 && (
        <button
          type="button"
          className={styles.loadMore}
          onClick={handleLoadMore}
          disabled={loadingMore}
        >
          {loadingMore ? 'Cargando…' : 'Mostrar más'}
        </button>
      )}
    </section>
  );
}
