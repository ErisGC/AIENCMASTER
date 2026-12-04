'use client';

import { useCallback, useEffect, useState } from 'react';

import { adminFetch } from '@/app/lib/api';
import {
  type AdminMember,
  type AdminPost,
  type EstadoAreaPanel,
  type FuncionArea,
  type MemberInvitation,
  type MemberReportRow,
  type MembersSummary,
  type NewInvitation,
  membersApi,
} from '@/app/lib/admin-members';

import styles from './hermanos.module.css';

type Pestana = 'area' | 'invitaciones' | 'hermanos' | 'urgentes' | 'denuncias' | 'confidenciales';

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

/** Qué se ve de cada función del área, para la tabla de etapas. */
const FUNCIONES: Record<FuncionArea, string> = {
  directorio: 'Perfil básico y directorio voluntario',
  denunciasYBloqueos: 'Denunciar y bloquear',
  muroYOracion: 'Muro de la iglesia y de la Asociación, con peticiones de oración',
  gruposDelChat: 'Grupos y canales del chat',
  mensajesPrivados: 'Mensajes privados entre miembros',
};

export function HermanosClient({
  iglesiasPermitidas,
  puedeInvitar,
  puedeCambiarEtapa,
}: {
  /** null = la cuenta principal: todas las iglesias. */
  iglesiasPermitidas: Array<{ id: string; name: string }> | null;
  /** La Secretaría General (o la cuenta principal) envía las invitaciones. */
  puedeInvitar: boolean;
  /** Solo la cuenta principal, desde su dispositivo principal, cambia la etapa. */
  puedeCambiarEtapa: boolean;
}) {
  const [pestana, setPestana] = useState<Pestana>('area');
  const [resumen, setResumen] = useState<MembersSummary | null>(null);
  const [area, setArea] = useState<EstadoAreaPanel | null>(null);
  const [aviso, setAviso] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  const cargarResumen = useCallback(() => {
    membersApi.summary().then(setResumen).catch(() => undefined);
    membersApi.area().then(setArea).catch(() => undefined);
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

  // Lo de las etapas que la Junta todavía no abrió no se muestra.
  const f = area?.funciones;
  type Fila = [Pestana, string, number | undefined, boolean];
  const todas: Fila[] = [
    ['area', 'Etapa del área', undefined, true],
    ['invitaciones', 'Invitaciones', undefined, puedeInvitar],
    ['hermanos', 'Hermanos', resumen?.active, true],
    ['urgentes', 'Oración urgente', resumen?.urgent, Boolean(f?.muroYOracion)],
    ['denuncias', 'Denuncias', resumen?.reports, Boolean(f?.denunciasYBloqueos)],
    ['confidenciales', 'Confidenciales', undefined, Boolean(f?.muroYOracion)],
  ];
  const pestanas = todas.filter(([, , , ver]) => ver);

  return (
    <div className={styles.page}>
      <header className={styles.head}>
        <div>
          <h1 className={styles.title}>Hermanos</h1>
          <p className={styles.subtitle}>
            El área de miembros se abre por etapas, según lo decida la Junta. Se entra solo por
            invitación personal de la Secretaría General. Cada pastor ve los hermanos de su
            iglesia; la cuenta principal, todos.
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

      {pestana === 'area' && (
        <Area
          estado={area}
          puedeCambiar={puedeCambiarEtapa}
          onCambio={(e) => {
            setArea(e);
            hecho(`El área de miembros quedó en la etapa ${e.etapa}.`);
          }}
          onFallo={fallo}
        />
      )}
      {pestana === 'invitaciones' && puedeInvitar && (
        <Invitaciones iglesiasPermitidas={iglesiasPermitidas} onHecho={hecho} onFallo={fallo} />
      )}
      {pestana === 'hermanos' && <Lista onHecho={hecho} onFallo={fallo} />}
      {pestana === 'urgentes' && <Urgentes onHecho={hecho} onFallo={fallo} />}
      {pestana === 'denuncias' && <Denuncias onHecho={hecho} onFallo={fallo} />}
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

/* ───────────────────────── Etapa del área ───────────────────────── */

function Area({
  estado,
  puedeCambiar,
  onCambio,
  onFallo,
}: {
  estado: EstadoAreaPanel | null;
  puedeCambiar: boolean;
  onCambio: (e: EstadoAreaPanel) => void;
  onFallo: (e: unknown) => void;
}) {
  const [etapa, setEtapa] = useState<number>(estado?.etapa ?? 1);
  const [nota, setNota] = useState('');
  const [guardando, setGuardando] = useState(false);

  useEffect(() => {
    if (estado) setEtapa(estado.etapa);
  }, [estado]);

  if (!estado) return <p className={styles.muted}>Cargando…</p>;

  const guardar = async () => {
    if (etapa === estado.etapa) return;
    const texto =
      etapa > estado.etapa
        ? `¿Abrir el área de miembros hasta la etapa ${etapa}? Los hermanos verán enseguida las funciones nuevas.`
        : `¿Volver a la etapa ${etapa}? Lo de las etapas siguientes deja de funcionar para todos.`;
    if (!window.confirm(texto)) return;
    setGuardando(true);
    try {
      const r = await membersApi.setArea(etapa, nota.trim());
      setNota('');
      onCambio(r);
    } catch (e) {
      onFallo(e);
    } finally {
      setGuardando(false);
    }
  };

  return (
    <>
      <section className={styles.card}>
        <h2 className={styles.h2}>Etapa {estado.etapa} de 4</h2>
        <p className={styles.muted}>
          Cada etapa se abre solo cuando la anterior se usa de verdad y la Junta lo decide. Lo que
          todavía no se abrió no aparece en la app de los hermanos y el servidor no lo deja usar.
          {estado.cambiadaEn && (
            <>
              {' '}
              Último cambio: {fecha(estado.cambiadaEn)}
              {estado.nota ? ` · ${estado.nota}` : ''}.
            </>
          )}
        </p>
        <ul className={styles.list}>
          {estado.etapas.map((e) => (
            <li key={e.etapa} className={styles.row}>
              <div className={styles.rowMain}>
                <strong>
                  {e.etapa}. {e.nombre}{' '}
                  <span className={styles.muted}>
                    · {e.etapa <= estado.etapa ? 'abierta' : 'cerrada'}
                  </span>
                </strong>
                <span className={styles.muted}>
                  {e.funciones.length > 0
                    ? e.funciones.map((k) => FUNCIONES[k]).join(' · ')
                    : e.etapa === 2
                      ? 'Comentarios y reacciones en anuncios y materiales (por construir)'
                      : ''}
                  {e.etapa === 1 &&
                    ' · Materiales, documentos internos, inscripción a eventos y credencial: se agregan cuando la Junta los defina.'}
                </span>
              </div>
            </li>
          ))}
        </ul>
      </section>

      {puedeCambiar ? (
        <section className={styles.card}>
          <h2 className={styles.h2}>Cambiar la etapa</h2>
          <p className={styles.muted}>
            Solo con una decisión de la Junta. Anota el acta o la sesión que la respalda: queda en
            el registro de auditoría.
          </p>
          <div className={styles.form}>
            <label>
              Etapa
              <select value={etapa} onChange={(e) => setEtapa(Number(e.target.value))}>
                {estado.etapas.map((e) => (
                  <option key={e.etapa} value={e.etapa}>
                    {e.etapa}. {e.nombre}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Decisión de la Junta
              <input
                value={nota}
                maxLength={500}
                placeholder="Ej.: Acta 3 de la sesión del 10 de febrero de 2027"
                onChange={(e) => setNota(e.target.value)}
              />
            </label>
          </div>
          <button
            type="button"
            className={styles.primaryBtn}
            onClick={guardar}
            disabled={guardando || etapa === estado.etapa || nota.trim().length < 5}
          >
            Guardar
          </button>
        </section>
      ) : (
        <p className={styles.muted}>
          La etapa la cambia la cuenta principal desde su dispositivo principal, cuando la Junta lo
          decide.
        </p>
      )}
    </>
  );
}

/* ───────────────────────── Invitaciones ───────────────────────── */

const ESTADO_INVITACION: Record<MemberInvitation['estado'], string> = {
  ACTIVA: 'sin usar',
  USADA: 'ya entró',
  VENCIDA: 'vencida',
  REVOCADA: 'anulada',
};

/** El mensaje que la Secretaría envía desde el correo oficial. */
function mensajeDeInvitacion(i: NewInvitation) {
  const hasta = new Date(i.expiresAt).toLocaleDateString('es-CO', {
    day: 'numeric',
    month: 'long',
    year: 'numeric',
  });
  return [
    `Hola, ${i.displayName}.`,
    '',
    `La AIENC te invita al área de miembros, como miembro de ${i.churchName}.`,
    'En la app AIENC elige «Soy hermano» y luego «Tengo una invitación».',
    `Tu código es ${i.code}. Sirve una sola vez, hasta el ${hasta}, y solo con este correo (${i.email}).`,
    '',
    'Al entrar se te pedirá autorizar el tratamiento de tus datos.',
    'El área de miembros no es un canal formal: las solicitudes formales se envían a aienc.iglesias@gmail.com.',
    '',
    'Secretaría General – AIENC',
  ].join('\n');
}

function Invitaciones({
  iglesiasPermitidas,
  onHecho,
  onFallo,
}: Acciones & { iglesiasPermitidas: Array<{ id: string; name: string }> | null }) {
  const [l, recargar] = useCarga(() => membersApi.invitations(), onFallo);
  const [iglesias, setIglesias] = useState(iglesiasPermitidas ?? []);
  const [churchId, setChurchId] = useState(iglesiasPermitidas?.[0]?.id ?? '');
  const [nombre, setNombre] = useState('');
  const [correo, setCorreo] = useState('');
  const [dias, setDias] = useState(14);
  const [nueva, setNueva] = useState<NewInvitation | null>(null);
  const [copiado, setCopiado] = useState(false);

  useEffect(() => {
    // La Secretaría invita a miembros de cualquier iglesia activa.
    adminFetch('/admin/churches', { credentials: 'include', cache: 'no-store' })
      .then((r) => r.json() as Promise<Array<{ id: string; name: string; isActive: boolean }>>)
      .then((todas) => {
        const activas = todas.filter((c) => c.isActive);
        if (activas.length) setIglesias(activas);
        setChurchId((actual) => actual || activas[0]?.id || '');
      })
      .catch(() => undefined);
  }, []);

  const crear = async () => {
    if (!churchId) return;
    try {
      const r = await membersApi.createInvitation({
        churchId,
        displayName: nombre.trim(),
        email: correo.trim(),
        expiresInDays: dias,
      });
      setNueva(r);
      setCopiado(false);
      setNombre('');
      setCorreo('');
      onHecho(`Invitación lista para ${r.displayName}.`);
      recargar();
    } catch (e) {
      onFallo(e);
    }
  };

  const copiar = async () => {
    if (!nueva) return;
    try {
      await navigator.clipboard.writeText(mensajeDeInvitacion(nueva));
      setCopiado(true);
    } catch {
      setCopiado(false);
    }
  };

  const revocar = async (k: MemberInvitation) => {
    if (!window.confirm(`¿Anular la invitación de ${k.displayName}? Ya no podrá entrar con ese código.`))
      return;
    try {
      await membersApi.revokeInvitation(k.id);
      onHecho('Invitación anulada.');
      recargar();
    } catch (e) {
      onFallo(e);
    }
  };

  const listo = churchId && nombre.trim().length >= 2 && /\S+@\S+\.\S+/.test(correo.trim());

  return (
    <>
      <section className={styles.card}>
        <h2 className={styles.h2}>Nueva invitación</h2>
        <p className={styles.muted}>
          Una por persona. La iglesia envía la lista de miembros activos con nombre y correo; la
          Secretaría la contrasta con los informes trimestrales y envía cada invitación desde el
          correo oficial. Solo entran mayores de 18 años.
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
            Nombre completo
            <input value={nombre} maxLength={80} onChange={(e) => setNombre(e.target.value)} />
          </label>
          <label>
            Correo
            <input
              type="email"
              value={correo}
              maxLength={150}
              autoComplete="off"
              onChange={(e) => setCorreo(e.target.value)}
            />
          </label>
          <label>
            Vence en (días)
            <input type="number" min={1} max={30} value={dias} onChange={(e) => setDias(Number(e.target.value))} />
          </label>
        </div>
        <button type="button" className={styles.primaryBtn} onClick={crear} disabled={!listo}>
          Crear invitación
        </button>
        {nueva && (
          <div className={styles.temporal} role="status">
            <p>
              Código para {nueva.displayName} ({nueva.email}). Cópialo ahora: después solo se verán
              sus últimos caracteres.
            </p>
            <code className={styles.code}>{nueva.code}</code>
            <p>Mensaje para enviar desde el correo oficial:</p>
            <pre className={styles.body}>{mensajeDeInvitacion(nueva)}</pre>
            <button type="button" className={styles.ghostBtn} onClick={copiar}>
              {copiado ? 'Mensaje copiado' : 'Copiar mensaje'}
            </button>
          </div>
        )}
      </section>

      {!l ? (
        <p className={styles.muted}>Cargando…</p>
      ) : l.length === 0 ? (
        <p className={styles.empty}>Todavía no hay invitaciones.</p>
      ) : (
        <ul className={styles.list}>
          {l.map((k) => (
            <li key={k.id} className={styles.row}>
              <div className={styles.rowMain}>
                <strong>
                  {k.displayName} <span className={styles.muted}>· {k.email}</span>
                </strong>
                <span className={styles.muted}>
                  {k.churchName} · código ····-·{k.hint.slice(-3)} · vence el {fecha(k.expiresAt)} ·{' '}
                  {ESTADO_INVITACION[k.estado]}
                </span>
              </div>
              {k.estado === 'ACTIVA' && (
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
