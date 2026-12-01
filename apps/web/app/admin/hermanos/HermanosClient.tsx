'use client';

import { useCallback, useEffect, useState } from 'react';

import { adminFetch } from '@/app/lib/api';
import {
  type AdminMember,
  type AdminPost,
  type JoinCode,
  type MemberReportRow,
  type MembersSummary,
  membersApi,
} from '@/app/lib/admin-members';

import styles from './hermanos.module.css';

type Pestana = 'solicitudes' | 'urgentes' | 'denuncias' | 'hermanos' | 'codigos' | 'confidenciales';

const MOTIVOS: Record<string, string> = {
  OFENSIVO: 'Ofensivo o irrespetuoso',
  ACOSO: 'Acoso',
  SPAM: 'Publicidad o spam',
  CONTENIDO_SEXUAL: 'Contenido sexual',
  VIOLENCIA: 'Violencia o amenazas',
  SUPLANTACION: 'Suplantación',
  OTRO: 'Otro',
};

const ESTADOS: Record<string, string> = {
  PENDING: 'Pendiente',
  ACTIVE: 'Activo',
  SUSPENDED: 'Suspendido',
  REJECTED: 'Rechazado',
};

const fecha = (s: string) =>
  new Date(s).toLocaleDateString('es-CO', { day: 'numeric', month: 'short', year: 'numeric' });

export function HermanosClient({
  iglesiasPermitidas,
}: {
  /** null = la cuenta principal: todas las iglesias. */
  iglesiasPermitidas: Array<{ id: string; name: string }> | null;
}) {
  const [pestana, setPestana] = useState<Pestana>('solicitudes');
  const [resumen, setResumen] = useState<MembersSummary | null>(null);
  const [aviso, setAviso] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  const cargarResumen = useCallback(() => {
    membersApi.summary().then(setResumen).catch(() => undefined);
  }, []);

  useEffect(() => {
    cargarResumen();
  }, [cargarResumen]);

  const hecho = (texto: string) => {
    setAviso(texto);
    setError(null);
    cargarResumen();
    window.setTimeout(() => setAviso(null), 4000);
  };
  const fallo = (e: unknown) => setError(e instanceof Error ? e.message : 'No se pudo completar.');

  const pestanas: Array<[Pestana, string, number | undefined]> = [
    ['solicitudes', 'Solicitudes', resumen?.pending],
    ['urgentes', 'Oración urgente', resumen?.urgent],
    ['denuncias', 'Denuncias', resumen?.reports],
    ['hermanos', 'Hermanos', resumen?.active],
    ['codigos', 'Códigos', undefined],
    ['confidenciales', 'Confidenciales', undefined],
  ];

  return (
    <div className={styles.page}>
      <header className={styles.head}>
        <div>
          <h1 className={styles.title}>Hermanos</h1>
          <p className={styles.subtitle}>
            Quiénes entran a la app, la oración urgente y lo que se denuncia. Cada pastor gestiona su
            iglesia; la cuenta principal, todas.
          </p>
        </div>
      </header>

      <nav className={styles.tabs} aria-label="Secciones">
        {pestanas.map(([k, t, n]) => (
          <button
            key={k}
            type="button"
            className={`${styles.tab} ${pestana === k ? styles.tabActive : ''}`}
            onClick={() => setPestana(k)}
            aria-pressed={pestana === k}
          >
            {t}
            {n !== undefined && n > 0 && k !== 'hermanos' && <span className={styles.count}>{n}</span>}
          </button>
        ))}
      </nav>

      {aviso && (
        <p className={styles.ok} role="status">
          {aviso}
        </p>
      )}
      {error && (
        <p className={styles.error} role="alert">
          {error}
        </p>
      )}

      {pestana === 'solicitudes' && <Solicitudes onHecho={hecho} onFallo={fallo} />}
      {pestana === 'urgentes' && <Urgentes onHecho={hecho} onFallo={fallo} />}
      {pestana === 'denuncias' && <Denuncias onHecho={hecho} onFallo={fallo} />}
      {pestana === 'hermanos' && <Lista onHecho={hecho} onFallo={fallo} />}
      {pestana === 'codigos' && (
        <Codigos iglesiasPermitidas={iglesiasPermitidas} onHecho={hecho} onFallo={fallo} />
      )}
      {pestana === 'confidenciales' && <Confidenciales onFallo={fallo} />}
    </div>
  );
}

interface Acciones {
  onHecho: (t: string) => void;
  onFallo: (e: unknown) => void;
}

function useCarga<T>(f: () => Promise<T>, onFallo: (e: unknown) => void) {
  const [datos, setDatos] = useState<T | null>(null);
  const recargar = useCallback(() => {
    f().then(setDatos).catch(onFallo);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);
  useEffect(() => {
    recargar();
  }, [recargar]);
  return [datos, recargar] as const;
}

function Persona({ m }: { m: Pick<AdminMember, 'displayName' | 'photoUrl'> }) {
  const iniciales = m.displayName
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((p) => p[0]?.toUpperCase())
    .join('');
  return m.photoUrl ? (
    // eslint-disable-next-line @next/next/no-img-element
    <img src={m.photoUrl} alt="" className={styles.avatar} />
  ) : (
    <span className={styles.avatar} aria-hidden>
      {iniciales}
    </span>
  );
}

/* ───────────────────────── Solicitudes ───────────────────────── */

function Solicitudes({ onHecho, onFallo }: Acciones) {
  const [l, recargar] = useCarga(() => membersApi.list('PENDING'), onFallo);
  const decidir = async (m: AdminMember, accion: 'approve' | 'reject') => {
    try {
      await membersApi.decide(m.id, accion);
      onHecho(accion === 'approve' ? `${m.displayName} ya puede entrar.` : 'Solicitud rechazada.');
      recargar();
    } catch (e) {
      onFallo(e);
    }
  };
  if (!l) return <p className={styles.muted}>Cargando…</p>;
  if (l.length === 0) return <p className={styles.empty}>No hay solicitudes pendientes.</p>;
  return (
    <ul className={styles.list}>
      {l.map((m) => (
        <li key={m.id} className={styles.row}>
          <Persona m={m} />
          <div className={styles.rowMain}>
            <strong>{m.displayName}</strong>
            <span className={styles.muted}>
              {m.email}
              {m.phone ? ` · ${m.phone}` : ''} · {m.churchName} · pidió entrar el {fecha(m.createdAt)}
            </span>
          </div>
          <div className={styles.actions}>
            <button type="button" className={styles.primaryBtn} onClick={() => decidir(m, 'approve')}>
              Aprobar
            </button>
            <button type="button" className={styles.ghostBtn} onClick={() => decidir(m, 'reject')}>
              Rechazar
            </button>
          </div>
        </li>
      ))}
    </ul>
  );
}

/* ───────────────────────── Urgentes ───────────────────────── */

function Urgentes({ onHecho, onFallo }: Acciones) {
  const [l, recargar] = useCarga(() => membersApi.urgent(), onFallo);
  const decidir = async (p: AdminPost, aprobar: boolean) => {
    try {
      await membersApi.decideUrgent(p.id, aprobar);
      onHecho(aprobar ? 'Marcada como urgente. Se avisó a los hermanos.' : 'Queda como un motivo más.');
      recargar();
    } catch (e) {
      onFallo(e);
    }
  };
  if (!l) return <p className={styles.muted}>Cargando…</p>;
  if (l.length === 0) return <p className={styles.empty}>Nadie está pidiendo urgencia ahora.</p>;
  return (
    <ul className={styles.list}>
      {l.map((p) => (
        <li key={p.id} className={styles.card}>
          <div className={styles.cardHead}>
            <Persona m={{ displayName: p.authorName, photoUrl: p.authorPhoto }} />
            <div>
              <strong>{p.authorName}</strong>
              <div className={styles.muted}>
                {p.churchName} · {fecha(p.createdAt)} ·{' '}
                {p.visibility === 'ASSOCIATION' ? 'toda la asociación' : 'su iglesia'} · {p.prayerCount}{' '}
                orando
              </div>
            </div>
          </div>
          <p className={styles.body}>{p.body}</p>
          <div className={styles.actions}>
            <button type="button" className={styles.dangerFill} onClick={() => decidir(p, true)}>
              Marcar como urgente
            </button>
            <button type="button" className={styles.ghostBtn} onClick={() => decidir(p, false)}>
              Dejarla como un motivo más
            </button>
          </div>
        </li>
      ))}
    </ul>
  );
}

/* ───────────────────────── Denuncias ───────────────────────── */

function Denuncias({ onHecho, onFallo }: Acciones) {
  const [l, recargar] = useCarga(() => membersApi.reports(), onFallo);
  const resolver = async (r: MemberReportRow, accion: 'DISMISS' | 'HIDE' | 'SUSPEND') => {
    if (accion === 'SUSPEND' && !window.confirm('¿Suspender a la persona denunciada? No podrá entrar a la app.')) return;
    try {
      await membersApi.resolveReport(r.id, accion);
      onHecho(
        accion === 'DISMISS' ? 'Denuncia descartada.' : accion === 'HIDE' ? 'Contenido ocultado.' : 'Persona suspendida.',
      );
      recargar();
    } catch (e) {
      onFallo(e);
    }
  };
  if (!l) return <p className={styles.muted}>Cargando…</p>;
  if (l.length === 0) return <p className={styles.empty}>No hay denuncias abiertas.</p>;
  return (
    <ul className={styles.list}>
      {l.map((r) => (
        <li key={r.id} className={styles.card}>
          <div className={styles.muted}>
            {r.reporterName} denunció {r.targetType === 'MEMBER' ? 'a una persona' : r.targetType === 'COMMENT' ? 'un comentario' : r.targetType === 'MESSAGE' ? 'un mensaje' : 'una publicación'}{' '}
            · {MOTIVOS[r.reason] ?? r.reason} · {r.churchName} · {fecha(r.createdAt)}
          </div>
          {r.target?.authorName && (
            <p className={styles.body}>
              <strong>{r.target.authorName}:</strong> {r.target.body ?? ''}
            </p>
          )}
          {r.evidence && <p className={styles.body}>Lo que mostró quien denunció: {r.evidence}</p>}
          {r.details && <p className={styles.muted}>Detalle: {r.details}</p>}
          <div className={styles.actions}>
            {(r.targetType === 'POST' || r.targetType === 'COMMENT') && (
              <button type="button" className={styles.primaryBtn} onClick={() => resolver(r, 'HIDE')}>
                Ocultar
              </button>
            )}
            <button type="button" className={styles.dangerBtn} onClick={() => resolver(r, 'SUSPEND')}>
              Suspender a la persona
            </button>
            <button type="button" className={styles.ghostBtn} onClick={() => resolver(r, 'DISMISS')}>
              Descartar
            </button>
          </div>
        </li>
      ))}
    </ul>
  );
}

/* ───────────────────────── Lista de hermanos ───────────────────────── */

function Lista({ onHecho, onFallo }: Acciones) {
  const [q, setQ] = useState('');
  const [l, setL] = useState<AdminMember[] | null>(null);
  const [temporal, setTemporal] = useState<{ nombre: string; clave: string } | null>(null);

  const cargar = useCallback(
    (texto: string) => {
      membersApi.list(undefined, texto).then(setL).catch(onFallo);
    },
    [onFallo],
  );
  useEffect(() => {
    const t = window.setTimeout(() => cargar(q), 300);
    return () => window.clearTimeout(t);
  }, [q, cargar]);

  const accion = async (m: AdminMember, a: 'suspend' | 'reactivate') => {
    try {
      await membersApi.decide(m.id, a);
      onHecho(a === 'suspend' ? `${m.displayName} quedó suspendido.` : `${m.displayName} puede volver a entrar.`);
      cargar(q);
    } catch (e) {
      onFallo(e);
    }
  };

  const restablecer = async (m: AdminMember) => {
    if (!window.confirm(`¿Darle una contraseña temporal a ${m.displayName}? Se cerrarán sus sesiones.`)) return;
    try {
      const r = await membersApi.resetPassword(m.id);
      setTemporal({ nombre: m.displayName, clave: r.temporaryPassword });
    } catch (e) {
      onFallo(e);
    }
  };

  return (
    <>
      <input
        className={styles.search}
        placeholder="Buscar por nombre o correo"
        value={q}
        onChange={(e) => setQ(e.target.value)}
        aria-label="Buscar hermanos"
      />
      {temporal && (
        <div className={styles.temporal} role="status">
          <p>
            Contraseña temporal para <strong>{temporal.nombre}</strong>:
          </p>
          <code className={styles.code}>{temporal.clave}</code>
          <p className={styles.muted}>
            Entrégasela en persona. Al entrar, la app le pedirá crear una nueva. No se vuelve a mostrar.
          </p>
          <button type="button" className={styles.ghostBtn} onClick={() => setTemporal(null)}>
            Listo
          </button>
        </div>
      )}
      {!l ? (
        <p className={styles.muted}>Cargando…</p>
      ) : l.length === 0 ? (
        <p className={styles.empty}>No hay hermanos con ese nombre.</p>
      ) : (
        <ul className={styles.list}>
          {l.map((m) => (
            <li key={m.id} className={styles.row}>
              <Persona m={m} />
              <div className={styles.rowMain}>
                <strong>{m.displayName}</strong>
                <span className={styles.muted}>
                  {m.email} · {m.churchName} · {ESTADOS[m.status]}
                  {m.lastSeenAt ? ` · visto el ${fecha(m.lastSeenAt)}` : ''}
                </span>
              </div>
              <div className={styles.actions}>
                {m.status === 'ACTIVE' && (
                  <>
                    <button type="button" className={styles.ghostBtn} onClick={() => restablecer(m)}>
                      Contraseña temporal
                    </button>
                    <button type="button" className={styles.dangerBtn} onClick={() => accion(m, 'suspend')}>
                      Suspender
                    </button>
                  </>
                )}
                {(m.status === 'SUSPENDED' || m.status === 'REJECTED') && (
                  <button type="button" className={styles.primaryBtn} onClick={() => accion(m, 'reactivate')}>
                    Reactivar
                  </button>
                )}
              </div>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

/* ───────────────────────── Códigos ───────────────────────── */

function Codigos({
  iglesiasPermitidas,
  onHecho,
  onFallo,
}: Acciones & { iglesiasPermitidas: Array<{ id: string; name: string }> | null }) {
  const [l, recargar] = useCarga(() => membersApi.codes(), onFallo);
  const [iglesias, setIglesias] = useState(iglesiasPermitidas ?? []);
  const [churchId, setChurchId] = useState(iglesiasPermitidas?.[0]?.id ?? '');
  const [label, setLabel] = useState('');
  const [usos, setUsos] = useState(30);
  const [dias, setDias] = useState(14);
  const [nuevo, setNuevo] = useState<string | null>(null);

  useEffect(() => {
    if (iglesiasPermitidas) return;
    // Cuenta principal: todas las iglesias.
    adminFetch('/admin/churches', { credentials: 'include', cache: 'no-store' })
      .then((r) => r.json() as Promise<Array<{ id: string; name: string; isActive: boolean }>>)
      .then((todas) => {
        const activas = todas.filter((c) => c.isActive);
        setIglesias(activas);
        setChurchId((actual) => actual || activas[0]?.id || '');
      })
      .catch(onFallo);
  }, [iglesiasPermitidas, onFallo]);

  const crear = async () => {
    if (!churchId) return;
    try {
      const r = await membersApi.createCode({ churchId, label: label.trim() || undefined, maxUses: usos, expiresInDays: dias });
      setNuevo(r.code);
      setLabel('');
      onHecho('Código creado.');
      recargar();
    } catch (e) {
      onFallo(e);
    }
  };

  const revocar = async (k: JoinCode) => {
    if (!window.confirm('¿Anular este código? Quien no lo haya usado ya no podrá entrar con él.')) return;
    try {
      await membersApi.revokeCode(k.id);
      onHecho('Código anulado.');
      recargar();
    } catch (e) {
      onFallo(e);
    }
  };

  return (
    <>
      <section className={styles.card}>
        <h2 className={styles.h2}>Nuevo código</h2>
        <p className={styles.muted}>
          Quien se registra con el código entra de una vez a la iglesia, sin esperar aprobación.
          Entrégalo en persona (en el culto, por ejemplo) y no lo publiques.
        </p>
        <div className={styles.form}>
          <label>
            Iglesia
            <select value={churchId} onChange={(e) => setChurchId(e.target.value)}>
              {iglesias.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.name}
                </option>
              ))}
            </select>
          </label>
          <label>
            Nota (opcional)
            <input value={label} maxLength={60} placeholder="Ej: Culto del domingo" onChange={(e) => setLabel(e.target.value)} />
          </label>
          <label>
            Cuántas personas
            <input type="number" min={1} max={500} value={usos} onChange={(e) => setUsos(Number(e.target.value))} />
          </label>
          <label>
            Vence en (días)
            <input type="number" min={1} max={90} value={dias} onChange={(e) => setDias(Number(e.target.value))} />
          </label>
        </div>
        <button type="button" className={styles.primaryBtn} onClick={crear} disabled={!churchId}>
          Crear código
        </button>
        {nuevo && (
          <div className={styles.temporal} role="status">
            <p>Código nuevo (cópialo ahora; después solo se verán sus últimos caracteres):</p>
            <code className={styles.code}>{nuevo}</code>
          </div>
        )}
      </section>

      {!l ? (
        <p className={styles.muted}>Cargando…</p>
      ) : l.length === 0 ? (
        <p className={styles.empty}>Todavía no hay códigos.</p>
      ) : (
        <ul className={styles.list}>
          {l.map((k) => (
            <li key={k.id} className={styles.row}>
              <div className={styles.rowMain}>
                <strong>
                  ····-····-·{k.hint.slice(-3)} {k.label && <span className={styles.muted}>· {k.label}</span>}
                </strong>
                <span className={styles.muted}>
                  {k.churchName} · {k.uses} de {k.maxUses} usos · vence el {fecha(k.expiresAt)} ·{' '}
                  {k.revokedAt ? 'anulado' : k.active ? 'activo' : 'ya no sirve'}
                </span>
              </div>
              {k.active && (
                <div className={styles.actions}>
                  <button type="button" className={styles.dangerBtn} onClick={() => revocar(k)}>
                    Anular
                  </button>
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

/* ───────────────────────── Confidenciales ───────────────────────── */

function Confidenciales({ onFallo }: { onFallo: (e: unknown) => void }) {
  const [l] = useCarga(() => membersApi.confidential(), onFallo);
  if (!l) return <p className={styles.muted}>Cargando…</p>;
  if (l.length === 0)
    return <p className={styles.empty}>Nadie ha compartido motivos solo para los pastores.</p>;
  return (
    <ul className={styles.list}>
      {l.map((p) => (
        <li key={p.id} className={styles.card}>
          <div className={styles.cardHead}>
            <Persona m={{ displayName: p.authorName, photoUrl: p.authorPhoto }} />
            <div>
              <strong>{p.authorName}</strong>
              <div className={styles.muted}>
                {p.churchName} · {fecha(p.createdAt)} ·{' '}
                {p.kind === 'UPDATE' ? 'actualización' : p.kind === 'PRAYER' ? 'petición de oración' : 'publicación'}
              </div>
            </div>
          </div>
          <p className={styles.body}>{p.body}</p>
        </li>
      ))}
    </ul>
  );
}
