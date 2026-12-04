/**
 * Nombres de iglesias y de directivos tal como van en el registro del
 * Ministerio del Interior: en mayúscula sostenida y sin tildes
 * («IGLESIA CRISTIANA EL SHADDAI DE VALLEDUPAR»). La eñe no es una tilde y
 * se conserva. También se quitan los espacios de más.
 */
export function nombreDeRegistro(texto: string): string {
  return texto
    .replace(/ñ/g, "\u0000")
    .replace(/Ñ/g, "\u0001")
    .normalize("NFD")
    .replace(/\p{M}/gu, "")
    .replace(/\u0000|\u0001/g, "Ñ")
    .toLocaleUpperCase("es-CO")
    .replace(/\s+/g, " ")
    .trim();
}

/** Para `@Transform`: convierte solo si llega texto. */
export function aNombreDeRegistro({ value }: { value: unknown }): unknown {
  return typeof value === "string" ? nombreDeRegistro(value) : value;
}
