import type { DataSource } from "typeorm";

/** Consulta SQL con el tipo de las filas declarado (db.query devuelve any). */
export function filas<T>(
  db: DataSource,
  sql: string,
  params: unknown[] = [],
): Promise<T[]> {
  return db.query(sql, params);
}
