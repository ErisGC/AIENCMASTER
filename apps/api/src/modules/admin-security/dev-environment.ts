/*
 * Interruptores de desarrollo que nunca deben poder activarse en producción.
 *
 * La regla es "fallar cerrado": un atajo de desarrollo solo funciona cuando
 * TODO indica un equipo local (NODE_ENV explícitamente "development" o
 * "test" Y una base de datos en esta misma máquina). Un NODE_ENV ausente,
 * mal escrito ("prod", "staging") o una base remota lo dejan apagado, y si
 * además la variable está encendida, la API se niega a arrancar.
 */

type Env = Record<string, string | undefined>;

const HOSTS_LOCALES = new Set(["localhost", "127.0.0.1", "::1", "[::1]"]);

export function esHostLocal(host: string | null | undefined) {
  if (!host) return false;
  return HOSTS_LOCALES.has(host.trim().toLowerCase());
}

/** NODE_ENV explícitamente de desarrollo o pruebas (nunca por omisión). */
export function esEntornoDeDesarrollo(env: Env = process.env) {
  const nodeEnv = env.NODE_ENV?.trim();
  return nodeEnv === "development" || nodeEnv === "test";
}

/** La base de datos configurada está en esta misma máquina. */
export function baseDeDatosLocal(env: Env = process.env) {
  const url = env.DATABASE_URL?.trim();
  if (url) {
    try {
      return esHostLocal(new URL(url).hostname);
    } catch {
      return false;
    }
  }
  return esHostLocal(env.DB_HOST);
}

/** Desarrollo local de verdad: las dos condiciones a la vez. */
export function esDesarrolloLocal(env: Env = process.env) {
  return esEntornoDeDesarrollo(env) && baseDeDatosLocal(env);
}

function valorDelInterruptor(env: Env) {
  return env.ADMIN_DEVICE_VERIFICATION_DISABLED?.trim().toLowerCase();
}

/**
 * ¿Se aprueban los dispositivos sin pasar por la principal? Solo con la
 * variable en "true" y en desarrollo local.
 */
export function verificacionDeDispositivoDesactivada(env: Env = process.env) {
  return valorDelInterruptor(env) === "true" && esDesarrolloLocal(env);
}

type Avisador = {
  warn: (mensaje: string) => void;
  error: (mensaje: string) => void;
};

/**
 * Revisión al arrancar. Lanza (y con eso la API no arranca) si el atajo está
 * pedido fuera de un desarrollo local; avisa fuerte si está activo en local.
 */
export function revisarInterruptoresDeDesarrollo(
  env: Env = process.env,
  avisador: Avisador = console,
) {
  const valor = valorDelInterruptor(env);
  if (valor === undefined || valor === "") return;

  if (valor === "true") {
    if (!esDesarrolloLocal(env)) {
      throw new Error(
        "ADMIN_DEVICE_VERIFICATION_DISABLED=true solo se admite en desarrollo local " +
          '(NODE_ENV "development" o "test" y base de datos en localhost). ' +
          "La API no arranca así: quita esa variable del servicio.",
      );
    }
    avisador.error(
      "**************************************************************\n" +
        "* ADMIN_DEVICE_VERIFICATION_DISABLED=true: cualquier ingreso con\n" +
        "* contraseña correcta aprueba su dispositivo SIN la principal.\n" +
        "* Solo para desarrollo local. Nunca en un servidor.\n" +
        "**************************************************************",
    );
    return;
  }

  avisador.warn(
    `ADMIN_DEVICE_VERIFICATION_DISABLED="${valor}" no tiene efecto. Quítala de las variables del servicio.`,
  );
}
