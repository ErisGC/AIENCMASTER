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

/**
 * ¿Es una violación de unicidad de Postgres (23505)? Pasa cuando dos
 * reintentos con el mismo id del teléfono llegan a la vez: los dos pasan la
 * revisión previa y el segundo INSERT choca con la llave primaria.
 */
export function esDuplicado(e: unknown): boolean {
  if (!e || typeof e !== "object") return false;
  const x = e as { code?: unknown; driverError?: { code?: unknown } };
  return x.code === "23505" || x.driverError?.code === "23505";
}

/** Lo mismo, dentro de una transacción. */
export async function filasEn<T>(
  m: EntityManager,
  sql: string,
  params: unknown[] = [],
): Promise<T[]> {
  return soloFilas<T>(await m.query(sql, params));
}
