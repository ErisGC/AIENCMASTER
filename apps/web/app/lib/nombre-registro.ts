/**
 * Nombres de iglesias y de directivos como en el registro del Ministerio del
 * Interior: mayúscula sostenida y sin tildes; la eñe se conserva. La API los
 * guarda así de todos modos; aquí se aplica al salir del campo para que quien
 * escribe vea desde ya cómo quedará.
 */
export function nombreDeRegistro(texto: string): string {
  return texto
    .replace(/ñ/g, '\u0000')
    .replace(/Ñ/g, '\u0001')
    .normalize('NFD')
    .replace(/\p{M}/gu, '')
    .replace(/\u0000|\u0001/g, 'Ñ')
    .toLocaleUpperCase('es-CO')
    .replace(/\s+/g, ' ')
    .trim();
}

export const AYUDA_NOMBRE_REGISTRO =
  'Como en el registro del Ministerio del Interior: en mayúscula sostenida y sin tildes.';
