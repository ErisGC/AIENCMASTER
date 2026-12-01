/**
 * Misma regla que la API para las contraseñas nuevas: al menos 10
 * caracteres, con letras y números. Devuelve el problema o null.
 */
export const CONTRASENA_MIN = 10;

export const REGLA_CONTRASENA = `Mínimo ${CONTRASENA_MIN} caracteres, con letras y números.`;

export function problemaContrasena(p: string): string | null {
  if (p.length < CONTRASENA_MIN) return `La contraseña debe tener al menos ${CONTRASENA_MIN} caracteres.`;
  if (p.length > 128) return 'La contraseña no puede pasar de 128 caracteres.';
  if (!/\p{L}/u.test(p)) return 'La contraseña debe tener letras.';
  if (!/\d/.test(p)) return 'La contraseña debe tener al menos un número.';
  return null;
}
