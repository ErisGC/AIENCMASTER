/**
 * En qué proxies confía la API para saber la IP real de quien llama.
 *
 * En Railway todo el tráfico público entra por su proxy de borde, que agrega
 * la IP del cliente al final de X-Forwarded-For; la API no se puede alcanzar
 * por fuera de él. Por eso se confía en exactamente un salto: la IP del
 * cliente es la última entrada que puso ese proxy, y lo que el cliente haya
 * escrito antes en la cabecera se ignora.
 *
 * Antes se pasaba `trustProxy: 1`. Fastify 5.12.5 en adelante trata un número
 * como "no confiar en nadie" (para no aceptar saltos sin validar el par), y
 * entonces todos los visitantes compartirían la IP del proxy: los límites por
 * IP se volverían uno solo para toda la plataforma. Esta función conserva el
 * comportamiento de un salto de forma explícita.
 */
export function confiarEnUnProxy(_direccion: string, salto: number): boolean {
  return salto === 0;
}
