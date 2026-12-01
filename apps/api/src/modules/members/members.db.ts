import type { DataSource, EntityManager } from "typeorm";

/**
 * TypeORM devuelve [filas, cantidad] en UPDATE/DELETE con RETURNING y solo
 * las filas en lo demás: aquí siempre salen las filas.
 */
function soloFilas<T>(r: unknown): T[] {
  if (
    Array.isArray(r) &&
    r.length === 2 &&
    Array.isArray(r[0]) &&
    typeof r[1] === "number"
  ) {
    return r[0] as T[];
  }
  return r as T[];
}

/** Consulta SQL con el tipo de las filas declarado (db.query devuelve any). */
export async function filas<T>(
  db: DataSource,
  sql: string,
  params: unknown[] = [],
): Promise<T[]> {
  return soloFilas<T>(await db.query(sql, params));
}

/** Lo mismo, dentro de una transacción. */
export async function filasEn<T>(
  m: EntityManager,
  sql: string,
  params: unknown[] = [],
): Promise<T[]> {
  return soloFilas<T>(await m.query(sql, params));
}
