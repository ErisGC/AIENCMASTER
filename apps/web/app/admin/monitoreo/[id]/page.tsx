import { requireRootSecuritySession } from '@/app/lib/server-admin-session';

import { DetalleClient } from './DetalleClient';

export const metadata = { title: 'Monitoreo de una cuenta · Panel AIENC' };

/** Solo la cuenta principal, desde un dispositivo principal. */
export default async function AdminMonitoreoCuentaPage({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  await requireRootSecuritySession();
  const { id } = await params;
  return <DetalleClient id={id} />;
}
