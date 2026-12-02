import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  HttpException,
  NotFoundException,
  UnauthorizedException,
} from "@nestjs/common";
import type { FastifyReply } from "fastify";
import type { DataSource, FindOperator, Repository } from "typeorm";

import { AdminAccessRequest } from "./admin-access-request.entity";
import { AdminAccount } from "./admin-account.entity";
import { AdminActionLog } from "./admin-action-log.entity";
import type { AdminAuditService } from "./admin-audit.service";
import { AdminAuthService, demoraProgresivaMs } from "./admin-auth.service";
import { AdminRateLimitService } from "./admin-rate-limit.service";
import { DEVICE_KEY_REQUIRED_CODE } from "./admin-security.constants";
import type { AdminRequest } from "./admin-security.types";
import type { AdminSessionService } from "./admin-session.service";
import { AdminDevice } from "./admin_device.entity";
import { AdminAccessRequestStatus } from "./enums/admin-access-request-status.enum";
import { AdminDeviceScope } from "./enums/admin-device-scope.enum";
import { AdminDeviceStatus } from "./enums/admin-device-status.enum";
import { AdminRole } from "./enums/admin-role.enum";
import {
  isPrincipalDevice,
  NOTA_NUMERO_EQUIVOCADO,
} from "./linked-devices.rules";

/*
 * Regresiones de seguridad del ingreso administrativo. Cada bloque prueba que
 * el ataque descrito ya no funciona y que el camino normal sigue igual.
 */

const envOriginal = { ...process.env };

type Fila = Record<string, unknown>;

function repo() {
  return {
    findOne: jest.fn(),
    find: jest.fn().mockResolvedValue([]),
    save: jest.fn((v: unknown) => Promise.resolve(v)),
    create: jest.fn((v: unknown) => ({ ...(v as object) })),
    count: jest.fn().mockResolvedValue(0),
    exists: jest.fn().mockResolvedValue(false),
    createQueryBuilder: jest.fn(),
  };
}

function valorDe(op: unknown): unknown {
  return (op as FindOperator<unknown>)?.value ?? op;
}

/** El filtro MoreThan(fecha) de TypeORM, evaluado sobre una fila. */
function despuesDe(campo: unknown, op: unknown) {
  const limite = valorDe(op) as Date;
  return campo instanceof Date && campo.getTime() > limite.getTime();
}

describe("AdminAuthService — endurecimiento del ingreso", () => {
  let accountRepo: ReturnType<typeof repo>;
  let deviceRepo: ReturnType<typeof repo>;
  let requestRepo: ReturnType<typeof repo>;
  let rateLimit: AdminRateLimitService;
  let session: Record<string, jest.Mock | number>;
  let audit: { log: jest.Mock; logThrottled: jest.Mock };
  let service: AdminAuthService;
  let esperar: jest.SpyInstance;
  let transaccion: jest.Mock;

  // Estado simulado de la base para los límites por cuenta.
  let solicitudes: Fila[];
  let dispositivos: Fila[];

  const reply = () =>
    ({
      header: jest.fn(),
      setCookie: jest.fn(),
      clearCookie: jest.fn(),
    }) as unknown as FastifyReply;

  const peticion = (ip = "203.0.113.5", origin?: string, cookies = {}) =>
    ({
      ip,
      headers: origin ? { origin } : {},
      cookies,
    }) as unknown as AdminRequest;

  const cuenta = (extra: Partial<AdminAccount> = {}) =>
    ({
      id: "admin-1",
      username: "pastor",
      passwordHash: "hash-real",
      displayName: "Pastor",
      role: AdminRole.ADMIN,
      isActive: true,
      tokenVersion: 4,
      credentialsResetAt: null,
      ...extra,
    }) as unknown as AdminAccount;

  const datosLogin = (deviceId = "device-1", password = "clave-correcta") => ({
    username: "pastor",
    password,
    deviceId,
    deviceName: "Chrome en Windows",
    platform: "Windows",
    browser: "Chrome",
  });

  function construir() {
    service = new AdminAuthService(
      accountRepo as unknown as Repository<AdminAccount>,
      deviceRepo as unknown as Repository<AdminDevice>,
      requestRepo as unknown as Repository<AdminAccessRequest>,
      { transaction: transaccion } as unknown as DataSource,
      rateLimit,
      session as unknown as AdminSessionService,
      audit as unknown as AdminAuditService,
    );
  }

  beforeEach(() => {
    process.env = { ...envOriginal, NODE_ENV: "test" };
    delete process.env.ADMIN_DEVICE_VERIFICATION_DISABLED;
    delete process.env.ADMIN_DEVICE_KEY_STRICT;
    process.env.MOBILE_APP_ORIGIN = "aiencadmin://app";
    process.env.ADMIN_ROOT_RECOVERY_SECRET =
      "secreto-de-recuperacion-largo-123456";
    process.env.ADMIN_BOOTSTRAP_SECRET = "secreto-de-arranque-largo-1234567890";

    solicitudes = [];
    dispositivos = [];
    accountRepo = repo();
    deviceRepo = repo();
    requestRepo = repo();
    rateLimit = new AdminRateLimitService();
    audit = { log: jest.fn(), logThrottled: jest.fn() };
    session = {
      accessRequestRetryCooldownSeconds: 3600,
      appAccessRequestTtlSeconds: 300,
      getRequestIp: jest.fn((req: AdminRequest) => req.ip ?? null),
      getRequestUserAgent: jest.fn(() => "jest"),
      verifyPassword: jest.fn((p: string) =>
        Promise.resolve(p === "clave-correcta"),
      ),
      verifyPasswordAgainstDummy: jest.fn().mockResolvedValue(false),
      hashPassword: jest.fn((p: string) => Promise.resolve(`hash:${p}`)),
      checkDeviceKey: jest.fn().mockReturnValue("ok"),
      matchesTrustedDevice: jest.fn().mockReturnValue(false),
      issueActiveSession: jest.fn(),
      issuePendingSession: jest.fn(),
      issueRejectedSession: jest.fn(),
      issueRevokedSession: jest.fn(),
      clearAuthCookies: jest.fn(),
      readSession: jest.fn(),
      writeActiveSessionCookies: jest.fn(),
      prepareDeviceCredentials: jest.fn().mockResolvedValue({
        trustedToken: "t",
        deviceKey: "k",
      }),
      getBootstrapAvailability: jest.fn().mockResolvedValue(false),
      getRootRecoveryAvailability: jest.fn().mockResolvedValue(true),
      isPendingRequestExpired: jest.fn().mockReturnValue(false),
      isRetryBlockedByRevocation: jest.fn().mockReturnValue(false),
      isRetryBlockedByRequest: jest.fn().mockReturnValue(false),
      serializeAccount: jest.fn((a: AdminAccount) => ({ id: a.id })),
      serializeDevice: jest.fn((d: AdminDevice) => ({ id: d.id })),
    };

    // La base simulada: los límites por cuenta consultan estas listas.
    requestRepo.findOne.mockImplementation(({ where }: { where: Fila }) => {
      if (
        where.status === AdminAccessRequestStatus.REJECTED &&
        where.resolvedAt
      ) {
        return Promise.resolve(
          solicitudes.find(
            (r) =>
              r.adminAccountId === where.adminAccountId &&
              r.status === AdminAccessRequestStatus.REJECTED &&
              despuesDe(r.resolvedAt, where.resolvedAt),
          ) ?? null,
        );
      }
      return Promise.resolve(null);
    });
    requestRepo.count.mockImplementation(({ where }: { where: Fila }) =>
      Promise.resolve(
        solicitudes.filter(
          (r) =>
            r.adminAccountId === where.adminAccountId &&
            (!where.status || r.status === where.status) &&
            (!where.notes || r.notes === where.notes) &&
            (!where.resolvedAt || despuesDe(r.resolvedAt, where.resolvedAt)) &&
            (!where.requestedAt || despuesDe(r.requestedAt, where.requestedAt)),
        ).length,
      ),
    );
    requestRepo.find.mockImplementation(({ where }: { where: Fila }) =>
      Promise.resolve(
        solicitudes.filter(
          (r) =>
            r.adminAccountId === where.adminAccountId &&
            r.status === where.status,
        ),
      ),
    );
    requestRepo.save.mockImplementation((v: unknown) =>
      Promise.resolve({
        id: "solicitud-nueva",
        requestedAt: new Date(),
        ...(v as Fila),
      }),
    );
    deviceRepo.findOne.mockImplementation(({ where }: { where: Fila }) => {
      if (where.revokedAt) {
        return Promise.resolve(
          dispositivos.find(
            (d) =>
              d.adminAccountId === where.adminAccountId &&
              d.status === AdminDeviceStatus.REVOKED &&
              despuesDe(d.revokedAt, where.revokedAt),
          ) ?? null,
        );
      }
      return Promise.resolve(
        dispositivos.find((d) => d.deviceId === where.deviceId) ?? null,
      );
    });
    deviceRepo.save.mockImplementation((v: unknown) =>
      Promise.resolve({
        id: ((v as Fila).id as string) ?? "fila-nueva",
        ...(v as Fila),
      }),
    );

    transaccion = jest.fn((_nivel: unknown, trabajo: (m: unknown) => unknown) =>
      trabajo({
        getRepository: (e: unknown) => {
          if (e === AdminAccount) return accountRepo;
          if (e === AdminDevice) return deviceRepo;
          if (e === AdminAccessRequest) return requestRepo;
          if (e === AdminActionLog) return repo();
          throw new Error("Repositorio inesperado");
        },
      }),
    );

    construir();
    esperar = jest
      .spyOn(
        AdminAuthService.prototype as unknown as {
          esperar: (ms: number) => Promise<void>;
        },
        "esperar",
      )
      .mockResolvedValue(undefined);
  });

  afterEach(() => {
    esperar.mockRestore();
  });

  afterAll(() => {
    process.env = envOriginal;
  });

  /* ── S16 / S40: bloqueos que no dejan afuera al dueño ─────────────────── */

  describe("límites de intentos (S16) y usuarios inexistentes (S40)", () => {
    it("un atacante que falla desde su IP no deja afuera al dueño que entra desde otra", async () => {
      accountRepo.findOne.mockResolvedValue(cuenta());
      dispositivos.push({
        id: "fila-1",
        deviceId: "device-dueño",
        adminAccountId: "admin-1",
        status: AdminDeviceStatus.APPROVED,
        clientKind: "WEB",
      });

      // El atacante agota su cupo de usuario+IP.
      for (let i = 0; i < 5; i++) {
        await expect(
          service.login(
            datosLogin("x", "mala"),
            peticion("198.51.100.7"),
            reply(),
          ),
        ).rejects.toBeInstanceOf(UnauthorizedException);
      }
      await expect(
        service.login(
          datosLogin("x", "mala"),
          peticion("198.51.100.7"),
          reply(),
        ),
      ).rejects.toMatchObject({ status: 429 });

      // El dueño, con su contraseña, desde su IP: entra.
      const res = await service.login(
        datosLogin("device-dueño"),
        peticion("203.0.113.5"),
        reply(),
      );
      expect(res.status).toBe("ACTIVE");
    });

    it("muchos fallos sobre un usuario solo demoran las respuestas fallidas, nunca la contraseña correcta", async () => {
      accountRepo.findOne.mockResolvedValue(cuenta());
      dispositivos.push({
        id: "fila-1",
        deviceId: "device-dueño",
        adminAccountId: "admin-1",
        status: AdminDeviceStatus.APPROVED,
        clientKind: "WEB",
      });

      // Ataque repartido en IPs distintas (cada una con un solo intento).
      for (let i = 0; i < 8; i++) {
        await expect(
          service.login(
            datosLogin("x", "mala"),
            peticion(`198.51.100.${i}`),
            reply(),
          ),
        ).rejects.toBeInstanceOf(UnauthorizedException);
      }
      const demoras = esperar.mock.calls.map(([ms]) => ms as number);
      expect(demoras).toEqual([250, 500, 1000]);

      esperar.mockClear();
      const res = await service.login(
        datosLogin("device-dueño"),
        peticion(),
        reply(),
      );
      expect(res.status).toBe("ACTIVE");
      expect(esperar).not.toHaveBeenCalled();
    });

    it("la demora progresiva crece y tiene techo", () => {
      expect(demoraProgresivaMs(5)).toBe(0);
      expect(demoraProgresivaMs(6)).toBe(250);
      expect(demoraProgresivaMs(9)).toBe(2000);
      expect(demoraProgresivaMs(40)).toBe(8000);
    });

    it("un usuario que no existe gasta el mismo bcrypt y responde igual", async () => {
      accountRepo.findOne.mockResolvedValue(null);
      await expect(
        service.login(datosLogin("x", "lo-que-sea"), peticion(), reply()),
      ).rejects.toThrow("Credenciales inválidas");
      expect(session.verifyPasswordAgainstDummy).toHaveBeenCalledWith(
        "lo-que-sea",
      );
      // Registro agrupado por IP, no una fila por intento.
      expect(audit.logThrottled).toHaveBeenCalledWith(
        "LOGIN_FAILED_UNKNOWN:203.0.113.5",
        expect.objectContaining({ actionType: "LOGIN_FAILED" }),
      );
      expect(audit.log).not.toHaveBeenCalled();
    });
  });

  /* ── S14: el deviceId solo es una etiqueta ────────────────────────────── */

  describe("llave del dispositivo (S14)", () => {
    beforeEach(() => {
      accountRepo.findOne.mockResolvedValue(cuenta());
      dispositivos.push({
        id: "fila-victima",
        deviceId: "device-victima",
        adminAccountId: "admin-1",
        status: AdminDeviceStatus.APPROVED,
        roleScope: AdminDeviceScope.ROOT_DEVICE,
        clientKind: "WEB",
        deviceKeyHash: "hash-de-la-llave",
        trustedTokenHash: "confianza",
      });
    });

    it("contraseña + deviceId aprobado sin su llave: 409, sin sesión y sin tocar el dispositivo de la víctima", async () => {
      (session.checkDeviceKey as jest.Mock).mockReturnValue("missing");

      const error = (await service
        .login(datosLogin("device-victima"), peticion(), reply())
        .catch((e: unknown) => e)) as ConflictException;

      expect(error).toBeInstanceOf(ConflictException);
      expect(error.getResponse()).toMatchObject({
        code: DEVICE_KEY_REQUIRED_CODE,
      });
      // La web y la app publicadas reintentan con una identidad nueva al ver
      // "otra cuenta": el camino normal de un equipo nuevo.
      expect(
        String((error.getResponse() as { message: string }).message),
      ).toContain("otra cuenta");
      expect(session.issueActiveSession).not.toHaveBeenCalled();
      expect(session.issuePendingSession).not.toHaveBeenCalled();
      expect(deviceRepo.save).not.toHaveBeenCalled();
      expect(requestRepo.save).not.toHaveBeenCalled();
    });

    it("el mismo navegador, con su llave, entra solo con la contraseña", async () => {
      const res = await service.login(
        datosLogin("device-victima"),
        peticion(),
        reply(),
      );
      expect(res.status).toBe("ACTIVE");
      expect(session.issueActiveSession).toHaveBeenCalled();
    });

    it("un dispositivo de antes de la llave entra una vez y queda auditado", async () => {
      (session.checkDeviceKey as jest.Mock).mockReturnValue("legacy");
      const res = await service.login(
        datosLogin("device-victima"),
        peticion(),
        reply(),
      );
      expect(res.status).toBe("ACTIVE");
      expect(audit.log).toHaveBeenCalledWith(
        expect.objectContaining({ actionType: "DEVICE_KEY_LEGACY_ACCEPTED" }),
      );
    });

    it("en modo estricto, uno de antes de la llave solo entra con su sesión vigente", async () => {
      process.env.ADMIN_DEVICE_KEY_STRICT = "true";
      (session.checkDeviceKey as jest.Mock).mockReturnValue("legacy");
      await expect(
        service.login(datosLogin("device-victima"), peticion(), reply()),
      ).rejects.toBeInstanceOf(ConflictException);

      (session.matchesTrustedDevice as jest.Mock).mockReturnValue(true);
      const res = await service.login(
        datosLogin("device-victima"),
        peticion(),
        reply(),
      );
      expect(res.status).toBe("ACTIVE");
    });

    it("la app del teléfono sigue entrando sin llave (su versión actual borra sus cookies al salir)", async () => {
      dispositivos[0].clientKind = "APP";
      (session.checkDeviceKey as jest.Mock).mockReturnValue("missing");
      const res = await service.login(
        datosLogin("device-victima"),
        peticion("203.0.113.5", "aiencadmin://app"),
        reply(),
      );
      expect(res.status).toBe("ACTIVE");
    });
  });

  /* ── S02: el tipo APP no se gana con una cabecera ─────────────────────── */

  describe("tipo de cliente (S02)", () => {
    beforeEach(() => {
      accountRepo.findOne.mockResolvedValue(cuenta({ role: AdminRole.ROOT }));
    });

    it("un navegador aprobado que manda el Origin de la app sigue siendo WEB (ni llave ni principal)", async () => {
      const navegador = {
        id: "fila-web",
        deviceId: "device-oficina",
        adminAccountId: "admin-1",
        status: AdminDeviceStatus.APPROVED,
        roleScope: AdminDeviceScope.APPROVED_DEVICE,
        clientKind: "WEB",
        approvedVia: "PANEL",
        pausedAt: null,
      };
      dispositivos.push(navegador);

      const res = await service.login(
        datosLogin("device-oficina"),
        peticion("203.0.113.5", "aiencadmin://app"),
        reply(),
      );

      expect(res.status).toBe("ACTIVE");
      expect(navegador.clientKind).toBe("WEB");
      expect(deviceRepo.save).toHaveBeenCalledWith(
        expect.objectContaining({ clientKind: "WEB" }),
      );
      expect(
        isPrincipalDevice(
          { role: AdminRole.ROOT },
          navegador as unknown as AdminDevice,
        ),
      ).toBe(false);
    });

    it("un navegador que cerró sesión y vuelve a pedir ingreso con el Origin de la app queda WEB", async () => {
      dispositivos.push({
        id: "fila-web",
        deviceId: "device-oficina",
        adminAccountId: "admin-1",
        status: AdminDeviceStatus.SIGNED_OUT,
        clientKind: "WEB",
      });

      const res = await service.login(
        datosLogin("device-oficina"),
        peticion("203.0.113.5", "aiencadmin://app"),
        reply(),
      );

      expect(res.status).toBe("PENDING");
      expect(deviceRepo.save).toHaveBeenCalledWith(
        expect.objectContaining({
          deviceId: "device-oficina",
          status: AdminDeviceStatus.PENDING,
          clientKind: "WEB",
        }),
      );
    });

    it("la app de verdad, en su primer ingreso, se registra como APP y la aprueba la principal", async () => {
      const res = await service.login(
        datosLogin("telefono-nuevo"),
        peticion("203.0.113.5", "aiencadmin://app"),
        reply(),
      );
      expect(res.status).toBe("PENDING");
      expect(deviceRepo.save).toHaveBeenCalledWith(
        expect.objectContaining({ clientKind: "APP" }),
      );
      expect(requestRepo.save).toHaveBeenCalledWith(
        expect.objectContaining({ approvalChannel: "PANEL" }),
      );
    });
  });

  /* ── S17: límites de solicitudes por cuenta ───────────────────────────── */

  describe("solicitudes de ingreso por cuenta (S17)", () => {
    beforeEach(() => {
      accountRepo.findOne.mockResolvedValue(cuenta());
    });

    async function nuevaSolicitud() {
      return service.login(
        datosLogin(`aleatorio-${Math.random()}`),
        peticion(),
        reply(),
      );
    }

    it("tras un 'No fui yo', un deviceId nuevo no esquiva el enfriamiento", async () => {
      solicitudes.push({
        adminAccountId: "admin-1",
        status: AdminAccessRequestStatus.REJECTED,
        resolvedAt: new Date(Date.now() - 60 * 1000),
      });
      await expect(nuevaSolicitud()).rejects.toMatchObject({ status: 429 });
      expect(requestRepo.save).not.toHaveBeenCalled();
      expect(deviceRepo.save).not.toHaveBeenCalled();
    });

    it("un cambio de contraseña posterior al rechazo levanta el freno", async () => {
      solicitudes.push({
        adminAccountId: "admin-1",
        status: AdminAccessRequestStatus.REJECTED,
        resolvedAt: new Date(Date.now() - 60 * 1000),
      });
      accountRepo.findOne.mockResolvedValue(
        cuenta({ credentialsResetAt: new Date(Date.now() - 10 * 1000) }),
      );
      await expect(nuevaSolicitud()).resolves.toMatchObject({
        status: "PENDING",
      });
    });

    it("un dispositivo revocado hace poco frena nuevas solicitudes de la cuenta", async () => {
      dispositivos.push({
        id: "perdido",
        deviceId: "perdido",
        adminAccountId: "admin-1",
        status: AdminDeviceStatus.REVOKED,
        revokedAt: new Date(Date.now() - 60 * 1000),
      });
      await expect(nuevaSolicitud()).rejects.toMatchObject({ status: 429 });
    });

    it("dos números equivocados en la app frenan nuevas solicitudes", async () => {
      for (let i = 0; i < 2; i++) {
        solicitudes.push({
          adminAccountId: "admin-1",
          status: AdminAccessRequestStatus.EXPIRED,
          notes: NOTA_NUMERO_EQUIVOCADO,
          resolvedAt: new Date(Date.now() - 60 * 1000),
        });
      }
      await expect(nuevaSolicitud()).rejects.toMatchObject({ status: 429 });
    });

    it("no más de tres solicitudes esperando a la vez", async () => {
      for (let i = 0; i < 3; i++) {
        solicitudes.push({
          adminAccountId: "admin-1",
          status: AdminAccessRequestStatus.PENDING,
          requestedAt: new Date(Date.now() - 2 * 60 * 60 * 1000),
        });
      }
      await expect(nuevaSolicitud()).rejects.toMatchObject({ status: 429 });
    });

    it("no más de seis solicitudes en una hora", async () => {
      for (let i = 0; i < 6; i++) {
        solicitudes.push({
          adminAccountId: "admin-1",
          status: AdminAccessRequestStatus.EXPIRED,
          requestedAt: new Date(Date.now() - 10 * 60 * 1000),
        });
      }
      await expect(nuevaSolicitud()).rejects.toMatchObject({ status: 429 });
    });

    it("el ingreso normal desde un equipo nuevo sigue creando su solicitud", async () => {
      const res = await nuevaSolicitud();
      expect(res.status).toBe("PENDING");
      expect(requestRepo.save).toHaveBeenCalledTimes(1);
    });
  });

  /* ── S38: el atajo de desarrollo no funciona fuera de local ───────────── */

  describe("atajo de desarrollo (S38)", () => {
    beforeEach(() => {
      accountRepo.findOne.mockResolvedValue(cuenta());
      process.env.ADMIN_DEVICE_VERIFICATION_DISABLED = "true";
    });

    it.each([
      ["production", undefined, "localhost"],
      [undefined, undefined, "localhost"],
      ["staging", undefined, "localhost"],
      ["development", "postgres://u:p@ep-x.neon.tech/db", undefined],
      ["development", undefined, "db.example.com"],
    ])(
      "NODE_ENV=%s con base %s%s: un equipo nuevo sigue esperando aprobación",
      async (nodeEnv, databaseUrl, dbHost) => {
        if (nodeEnv === undefined) delete process.env.NODE_ENV;
        else process.env.NODE_ENV = nodeEnv;
        if (databaseUrl) process.env.DATABASE_URL = databaseUrl;
        else delete process.env.DATABASE_URL;
        if (dbHost) process.env.DB_HOST = dbHost;
        else delete process.env.DB_HOST;

        const res = await service.login(
          datosLogin("equipo-nuevo"),
          peticion(),
          reply(),
        );
        expect(res.status).toBe("PENDING");
        expect(session.issueActiveSession).not.toHaveBeenCalled();
      },
    );

    it("solo en desarrollo con la base en localhost aprueba directo", async () => {
      process.env.NODE_ENV = "development";
      delete process.env.DATABASE_URL;
      process.env.DB_HOST = "localhost";
      const res = await service.login(
        datosLogin("equipo-nuevo"),
        peticion(),
        reply(),
      );
      expect(res.status).toBe("ACTIVE");
    });
  });

  /* ── S39: arranque y recuperación cerrados ────────────────────────────── */

  describe("arranque y recuperación (S39)", () => {
    const datosArranque = {
      secret: "x",
      username: "root",
      password: "clave-larga-123",
      displayName: "Root",
      deviceId: "d",
      deviceName: "Equipo",
      platform: "Windows",
      browser: "Chrome",
    };

    it("con una cuenta principal creada, el arranque responde 404 sin mirar el secreto ni gastar contadores", async () => {
      const consumir = jest.spyOn(rateLimit, "consume");
      (session.getBootstrapAvailability as jest.Mock).mockResolvedValue(false);
      await expect(
        service.bootstrapRoot(
          { ...datosArranque, secret: process.env.ADMIN_BOOTSTRAP_SECRET! },
          peticion(),
          reply(),
        ),
      ).rejects.toBeInstanceOf(NotFoundException);
      expect(consumir).not.toHaveBeenCalled();
      expect(transaccion).not.toHaveBeenCalled();
      expect(audit.log).not.toHaveBeenCalled();
      expect(audit.logThrottled).not.toHaveBeenCalled();
    });

    it("un secreto equivocado recibe un mensaje genérico", async () => {
      (session.getBootstrapAvailability as jest.Mock).mockResolvedValue(true);
      await expect(
        service.bootstrapRoot(datosArranque, peticion(), reply()),
      ).rejects.toThrow("Credenciales de arranque inválidas");
      expect(transaccion).not.toHaveBeenCalled();
    });

    it("la recuperación apagada responde 404 sin gastar contadores ni escribir auditoría", async () => {
      const consumir = jest.spyOn(rateLimit, "consume");
      (session.getRootRecoveryAvailability as jest.Mock).mockResolvedValue(
        false,
      );
      await expect(
        service.recoverRootDevice(
          { ...datosArranque, secret: "x" },
          peticion(),
          reply(),
        ),
      ).rejects.toBeInstanceOf(NotFoundException);
      expect(consumir).not.toHaveBeenCalled();
      expect(audit.logThrottled).not.toHaveBeenCalled();
    });

    it("el estado público solo dice si está disponible", async () => {
      (session.getBootstrapAvailability as jest.Mock).mockResolvedValue(false);
      await expect(service.getBootstrapStatus()).resolves.toEqual({
        available: false,
      });
      await expect(service.getRootRecoveryStatus()).resolves.toEqual({
        available: true,
      });
    });

    it("con la recuperación encendida, un usuario principal inexistente gasta bcrypt y recibe el mensaje genérico", async () => {
      accountRepo.findOne.mockResolvedValue(null);
      await expect(
        service.recoverRootDevice(
          {
            ...datosArranque,
            secret: process.env.ADMIN_ROOT_RECOVERY_SECRET!,
          },
          peticion(),
          reply(),
        ),
      ).rejects.toThrow("Credenciales inválidas");
      expect(session.verifyPasswordAgainstDummy).toHaveBeenCalled();
    });
  });

  /* ── S18: la recuperación termina el incidente ────────────────────────── */

  describe("recuperación de la cuenta principal (S18)", () => {
    const root = () =>
      cuenta({
        id: "root-1",
        username: "root",
        role: AdminRole.ROOT,
        passwordHash: "hash-real",
      });

    let appIntruso: Fila;
    let navegadorAprobadoPorApp: Fila;
    let viejoPrincipal: Fila;

    beforeEach(() => {
      accountRepo.findOne.mockImplementation(() => Promise.resolve(root()));
      appIntruso = {
        id: "app-intruso",
        deviceId: "app-intruso",
        adminAccountId: "root-1",
        status: AdminDeviceStatus.APPROVED,
        roleScope: AdminDeviceScope.APPROVED_DEVICE,
        clientKind: "APP",
        trustedTokenHash: "t1",
        deviceKeyHash: "k1",
        approvedVia: "PANEL",
      };
      navegadorAprobadoPorApp = {
        id: "nav-app",
        deviceId: "nav-app",
        adminAccountId: "root-1",
        status: AdminDeviceStatus.APPROVED,
        roleScope: AdminDeviceScope.APPROVED_DEVICE,
        clientKind: "WEB",
        trustedTokenHash: "t2",
        approvedVia: "APP",
        pausedAt: new Date(),
      };
      viejoPrincipal = {
        id: "viejo-root",
        deviceId: "viejo-root",
        adminAccountId: "root-1",
        status: AdminDeviceStatus.APPROVED,
        roleScope: AdminDeviceScope.ROOT_DEVICE,
        clientKind: "WEB",
      };
      deviceRepo.find.mockImplementation(({ where }: { where: Fila }) =>
        Promise.resolve(
          where.roleScope === AdminDeviceScope.ROOT_DEVICE
            ? [viejoPrincipal]
            : [viejoPrincipal, appIntruso, navegadorAprobadoPorApp],
        ),
      );
      deviceRepo.findOne.mockResolvedValue(null);
      const qb = {
        update: jest.fn().mockReturnThis(),
        set: jest.fn().mockReturnThis(),
        where: jest.fn().mockReturnThis(),
        andWhere: jest.fn().mockReturnThis(),
        execute: jest.fn().mockResolvedValue(undefined),
      };
      requestRepo.createQueryBuilder.mockReturnValue(qb);
    });

    const datos = (newPassword?: string) => ({
      secret: process.env.ADMIN_ROOT_RECOVERY_SECRET!,
      username: "root",
      password: "clave-correcta",
      newPassword,
      deviceId: "equipo-recuperado",
      deviceName: "Equipo nuevo",
      platform: "Windows",
      browser: "Chrome",
    });

    it("cierra la sesión de todos los demás dispositivos con poderes y cambia la contraseña", async () => {
      const res = await service.recoverRootDevice(
        datos("Contrasena-Nueva-2026"),
        peticion(),
        reply(),
      );

      for (const otro of [appIntruso, navegadorAprobadoPorApp]) {
        expect(otro).toMatchObject({
          status: AdminDeviceStatus.SIGNED_OUT,
          trustedTokenHash: null,
          deviceKeyHash: null,
          approvedVia: null,
          pausedAt: null,
          roleScope: AdminDeviceScope.APPROVED_DEVICE,
        });
        expect(
          isPrincipalDevice(
            { role: AdminRole.ROOT },
            otro as unknown as AdminDevice,
          ),
        ).toBe(false);
      }
      expect(viejoPrincipal.status).toBe(AdminDeviceStatus.REVOKED);

      const guardada = accountRepo.save.mock.calls.at(-1)?.[0] as AdminAccount;
      expect(guardada.passwordHash).toBe("hash:Contrasena-Nueva-2026");
      expect(guardada.tokenVersion).toBe(5);
      expect(guardada.credentialsResetAt).toBeInstanceOf(Date);
      expect(res.passwordRotated).toBe(true);
    });

    it("sin contraseña nueva (página vieja) igual expulsa a los demás dispositivos", async () => {
      const res = await service.recoverRootDevice(datos(), peticion(), reply());
      expect(appIntruso.status).toBe(AdminDeviceStatus.SIGNED_OUT);
      expect(res.passwordRotated).toBe(false);
      const guardada = accountRepo.save.mock.calls.at(-1)?.[0] as AdminAccount;
      expect(guardada.passwordHash).toBe("hash-real");
    });

    it("rechaza una contraseña nueva igual a la actual", async () => {
      await expect(
        service.recoverRootDevice(datos("clave-correcta"), peticion(), reply()),
      ).rejects.toBeInstanceOf(BadRequestException);
      expect(transaccion).not.toHaveBeenCalled();
    });
  });

  /* ── S42: cerrar sesión exige la sesión vigente ───────────────────────── */

  describe("cierre de sesión (S42)", () => {
    let navegador: Fila;

    beforeEach(() => {
      navegador = {
        id: "fila-nav",
        deviceId: "device-nav",
        adminAccountId: "admin-1",
        status: AdminDeviceStatus.APPROVED,
        roleScope: AdminDeviceScope.ROOT_DEVICE,
        clientKind: "WEB",
        trustedTokenHash: "confianza-actual",
      };
      dispositivos.push(navegador);
      // La cuenta tiene su app como llave: un cierre real desaprueba el navegador.
      deviceRepo.find.mockResolvedValue([
        {
          deviceId: "telefono",
          clientKind: "APP",
          status: AdminDeviceStatus.APPROVED,
          trustedTokenHash: "x",
          pausedAt: null,
        },
      ]);
      (session.readSession as jest.Mock).mockResolvedValue({
        accountId: "admin-1",
        deviceId: "device-nav",
        tokenVersion: 3,
        state: "ACTIVE",
      });
    });

    it("una cookie de sesión de antes del cambio de contraseña no cierra ni degrada el dispositivo", async () => {
      accountRepo.findOne.mockResolvedValue(cuenta({ tokenVersion: 4 }));
      (session.matchesTrustedDevice as jest.Mock).mockReturnValue(true);

      await expect(service.logout(peticion(), reply())).resolves.toEqual({
        success: true,
      });

      expect(deviceRepo.save).not.toHaveBeenCalled();
      expect(navegador.status).toBe(AdminDeviceStatus.APPROVED);
      expect(navegador.roleScope).toBe(AdminDeviceScope.ROOT_DEVICE);
      expect(session.clearAuthCookies).toHaveBeenCalled();
    });

    it("sin el token de confianza vigente tampoco toca el dispositivo", async () => {
      accountRepo.findOne.mockResolvedValue(cuenta({ tokenVersion: 3 }));
      (session.matchesTrustedDevice as jest.Mock).mockReturnValue(false);

      await service.logout(peticion(), reply());

      expect(deviceRepo.save).not.toHaveBeenCalled();
      expect(session.clearAuthCookies).toHaveBeenCalled();
    });

    it("el cierre real de la sesión vigente sigue desaprobando el navegador", async () => {
      accountRepo.findOne.mockResolvedValue(cuenta({ tokenVersion: 3 }));
      (session.matchesTrustedDevice as jest.Mock).mockReturnValue(true);

      await service.logout(peticion(), reply());

      expect(navegador).toMatchObject({
        status: AdminDeviceStatus.SIGNED_OUT,
        trustedTokenHash: null,
        roleScope: AdminDeviceScope.APPROVED_DEVICE,
      });
      expect(audit.log).toHaveBeenCalledWith(
        expect.objectContaining({ actionType: "LOGOUT_DEVICE_SIGNED_OUT" }),
      );
    });
  });

  /* ── S07: bloqueos repetidos no escriben una fila por petición ─────────── */

  it("los rechazos por exceso de intentos se registran agrupados por IP", async () => {
    accountRepo.findOne.mockResolvedValue(null);
    for (let i = 0; i < 15; i++) {
      await service
        .login(datosLogin(`d${i}`, "mala"), peticion("192.0.2.9"), reply())
        .catch((e: unknown) => e);
    }
    const bloqueos = audit.logThrottled.mock.calls.filter(
      ([clave]) => clave === "LOGIN_RATE_LIMITED:192.0.2.9",
    );
    expect(bloqueos.length).toBeGreaterThan(0);
    expect(audit.log).not.toHaveBeenCalled();
    // Y el intento bloqueado no es un 401 cualquiera sino un 429.
    const ultimo = (await service
      .login(datosLogin("d", "mala"), peticion("192.0.2.9"), reply())
      .catch((e: unknown) => e)) as HttpException;
    expect(ultimo.getStatus()).toBe(429);
  });

  it("una cuenta desactivada sigue sin poder entrar", async () => {
    accountRepo.findOne.mockResolvedValue(cuenta({ isActive: false }));
    await expect(
      service.login(datosLogin(), peticion(), reply()),
    ).rejects.toBeInstanceOf(ForbiddenException);
  });
});
