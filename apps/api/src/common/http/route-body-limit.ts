import type { FastifyInstance } from "fastify";

/**
 * Baja el tope de cuerpo (bodyLimit) de rutas concretas.
 *
 * El tope global de Fastify es 1 MiB. Rutas públicas que sólo reciben unos
 * pocos bytes (el contador de visitas) no tienen por qué aceptar tanto: con
 * esto un cuerpo grande se rechaza (413) antes de leerlo y analizarlo.
 *
 * Debe registrarse antes de que Nest registre las rutas (antes de `listen`).
 */
export function limitarCuerpoDeRutas(
  app: Pick<FastifyInstance, "addHook">,
  topes: Record<string, number>,
): void {
  app.addHook("onRoute", (opciones) => {
    const tope = topes[opciones.url ?? ""];
    if (tope !== undefined) {
      opciones.bodyLimit = Math.min(opciones.bodyLimit ?? tope, tope);
    }
  });
}
