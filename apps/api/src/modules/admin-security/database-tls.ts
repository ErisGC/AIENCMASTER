import { esEntornoDeDesarrollo, esHostLocal } from "./dev-environment";

/*
 * TLS de la conexión a Postgres con verificación del certificado.
 *
 * node-postgres mezcla la URL encima de las opciones del código
 * (Object.assign en connection-parameters.js): lo que diga `sslmode` en
 * DATABASE_URL gana sobre cualquier `ssl` que se pase aparte. Por eso no basta
 * con poner `rejectUnauthorized: true` en el código; hay que normalizar la URL
 * misma a `sslmode=verify-full` (certificado de una CA pública y nombre del
 * host verificados). Neon presenta certificados públicos válidos para su
 * dominio, así que en producción no cambia nada salvo cerrar la puerta a un
 * intermediario.
 *
 * Solo en desarrollo local (NODE_ENV "development"/"test" y host localhost) se
 * puede apagar: `sslmode=disable` en la URL (sin TLS) o
 * DB_SSL_REJECT_UNAUTHORIZED=false (TLS sin verificar, para un Postgres local
 * con certificado propio). Fuera de ese caso esas opciones se ignoran.
 */

type Env = Record<string, string | undefined>;

export type OpcionesTlsDeBaseDeDatos = {
  url: string;
  ssl: false | { rejectUnauthorized: boolean };
};

type Avisador = { warn: (mensaje: string) => void };

const MODOS_INSEGUROS = new Set(["disable", "allow", "prefer", "no-verify"]);

export function opcionesTlsDeBaseDeDatos(
  rawUrl: string,
  env: Env = process.env,
  avisador: Avisador = console,
): OpcionesTlsDeBaseDeDatos {
  let url: URL;
  try {
    url = new URL(rawUrl);
  } catch {
    // Una URL que no se puede leer no se toca: el driver dará su propio error
    // al conectar. Se pide verificación igual.
    return { url: rawUrl, ssl: { rejectUnauthorized: true } };
  }

  const desarrolloLocal =
    esEntornoDeDesarrollo(env) && esHostLocal(url.hostname);
  const modoPedido = url.searchParams.get("sslmode")?.trim().toLowerCase();
  const sinVerificarPedido =
    env.DB_SSL_REJECT_UNAUTHORIZED?.trim().toLowerCase() === "false";

  if (desarrolloLocal) {
    if (modoPedido === "disable") {
      return { url: rawUrl, ssl: false };
    }
    if (sinVerificarPedido) {
      url.searchParams.delete("uselibpqcompat");
      url.searchParams.delete("ssl");
      url.searchParams.set("sslmode", "no-verify");
      return { url: url.toString(), ssl: { rejectUnauthorized: false } };
    }
  } else {
    if (modoPedido && MODOS_INSEGUROS.has(modoPedido)) {
      avisador.warn(
        `[TypeORM] sslmode=${modoPedido} en DATABASE_URL se ignora fuera de desarrollo local: se usa verify-full.`,
      );
    }
    if (sinVerificarPedido) {
      avisador.warn(
        "[TypeORM] DB_SSL_REJECT_UNAUTHORIZED=false se ignora fuera de desarrollo local: el certificado se verifica.",
      );
    }
  }

  // `ssl=` y `uselibpqcompat=` cambian el significado de sslmode; se quitan
  // para que la verificación no dependa de cómo venga escrita la URL.
  url.searchParams.delete("uselibpqcompat");
  url.searchParams.delete("ssl");
  url.searchParams.set("sslmode", "verify-full");
  return { url: url.toString(), ssl: { rejectUnauthorized: true } };
}
