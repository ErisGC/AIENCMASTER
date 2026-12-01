import { requireActiveAdminSession } from '@/app/lib/server-admin-session';

import { HermanosClient } from './HermanosClient';

export const dynamic = 'force-dynamic';
export const metadata = { title: 'Hermanos · Panel AIENC' };

/** Aprobar hermanos, códigos, oración urgente y moderación (permiso "Gestionar hermanos"). */
export default async function AdminHermanosPage() {
  const session = await requireActiveAdminSession();
  const esPrincipal = session.account?.role === 'ROOT';
  const iglesias = esPrincipal
    ? null
    : (session.account?.churchAssignments ?? [])
        .filter((a) => a.permissions.includes('MANAGE_MEMBERS'))
        .map((a) => ({ id: a.churchId, name: a.churchName ?? 'Iglesia' }));
  return <HermanosClient iglesiasPermitidas={iglesias} />;
}
