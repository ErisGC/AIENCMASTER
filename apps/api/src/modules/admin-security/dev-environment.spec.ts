import type { Repository } from "typeorm";

import { AdminAccount } from "./admin-account.entity";
import { AdminSecurityIntegrityService } from "./admin-security-integrity.service";
import { AdminDevice } from "./admin_device.entity";
import { opcionesTlsDeBaseDeDatos } from "./database-tls";
import {
  revisarInterruptoresDeDesarrollo,
  verificacionDeDispositivoDesactivada,
} from "./dev-environment";

/*
 * S38: el atajo que aprueba dispositivos sin la principal solo existe en
 * desarrollo local, y la API no arranca si está encendido en otro lado.
 * S51: la conexión a la base verifica el certificado salvo en desarrollo
 * local declarado.
 */

describe("atajo de desarrollo ADMIN_DEVICE_VERIFICATION_DISABLED (S38)", () => {
  const local = { NODE_ENV: "development", DB_HOST: "localhost" };

  it("solo se activa con NODE_ENV de desarrollo y base en localhost", () => {
    const on = { ADMIN_DEVICE_VERIFICATION_DISABLED: "true" };
    expect(verificacionDeDispositivoDesactivada({ ...on, ...local })).toBe(
      true,
    );
    expect(
      verificacionDeDispositivoDesactivada({
        ...on,
        NODE_ENV: "test",
        DATABASE_URL: "postgres://u:p@127.0.0.1:5432/db",
      }),
    ).toBe(true);

    for (const env of [
      { ...on, NODE_ENV: "production", DB_HOST: "localhost" },
      { ...on, DB_HOST: "localhost" }, // NODE_ENV ausente
      { ...on, NODE_ENV: "prod", DB_HOST: "localhost" },
      { ...on, NODE_ENV: "development", DB_HOST: "db" },
      {
        ...on,
        NODE_ENV: "development",
        DATABASE_URL: "postgres://u:p@ep-x.us-east-2.aws.neon.tech/db",
      },
      { NODE_ENV: "development", DB_HOST: "localhost" }, // variable apagada
    ]) {
      expect(verificacionDeDispositivoDesactivada(env)).toBe(false);
    }
  });

  it("encendido fuera de desarrollo local, la API se niega a arrancar", () => {
    const avisador = { warn: jest.fn(), error: jest.fn() };
    expect(() =>
      revisarInterruptoresDeDesarrollo(
        {
          ADMIN_DEVICE_VERIFICATION_DISABLED: "true",
          NODE_ENV: "production",
          DATABASE_URL: "postgres://u:p@ep-x.neon.tech/db",
        },
        avisador,
      ),
    ).toThrow(/no arranca/);
    expect(() =>
      revisarInterruptoresDeDesarrollo(
        { ADMIN_DEVICE_VERIFICATION_DISABLED: "TRUE", DB_HOST: "localhost" },
        avisador,
      ),
    ).toThrow();
  });

  it("en desarrollo local arranca con un aviso visible", () => {
    const avisador = { warn: jest.fn(), error: jest.fn() };
    expect(() =>
      revisarInterruptoresDeDesarrollo(
        { ...local, ADMIN_DEVICE_VERIFICATION_DISABLED: "true" },
        avisador,
      ),
    ).not.toThrow();
    expect(avisador.error).toHaveBeenCalledWith(
      expect.stringContaining("ADMIN_DEVICE_VERIFICATION_DISABLED"),
    );
  });

  it("apagada o ausente no molesta; con otro valor solo avisa", () => {
    const avisador = { warn: jest.fn(), error: jest.fn() };
    revisarInterruptoresDeDesarrollo({ NODE_ENV: "production" }, avisador);
    revisarInterruptoresDeDesarrollo(
      { NODE_ENV: "production", ADMIN_DEVICE_VERIFICATION_DISABLED: "false" },
      avisador,
    );
    expect(avisador.error).not.toHaveBeenCalled();
    expect(avisador.warn).toHaveBeenCalledTimes(1);
  });

  it("el control de integridad al arrancar aplica la regla antes de tocar la base", async () => {
    const original = { ...process.env };
    const accountRepo = { count: jest.fn().mockResolvedValue(1) };
    const deviceRepo = { find: jest.fn().mockResolvedValue([]) };
    const integridad = new AdminSecurityIntegrityService(
      accountRepo as unknown as Repository<AdminAccount>,
      deviceRepo as unknown as Repository<AdminDevice>,
    );
    try {
      process.env.ADMIN_DEVICE_VERIFICATION_DISABLED = "true";
      process.env.NODE_ENV = "production";
      await expect(integridad.onApplicationBootstrap()).rejects.toThrow(
        /ADMIN_DEVICE_VERIFICATION_DISABLED/,
      );
      expect(accountRepo.count).not.toHaveBeenCalled();

      delete process.env.ADMIN_DEVICE_VERIFICATION_DISABLED;
      await expect(
        integridad.onApplicationBootstrap(),
      ).resolves.toBeUndefined();
    } finally {
      process.env = original;
    }
  });
});

describe("TLS de la base de datos (S51)", () => {
  const avisador = { warn: jest.fn() };

  beforeEach(() => avisador.warn.mockClear());

  it("en producción exige verify-full aunque la URL pida menos", () => {
    for (const modo of [
      "",
      "?sslmode=require",
      "?sslmode=no-verify",
      "?sslmode=disable",
    ]) {
      const { url, ssl } = opcionesTlsDeBaseDeDatos(
        `postgres://user:p%40ss@ep-x-pooler.us-east-2.aws.neon.tech/neondb${modo}`,
        { NODE_ENV: "production" },
        avisador,
      );
      const parsed = new URL(url);
      expect(parsed.searchParams.get("sslmode")).toBe("verify-full");
      expect(parsed.password).toBe("p%40ss");
      expect(ssl).toEqual({ rejectUnauthorized: true });
    }
  });

  it("quita los parámetros que cambian el significado de sslmode", () => {
    const { url } = opcionesTlsDeBaseDeDatos(
      "postgres://u:p@db.example.com/db?ssl=true&uselibpqcompat=true&sslmode=require",
      { NODE_ENV: "production" },
      avisador,
    );
    const parsed = new URL(url);
    expect(parsed.searchParams.has("ssl")).toBe(false);
    expect(parsed.searchParams.has("uselibpqcompat")).toBe(false);
  });

  it("DB_SSL_REJECT_UNAUTHORIZED=false se ignora fuera de desarrollo local", () => {
    const { ssl } = opcionesTlsDeBaseDeDatos(
      "postgres://u:p@ep-x.neon.tech/db",
      { NODE_ENV: "development", DB_SSL_REJECT_UNAUTHORIZED: "false" },
      avisador,
    );
    expect(ssl).toEqual({ rejectUnauthorized: true });
    expect(avisador.warn).toHaveBeenCalled();
  });

  it("en desarrollo local se puede apagar TLS o su verificación", () => {
    expect(
      opcionesTlsDeBaseDeDatos(
        "postgres://u:p@localhost:5432/db?sslmode=disable",
        { NODE_ENV: "development" },
        avisador,
      ).ssl,
    ).toBe(false);
    const sinVerificar = opcionesTlsDeBaseDeDatos(
      "postgres://u:p@127.0.0.1:5432/db",
      { NODE_ENV: "test", DB_SSL_REJECT_UNAUTHORIZED: "false" },
      avisador,
    );
    expect(sinVerificar.ssl).toEqual({ rejectUnauthorized: false });
  });
});
