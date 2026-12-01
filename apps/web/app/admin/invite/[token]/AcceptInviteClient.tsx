'use client';

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';

import {
  acceptInvitation,
  previewInvitation,
  type InvitationPreview,
} from '@/app/lib/admin-invitations';
import { useIsMobileDevice } from '@/app/lib/useIsMobileDevice';
import styles from '../../auth.module.css';
import { problemaContrasena } from '@/app/lib/contrasena';

interface Props {
  token: string;
}

export function AcceptInviteClient({ token }: Props) {
  const router = useRouter();
  const { isMobile, ready: mobileReady } = useIsMobileDevice();
  const [preview, setPreview] = useState<InvitationPreview | null>(null);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [password, setPassword] = useState('');
  const [confirm, setConfirm] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [success, setSuccess] = useState(false);

  // Si el invitado abre el link en un phone, no puede registrar la cuenta
  // desde el web — debe descargar la app. Preservamos el token en query
  // string para que la landing pueda mostrarlo y permitir deep-link.
  useEffect(() => {
    if (!mobileReady || !isMobile) return;
    router.replace(
      `/admin/mobile-required?token=${encodeURIComponent(token)}`,
    );
  }, [mobileReady, isMobile, router, token]);

  useEffect(() => {
    if (!mobileReady) return; // espera detección antes de pedir preview
    if (isMobile) return; // vamos a redirigir, no llamamos al backend
    let mounted = true;
    void previewInvitation(token)
      .then((data) => {
        if (mounted) setPreview(data);
      })
      .catch((err: unknown) => {
        if (!mounted) return;
        setLoadError(
          err instanceof Error
            ? err.message
            : 'No se pudo verificar la invitación.',
        );
      });
    return () => {
      mounted = false;
    };
  }, [token, mobileReady, isMobile]);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (submitting) return;

    const problema = problemaContrasena(password);
    if (problema) {
      setError(problema);
      return;
    }
    if (password !== confirm) {
      setError('Las contraseñas no coinciden.');
      return;
    }

    setSubmitting(true);
    setError(null);

    try {
      await acceptInvitation(token, password);
      setSuccess(true);
      setTimeout(() => router.push('/admin/login'), 1800);
    } catch (err) {
      setError(
        err instanceof Error ? err.message : 'No se pudo aceptar la invitación.',
      );
      setSubmitting(false);
    }
  }

  if (loadError) {
    return (
      <div className={styles.shell}>
        <section className={styles.card}>
          <h1 className={styles.title}>Invitación no válida</h1>
          <p className={styles.subtitle}>{loadError}</p>
          <div className={styles.actions}>
            <Link href="/" className={styles.secondaryBtn}>
              Volver al inicio
            </Link>
          </div>
        </section>
      </div>
    );
  }

  if (!preview) {
    return (
      <div className={styles.shell}>
        <section className={styles.card}>
          <p className={styles.subtitle}>Verificando invitación…</p>
        </section>
      </div>
    );
  }

  if (!preview.valid) {
    const message =
      preview.status === 'ACCEPTED'
        ? 'Esta invitación ya fue aceptada. Inicia sesión normalmente.'
        : preview.status === 'REVOKED'
          ? 'Esta invitación fue revocada por el administrador.'
          : preview.status === 'EXPIRED'
            ? 'Esta invitación ha expirado. Solicita una nueva al administrador.'
            : 'Esta invitación no está disponible.';
    return (
      <div className={styles.shell}>
        <section className={styles.card}>
          <h1 className={styles.title}>Invitación no disponible</h1>
          <p className={styles.subtitle}>{message}</p>
          <div className={styles.actions}>
            <Link href="/admin/login" className={styles.secondaryBtn}>
              Ir a iniciar sesión
            </Link>
          </div>
        </section>
      </div>
    );
  }

  if (success) {
    return (
      <div className={styles.shell}>
        <section className={styles.card}>
          <h1 className={styles.title}>¡Cuenta creada!</h1>
          <p className={styles.subtitle}>
            Tu cuenta ha sido activada correctamente. Te redirigimos al inicio
            de sesión...
          </p>
        </section>
      </div>
    );
  }

  return (
    <div className={styles.shell}>
      <section className={styles.card}>
        <h1 className={styles.title}>
          {preview.targetRole === 'ROOT'
            ? 'Activar cuenta de administrador principal'
            : 'Activar cuenta de administrador'}
        </h1>
        <p className={styles.subtitle}>
          {preview.targetRole === 'ROOT' ? (
            <>
              Has sido invitado/a como{' '}
              <strong>administrador principal (ROOT)</strong> del sistema
              AIENC. Tu cuenta tendrá acceso total: todas las iglesias, todos
              los admins, y podrás a su vez invitar a otras cuentas ROOT.
              Define una contraseña fuerte para activar tu cuenta.
            </>
          ) : (
            <>
              Has sido invitado/a a administrar la iglesia{' '}
              <strong>{preview.churchName ?? 'asignada'}</strong>. Define una
              contraseña para activar tu cuenta.
            </>
          )}
        </p>

        <form className={styles.form} onSubmit={handleSubmit}>
          <div className={styles.field}>
            <label>Usuario</label>
            <span className={styles.hint}>
              Tu usuario fue definido por el administrador. Es el que usarás
              para iniciar sesión.
            </span>
            <input value={preview.username ?? ''} readOnly disabled />
          </div>

          <div className={styles.field}>
            <label>Nombre visible</label>
            <span className={styles.hint}>
              Como apareces en el sistema. Lo verán otros administradores.
            </span>
            <input value={preview.displayName ?? ''} readOnly disabled />
          </div>

          {preview.targetRole !== 'ROOT' && (
            <div className={styles.field}>
              <label>Iglesia asignada</label>
              <span className={styles.hint}>
                Solo podrás generar informes y gestionar contenido de esta
                iglesia.
              </span>
              <input value={preview.churchName ?? ''} readOnly disabled />
            </div>
          )}

          <div className={styles.field}>
            <label>Nueva contraseña</label>
            <span className={styles.hint}>
              Mínimo 10 caracteres, con letras y números (mejor si agregas
              símbolos).
              Memorízala bien — no se puede recuperar sin el administrador.
            </span>
            <input
              type="password"
              value={password}
              minLength={10}
              maxLength={128}
              required
              autoComplete="new-password"
              onChange={(e) => setPassword(e.target.value)}
            />
          </div>

          <div className={styles.field}>
            <label>Confirmar contraseña</label>
            <span className={styles.hint}>Escribe la misma contraseña.</span>
            <input
              type="password"
              value={confirm}
              minLength={10}
              maxLength={128}
              required
              autoComplete="new-password"
              onChange={(e) => setConfirm(e.target.value)}
            />
          </div>

          {error && <p className={styles.error}>{error}</p>}

          <div className={styles.actions}>
            <button
              type="submit"
              className={styles.primaryBtn}
              disabled={submitting}
            >
              {submitting ? 'Activando...' : 'Activar cuenta'}
            </button>
          </div>
        </form>
      </section>
    </div>
  );
}
