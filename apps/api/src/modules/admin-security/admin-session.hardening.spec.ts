import { ForbiddenException, UnauthorizedException } from "@nestjs/common";
import { JwtService } from "@nestjs/jwt";
import type { FastifyReply } from "fastify";
import type { Repository } from "typeorm";

import { AdminAccessRequest } from "./admin-access-request.entity";
import { AdminAccount } from "./admin-account.entity";
import {
  ADMIN_SESSION_COOKIE,
  ADMIN_TRUSTED_DEVICE_COOKIE,
  deviceKeyCookieName,
} from "./admin-security.constants";
import type {
  AdminRequest,
  AdminSessionPayload,
  AuthenticatedAdminContext,
} from "./admin-security.types";
import { AdminSessionService } from "./admin-session.service";
import { AdminUploadTicketUse } from "./admin-upload-ticket-use.entity";
import { AdminDevice } from "./admin_device.entity";
import { AdminAccessRequestStatus } from "./enums/admin-access-request-status.enum";
import { AdminDeviceScope } from "./enums/admin-device-scope.enum";
import { AdminDeviceStatus } from "./enums/admin-device-status.enum";
import { AdminRole } from "./enums/admin-role.enum";

/*
 * Regresiones de seguridad de la sesión administrativa:
 *  - S14: la llave del dispositivo (cookie HttpOnly) y su verificación.
 *  - S41: vida máxima desde la contraseña e inactividad del navegador.
 *  - S43: permisos de subida con las mismas comprobaciones que una sesión,
 *    atados al token de confianza y de uso contado (también tras reinicio).
 *  - S38: las cookies son Secure salvo en desarrollo declarado.
 *  - Una espera solo pasa a sesión activa si SU solicitud se aprobó.
 *  - S17: las solicitudes por la app viven minutos, no un día.
 */

const ENV_BASE: Record<string, string> = {
  ADMIN_SESSION_SECRET: "secreto-de-prueba-suficientemente-largo-123456",
  ADMIN_SESSION_TTL_SECONDS: String(30 * 86400),
  ADMIN_PENDING_SESSION_TTL_SECONDS: "86400",
  ADMIN_TRUSTED_DEVICE_TTL_SECONDS: String(30 * 86400),
  ADMIN_ACCESS_REQUEST_TTL_SECONDS: "86400",
  ADMIN_ACCESS_REQUEST_RETRY_COOLDOWN_SECONDS: "3600",
  ADMIN_BOOTSTRAP_ENABLED: "false",
  ADMIN_ROOT_RECOVERY_ENABLED: "false",
};

const envOriginal = { ...process.env };

function fakeReply() {
  return {
    setCookie: jest.fn<void, [string, string, Record<string, unknown>]>(),
    clearCookie: jest.fn<void, [string, Record<string, unknown>]>(),
    header: jest.fn(),
  };
}

type ReplyMock = ReturnType<typeof fakeReply>;

function asReply(r: ReplyMock) {
  return r as unknown as FastifyReply;
}

function repoMock() {
  return {
    findOne: jest.fn(),
    find: jest.fn(),
    save: jest.fn((v: unknown) => Promise.resolve(v)),
    create: jest.fn((v: unknown) => v),
    count: jest.fn().mockResolvedValue(0),
    query: jest.fn(),
  };
}

describe("AdminSessionService — endurecimiento", () => {
  let service: AdminSessionService;
  let accountRepo: ReturnType<typeof repoMock>;
  let deviceRepo: ReturnType<typeof repoMock>;
  let requestRepo: ReturnType<typeof repoMock>;
  const jwt = new JwtService();

  const crear = (ticketUseRepo?: ReturnType<typeof repoMock>) =>
    new AdminSessionService(
      jwt,
      accountRepo as unknown as Repository<AdminAccount>,
      deviceRepo as unknown as Repository<AdminDevice>,
      requestRepo as unknown as Repository<AdminAccessRequest>,
      ticketUseRepo as unknown as Repository<AdminUploadTicketUse> | undefined,
    );

  const cuenta = (): AdminAccount =>
    ({
      id: "admin-1",
      username: "pastor",
      displayName: "Pastor",
      role: AdminRole.ADMIN,
      isActive: true,
      tokenVersion: 3,
      churchAssignments: [],
    }) as unknown as AdminAccount;

  const dispositivo = (extra: Partial<AdminDevice> = {}): AdminDevice =>
    ({
      id: "dev-row-1",
      deviceId: "device-abc",
      adminAccountId: "admin-1",
      status: AdminDeviceStatus.APPROVED,
      roleScope: AdminDeviceScope.APPROVED_DEVICE,
      clientKind: "WEB",
      pausedAt: null,
      ephemeral: false,
      windowClosedAt: null,
      lastSeenAt: new Date(),
      trustedTokenHash: null,
      deviceKeyHash: null,
      ...extra,
    }) as unknown as AdminDevice;

  async function sesionActiva(
    extra: Partial<AdminSessionPayload> = {},
    trustedToken = "token-de-confianza",
  ) {
    const payload = {
      ...service.buildSessionPayload({
        accountId: "admin-1",
        deviceId: "device-abc",
        role: AdminRole.ADMIN,
        tokenVersion: 3,
        state: "ACTIVE",
      }),
      ...extra,
    };
    const jwtSesion = await service.signSession(payload, 3600);
    return {
      cookies: {
        [ADMIN_SESSION_COOKIE]: jwtSesion,
        [ADMIN_TRUSTED_DEVICE_COOKIE]: trustedToken,
      },
      headers: {},
      ip: "10.0.0.1",
    } as unknown as AdminRequest;
  }

  beforeEach(() => {
    process.env = { ...envOriginal, ...ENV_BASE, NODE_ENV: "test" };
    delete process.env.ADMIN_SESSION_MAX_AGE_SECONDS;
    delete process.env.ADMIN_SESSION_IDLE_SECONDS;
    accountRepo = repoMock();
    deviceRepo = repoMock();
    requestRepo = repoMock();
    accountRepo.count.mockResolvedValue(1);
    service = crear();
  });

  afterAll(() => {
    process.env = envOriginal;
  });

  /* ── S38: cookies ─────────────────────────────────────────────────────── */

  describe("cookies (fallar cerrado)", () => {
    it("sin NODE_ENV o con uno mal escrito, las cookies son Secure y SameSite=None", () => {
      delete process.env.NODE_ENV;
      expect(service.getCookieOptions(60)).toMatchObject({
        secure: true,
        sameSite: "none",
        httpOnly: true,
      });
      process.env.NODE_ENV = "prod";
      expect(service.getCookieOptions(60)).toMatchObject({ secure: true });
    });

    it("solo en desarrollo declarado se relajan para http://localhost", () => {
      process.env.NODE_ENV = "development";
      expect(service.getCookieOptions(60)).toMatchObject({
        secure: false,
        sameSite: "lax",
      });
    });
  });

  /* ── S14: llave del dispositivo ───────────────────────────────────────── */

  describe("llave del dispositivo", () => {
    it("un dispositivo sin llave guardada se reporta como anterior a la llave", () => {
      const req = { cookies: {}, headers: {} } as unknown as AdminRequest;
      expect(service.checkDeviceKey(req, dispositivo())).toBe("legacy");
    });

    it("con llave guardada, sin la cookie o con otra cookie no entra", () => {
      const d = dispositivo({ deviceKeyHash: service.hashDeviceKey("buena") });
      const sin = { cookies: {}, headers: {} } as unknown as AdminRequest;
      const otra = {
        cookies: { [deviceKeyCookieName(d.deviceId)]: "mala" },
        headers: {},
      } as unknown as AdminRequest;
      expect(service.checkDeviceKey(sin, d)).toBe("missing");
      expect(service.checkDeviceKey(otra, d)).toBe("missing");
    });

    it("la llave de un deviceId no sirve para otro (cookie por dispositivo)", () => {
      const d = dispositivo({ deviceKeyHash: service.hashDeviceKey("llave") });
      const req = {
        cookies: { [deviceKeyCookieName("otro-device")]: "llave" },
        headers: {},
      } as unknown as AdminRequest;
      expect(service.checkDeviceKey(req, d)).toBe("missing");
    });

    it("issueActiveSession guarda la llave y la entrega como cookie HttpOnly del dispositivo", async () => {
      const d = dispositivo();
      const reply = fakeReply();
      await service.issueActiveSession(asReply(reply), cuenta(), d);

      expect(typeof d.deviceKeyHash).toBe("string");
      const llamada = reply.setCookie.mock.calls.find(
        ([nombre]) => nombre === deviceKeyCookieName(d.deviceId),
      );
      expect(llamada).toBeDefined();
      const [, valor, opciones] = llamada as [
        string,
        string,
        { httpOnly: boolean; maxAge: number },
      ];
      expect(opciones.httpOnly).toBe(true);
      expect(opciones.maxAge).toBeGreaterThan(300 * 86400);
      const req = {
        cookies: { [deviceKeyCookieName(d.deviceId)]: valor },
        headers: {},
      } as unknown as AdminRequest;
      expect(service.checkDeviceKey(req, d)).toBe("ok");
    });

    it("cerrar sesión no borra la llave (sigue pidiendo solo la contraseña)", () => {
      const reply = fakeReply();
      service.clearAuthCookies(asReply(reply));
      const borradas = reply.clearCookie.mock.calls.map(([n]) => n);
      expect(borradas).toEqual([
        ADMIN_SESSION_COOKIE,
        ADMIN_TRUSTED_DEVICE_COOKIE,
      ]);
    });

    it("matchesTrustedDevice exige el token de confianza vigente", () => {
      const d = dispositivo({
        trustedTokenHash: service.hashTrustedToken("vigente"),
      });
      const con = {
        cookies: { [ADMIN_TRUSTED_DEVICE_COOKIE]: "vigente" },
      } as unknown as AdminRequest;
      const sin = { cookies: {} } as unknown as AdminRequest;
      const vieja = {
        cookies: { [ADMIN_TRUSTED_DEVICE_COOKIE]: "otra" },
      } as unknown as AdminRequest;
      expect(service.matchesTrustedDevice(con, d)).toBe(true);
      expect(service.matchesTrustedDevice(sin, d)).toBe(false);
      expect(service.matchesTrustedDevice(vieja, d)).toBe(false);
      expect(
        service.matchesTrustedDevice(
          con,
          dispositivo({ trustedTokenHash: null }),
        ),
      ).toBe(false);
    });
  });

  /* ── S40: hash de relleno ─────────────────────────────────────────────── */

  it("verifyPasswordAgainstDummy gasta un bcrypt real y siempre falla", async () => {
    await expect(service.verifyPasswordAgainstDummy("loquesea")).resolves.toBe(
      false,
    );
  }, 20000);

  /* ── S41: vida máxima e inactividad ───────────────────────────────────── */

  describe("vida de la sesión", () => {
    function prepararSesionValida(d: AdminDevice) {
      accountRepo.findOne.mockResolvedValue(cuenta());
      deviceRepo.findOne.mockResolvedValue(d);
      requestRepo.findOne.mockResolvedValue(null);
    }

    it("la renovación conserva el momento de la contraseña (authAt)", async () => {
      const authAt = Math.floor(Date.now() / 1000) - 3 * 86400;
      const d = dispositivo({
        trustedTokenHash: service.hashTrustedToken("token-de-confianza"),
      });
      prepararSesionValida(d);
      const reply = fakeReply();

      const res = await service.getSessionStatus(
        await sesionActiva({ authAt }),
        asReply(reply),
      );

      expect(res.status).toBe("ACTIVE");
      const [, jwtNuevo, opciones] = reply.setCookie.mock.calls.find(
        ([n]) => n === ADMIN_SESSION_COOKIE,
      ) as [string, string, { maxAge: number }];
      const leido = await jwt.verifyAsync<AdminSessionPayload>(jwtNuevo, {
        secret: ENV_BASE.ADMIN_SESSION_SECRET,
      });
      expect(leido.authAt).toBe(authAt);
      // Le quedan 12 días de los 15: la cookie no vive más que eso.
      expect(opciones.maxAge).toBeLessThanOrEqual(12 * 86400 + 5);
    });

    it("pasada la vida máxima desde la contraseña, la renovación ya no la salva", async () => {
      const authAt = Math.floor(Date.now() / 1000) - 16 * 86400;
      const d = dispositivo({
        trustedTokenHash: service.hashTrustedToken("token-de-confianza"),
      });
      prepararSesionValida(d);
      const reply = fakeReply();

      const res = await service.getSessionStatus(
        await sesionActiva({ authAt }),
        asReply(reply),
      );

      expect(res.status).toBe("UNAUTHENTICATED");
      expect(reply.clearCookie).toHaveBeenCalled();
      // El dispositivo sigue aprobado: volver a entrar pide solo la contraseña.
      expect(d.status).toBe(AdminDeviceStatus.APPROVED);
    });

    it("validateActiveAdminRequest rechaza una sesión vencida por vida máxima", async () => {
      const d = dispositivo({
        trustedTokenHash: service.hashTrustedToken("token-de-confianza"),
      });
      prepararSesionValida(d);
      const authAt = Math.floor(Date.now() / 1000) - 16 * 86400;
      await expect(
        service.validateActiveAdminRequest(await sesionActiva({ authAt })),
      ).rejects.toBeInstanceOf(UnauthorizedException);
    });

    it("una sesión de antes del cambio (sin authAt) sigue y empieza a contar", async () => {
      const d = dispositivo({
        trustedTokenHash: service.hashTrustedToken("token-de-confianza"),
      });
      prepararSesionValida(d);
      const reply = fakeReply();
      const res = await service.getSessionStatus(
        await sesionActiva(),
        asReply(reply),
      );
      expect(res.status).toBe("ACTIVE");
      const [, jwtNuevo] = reply.setCookie.mock.calls.find(
        ([n]) => n === ADMIN_SESSION_COOKIE,
      ) as [string, string, Record<string, unknown>];
      const leido = await jwt.verifyAsync<AdminSessionPayload>(jwtNuevo, {
        secret: ENV_BASE.ADMIN_SESSION_SECRET,
      });
      expect(typeof leido.authAt).toBe("number");
    });

    it("un navegador inactivo más de un día debe volver a entrar con la contraseña", async () => {
      const d = dispositivo({
        trustedTokenHash: service.hashTrustedToken("token-de-confianza"),
        lastSeenAt: new Date(Date.now() - 2 * 86400 * 1000),
      });
      prepararSesionValida(d);
      const reply = fakeReply();

      const res = await service.getSessionStatus(
        await sesionActiva(),
        asReply(reply),
      );

      expect(res.status).toBe("UNAUTHENTICATED");
      expect(d.trustedTokenHash).toBeNull();
      expect(d.status).toBe(AdminDeviceStatus.APPROVED);
    });

    it("la app no entra en la regla de inactividad (tiene su propio bloqueo)", async () => {
      const d = dispositivo({
        clientKind: "APP",
        trustedTokenHash: service.hashTrustedToken("token-de-confianza"),
        lastSeenAt: new Date(Date.now() - 5 * 86400 * 1000),
      });
      prepararSesionValida(d);
      const res = await service.getSessionStatus(
        await sesionActiva(),
        asReply(fakeReply()),
      );
      expect(res.status).toBe("ACTIVE");
    });

    it("validateActiveAdminRequest corta un navegador inactivo", async () => {
      const d = dispositivo({
        trustedTokenHash: service.hashTrustedToken("token-de-confianza"),
        lastSeenAt: new Date(Date.now() - 2 * 86400 * 1000),
      });
      prepararSesionValida(d);
      await expect(
        service.validateActiveAdminRequest(await sesionActiva()),
      ).rejects.toBeInstanceOf(UnauthorizedException);
    });
  });

  /* ── Paso de espera a sesión activa ───────────────────────────────────── */

  describe("paso de espera a sesión activa", () => {
    async function sesionNoActiva(
      state: AdminSessionPayload["state"],
      requestId?: string,
    ) {
      const payload = service.buildSessionPayload({
        accountId: "admin-1",
        deviceId: "device-abc",
        role: AdminRole.ADMIN,
        tokenVersion: 3,
        state,
        requestId,
      });
      return {
        cookies: {
          [ADMIN_SESSION_COOKIE]: await service.signSession(payload, 3600),
        },
        headers: {},
      } as unknown as AdminRequest;
    }

    it("la espera de una solicitud aprobada pasa a activa y recibe su llave", async () => {
      const d = dispositivo();
      accountRepo.findOne.mockResolvedValue(cuenta());
      deviceRepo.findOne.mockResolvedValue(d);
      requestRepo.findOne.mockResolvedValue({
        id: "req-1",
        adminAccountId: "admin-1",
        deviceId: "device-abc",
        status: AdminAccessRequestStatus.APPROVED,
        requestedAt: new Date(),
        approvalChannel: "APP",
      });
      const reply = fakeReply();

      const res = await service.getSessionStatus(
        await sesionNoActiva("PENDING", "req-1"),
        asReply(reply),
      );

      expect(res.status).toBe("ACTIVE");
      expect(reply.setCookie).toHaveBeenCalledWith(
        deviceKeyCookieName("device-abc"),
        expect.any(String),
        expect.objectContaining({ httpOnly: true }),
      );
    });

    it("una cookie de rechazo o de cuenta inactiva no se convierte en sesión aunque el equipo esté aprobado", async () => {
      for (const state of [
        "REJECTED",
        "INACTIVE_ACCOUNT",
        "REVOKED",
      ] as const) {
        accountRepo.findOne.mockResolvedValue(cuenta());
        deviceRepo.findOne.mockResolvedValue(dispositivo());
        requestRepo.findOne.mockResolvedValue(null);
        const reply = fakeReply();
        const res = await service.getSessionStatus(
          await sesionNoActiva(state),
          asReply(reply),
        );
        expect(res.status).toBe("UNAUTHENTICATED");
        expect(reply.setCookie).not.toHaveBeenCalledWith(
          ADMIN_TRUSTED_DEVICE_COOKIE,
          expect.anything(),
          expect.anything(),
        );
      }
    });

    it("la espera de OTRA solicitud no sirve aunque el equipo esté aprobado", async () => {
      accountRepo.findOne.mockResolvedValue(cuenta());
      deviceRepo.findOne.mockResolvedValue(dispositivo());
      requestRepo.findOne.mockResolvedValue({
        id: "req-1",
        adminAccountId: "admin-1",
        deviceId: "otro-device",
        status: AdminAccessRequestStatus.APPROVED,
        requestedAt: new Date(),
      });
      const res = await service.getSessionStatus(
        await sesionNoActiva("PENDING", "req-1"),
        asReply(fakeReply()),
      );
      expect(res.status).toBe("UNAUTHENTICATED");
    });
  });

  /* ── S17: vida de las solicitudes ─────────────────────────────────────── */

  it("una solicitud por la app vence a los 5 minutos; por el panel conserva su día", () => {
    const hace6min = new Date(Date.now() - 6 * 60 * 1000);
    expect(
      service.isPendingRequestExpired({
        requestedAt: hace6min,
        approvalChannel: "APP",
      }),
    ).toBe(true);
    expect(
      service.isPendingRequestExpired({
        requestedAt: hace6min,
        approvalChannel: "PANEL",
      }),
    ).toBe(false);
    expect(service.isPendingRequestExpired({ requestedAt: hace6min })).toBe(
      false,
    );
  });

  /* ── S43: permisos de subida ──────────────────────────────────────────── */

  describe("permisos de subida directa", () => {
    const ctx = (d: AdminDevice): AuthenticatedAdminContext =>
      ({
        account: cuenta(),
        device: d,
        session: {},
      }) as unknown as AuthenticatedAdminContext;
    const subida = (url: string) =>
      ({ method: "POST", url, headers: {} }) as unknown as AdminRequest;

    beforeEach(() => {
      accountRepo.findOne.mockImplementation(() => Promise.resolve(cuenta()));
    });

    it("no sirve si el dispositivo se pausó desde la app después de emitirlo", async () => {
      const d = dispositivo({ trustedTokenHash: "h1" });
      const { ticket } = await service.issueRouteUploadTicket(
        ctx(d),
        "POST",
        "/admin/announcements",
      );
      deviceRepo.findOne.mockResolvedValue({ ...d, pausedAt: new Date() });
      await expect(
        service.validateRouteUploadTicket(
          subida("/admin/announcements"),
          ticket,
        ),
      ).rejects.toBeInstanceOf(ForbiddenException);
    });

    it("no sirve si la ventana privada se cerró", async () => {
      const d = dispositivo({ trustedTokenHash: "h1" });
      const { ticket } = await service.issueUploadTicket(
        ctx(d),
        "report-documents:R1",
      );
      deviceRepo.findOne.mockResolvedValue({
        ...d,
        ephemeral: true,
        lastSeenAt: new Date(Date.now() - 10 * 60 * 1000),
        windowClosedAt: new Date(Date.now() - 5 * 60 * 1000),
      });
      await expect(
        service.validateUploadTicket(ticket, "report-documents:R1"),
      ).rejects.toBeInstanceOf(UnauthorizedException);
    });

    it("no sirve tras cerrar sesión ni tras un ingreso nuevo (otro token de confianza)", async () => {
      const d = dispositivo({ trustedTokenHash: "h1" });
      const { ticket } = await service.issueUploadTicket(
        ctx(d),
        "report-documents:R1",
      );
      deviceRepo.findOne.mockResolvedValueOnce({
        ...d,
        trustedTokenHash: null,
      });
      await expect(
        service.validateUploadTicket(ticket, "report-documents:R1"),
      ).rejects.toBeInstanceOf(UnauthorizedException);
      deviceRepo.findOne.mockResolvedValueOnce({
        ...d,
        trustedTokenHash: "h2",
      });
      await expect(
        service.validateUploadTicket(ticket, "report-documents:R1"),
      ).rejects.toBeInstanceOf(UnauthorizedException);
    });

    it("el de documentos de informe sirve para los dos envíos de la web y no para un tercero", async () => {
      const d = dispositivo({ trustedTokenHash: "h1" });
      deviceRepo.findOne.mockResolvedValue(d);
      const { ticket } = await service.issueUploadTicket(
        ctx(d),
        "report-documents:R1",
      );
      await expect(
        service.validateUploadTicket(ticket, "report-documents:R1"),
      ).resolves.toMatchObject({ account: { id: "admin-1" } });
      await expect(
        service.validateUploadTicket(ticket, "report-documents:R1"),
      ).resolves.toBeDefined();
      await expect(
        service.validateUploadTicket(ticket, "report-documents:R1"),
      ).rejects.toThrow(/already used/);
    });

    it("un permiso ya usado no revive tras un reinicio (los usos están en la base)", async () => {
      const d = dispositivo({ trustedTokenHash: "h1" });
      deviceRepo.findOne.mockResolvedValue(d);
      const usos = repoMock();
      usos.query.mockResolvedValueOnce([{ uses: 1 }]);
      const antes = crear(usos);
      const { ticket } = await antes.issueRouteUploadTicket(
        ctx(d),
        "POST",
        "/admin/announcements",
      );
      await antes.validateRouteUploadTicket(
        subida("/admin/announcements"),
        ticket,
      );
      expect(usos.query).toHaveBeenCalledWith(
        expect.stringContaining("ON CONFLICT"),
        expect.any(Array),
      );

      // Proceso nuevo: la memoria está vacía, pero la base ya cuenta un uso.
      usos.query.mockResolvedValueOnce([{ uses: 2 }]);
      const despues = crear(usos);
      await expect(
        despues.validateRouteUploadTicket(
          subida("/admin/announcements"),
          ticket,
        ),
      ).rejects.toThrow(/already used/);
    });

    it("los permisos viven poco: el de ruta 2 minutos por defecto y ninguno más de 10", async () => {
      const d = dispositivo({ trustedTokenHash: "h1" });
      const ahora = Date.now();
      const ruta = await service.issueRouteUploadTicket(
        ctx(d),
        "POST",
        "/admin/announcements",
      );
      expect(ruta.expiresAt.getTime() - ahora).toBeLessThanOrEqual(121_000);
      const largo = await service.issueUploadTicket(
        ctx(d),
        "report-documents:R1",
        3600,
      );
      expect(largo.expiresAt.getTime() - ahora).toBeLessThanOrEqual(601_000);
    });

    it("el camino normal sigue funcionando", async () => {
      const d = dispositivo({ trustedTokenHash: "h1" });
      deviceRepo.findOne.mockResolvedValue(d);
      const { ticket } = await service.issueRouteUploadTicket(
        ctx(d),
        "POST",
        "/admin/announcements",
      );
      const auth = await service.validateRouteUploadTicket(
        subida("/admin/announcements"),
        ticket,
      );
      expect(auth.account.id).toBe("admin-1");
      expect(auth.session.state).toBe("ACTIVE");
    });
  });
});
