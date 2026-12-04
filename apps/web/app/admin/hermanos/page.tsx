import { requireActiveAdminSession } from '@/app/lib/server-admin-session';

import { HermanosClient } from './HermanosClient';

export const dynamic = 'force-dynamic';
export const metadata = { title: 'Hermanos · Panel AIENC' };

/**
 * Área de miembros: la etapa vigente, las invitaciones personales (solo la
 * Secretaría General), los hermanos de cada iglesia y la moderación.
 */
export default async function AdminHermanosPage() {
  const session = await requireActiveAdminSession();
  const esPrincipal = session.account?.role === 'ROOT';
  const dispositivoPrincipal =
    session.device?.principal ?? session.device?.roleScope === 'ROOT_DEVICE';
  const iglesias = esPrincipal
    ? null
    : (session.account?.churchAssignments ?? [])
        .filter((a) => a.permissions.includes('MANAGE_MEMBERS'))
        .map((a) => ({ id: a.churchId, name: a.churchName ?? 'Iglesia' }));
  const puedeInvitar =
    esPrincipal || (session.account?.globalPermissions ?? []).includes('INVITE_MEMBERS');
  return (
    <HermanosClient
      iglesiasPermitidas={iglesias}
      puedeInvitar={puedeInvitar}
      puedeCambiarEtapa={esPrincipal && Boolean(dispositivoPrincipal)}
    />
  );
}
