import { ExecutionContext, ForbiddenException } from "@nestjs/common";
import type { Repository } from "typeorm";

import { AdminActionLog } from "../admin-action-log.entity";
import { AdminAuditService } from "../admin-audit.service";
import { AdminOriginGuard } from "./admin-origin.guard";

function createExecutionContext(request: Record<string, unknown>) {
  return {
    switchToHttp: () => ({
      getRequest: () => request,
    }),
  } as ExecutionContext;
}

describe("AdminOriginGuard", () => {
  let guard: AdminOriginGuard;
  const logMock = jest.fn();
  const auditService = {
    log: jest.fn(),
    logThrottled: (_clave: string, input: unknown) =>
      Promise.resolve(logMock(input) as unknown),
  } as unknown as AdminAuditService;

  beforeEach(() => {
    jest.clearAllMocks();
    process.env.WEB_ORIGIN = "http://localhost:3000";
    guard = new AdminOriginGuard(auditService);
  });

  it("allows safe methods without Origin validation", async () => {
    await expect(
      guard.canActivate(
        createExecutionContext({
          method: "GET",
          headers: {},
        }),
      ),
    ).resolves.toBe(true);
  });

  it("allows mutating requests when Origin matches WEB_ORIGIN", async () => {
    await expect(
      guard.canActivate(
        createExecutionContext({
          method: "POST",
          url: "/admin/auth/login",
          ip: "127.0.0.1",
          headers: {
            origin: "http://localhost:3000",
            "user-agent": "jest",
          },
        }),
      ),
    ).resolves.toBe(true);
  });

  it("rejects mutating requests with invalid Origin and Referer", async () => {
    await expect(
      guard.canActivate(
        createExecutionContext({
          method: "POST",
          url: "/admin/auth/login",
          ip: "127.0.0.1",
          headers: {
            origin: "http://evil.example",
            referer: "http://evil.example/login",
            "user-agent": "jest",
          },
        }),
      ),
    ).rejects.toBeInstanceOf(ForbiddenException);

    expect(logMock).toHaveBeenCalledWith(
      expect.objectContaining({
        actionType: "ADMIN_ORIGIN_REJECTED",
      }),
    );
  });

  // ── MOBILE_APP_ORIGIN: la app Flutter envía Origin: aiencadmin://app ──

  it("allows mutating requests when Origin matches MOBILE_APP_ORIGIN", async () => {
    process.env.MOBILE_APP_ORIGIN = "aiencadmin://app";
    guard = new AdminOriginGuard(auditService);

    await expect(
      guard.canActivate(
        createExecutionContext({
          method: "POST",
          url: "/admin/auth/login",
          ip: "127.0.0.1",
          headers: {
            origin: "aiencadmin://app",
            "user-agent": "AIENCAdmin/0.1 (Android; Flutter)",
          },
        }),
      ),
    ).resolves.toBe(true);
  });

  it("rejects mobile origin when MOBILE_APP_ORIGIN is not configured", async () => {
    delete process.env.MOBILE_APP_ORIGIN;
    guard = new AdminOriginGuard(auditService);

    await expect(
      guard.canActivate(
        createExecutionContext({
          method: "POST",
          url: "/admin/auth/login",
          ip: "127.0.0.1",
          headers: {
            origin: "aiencadmin://app",
            "user-agent": "AIENCAdmin/0.1",
          },
        }),
      ),
    ).rejects.toBeInstanceOf(ForbiddenException);
  });

  it("rejects mobile-like origin scheme when MOBILE_APP_ORIGIN points elsewhere", async () => {
    process.env.MOBILE_APP_ORIGIN = "aiencadmin://app";
    guard = new AdminOriginGuard(auditService);

    // Atacante intenta un esquema custom parecido pero distinto.
    await expect(
      guard.canActivate(
        createExecutionContext({
          method: "POST",
          url: "/admin/auth/login",
          ip: "127.0.0.1",
          headers: {
            origin: "aiencadmin-evil://app",
            "user-agent": "curl",
          },
        }),
      ),
    ).rejects.toBeInstanceOf(ForbiddenException);

    // Ya no se guarda la lista de orígenes permitidos en cada rechazo.
    expect(logMock).toHaveBeenCalledWith(
      expect.objectContaining({
        actionType: "ADMIN_ORIGIN_REJECTED",
        metadata: { origin: "aiencadmin-evil://app", referer: null },
      }),
    );
  });

  it("still accepts WEB_ORIGIN even cuando MOBILE_APP_ORIGIN está activo", async () => {
    process.env.MOBILE_APP_ORIGIN = "aiencadmin://app";
    guard = new AdminOriginGuard(auditService);

    await expect(
      guard.canActivate(
        createExecutionContext({
          method: "POST",
          url: "/admin/auth/login",
          ip: "127.0.0.1",
          headers: {
            origin: "http://localhost:3000",
            "user-agent": "jest",
          },
        }),
      ),
    ).resolves.toBe(true);
  });

  // S07: el rechazo de origen no puede llenar la base con tráfico anónimo.
  describe("registro acotado de rechazos", () => {
    function guardConAuditoriaReal() {
      const repo = {
        create: jest.fn((v: unknown) => v),
        save: jest.fn((v: unknown) => Promise.resolve(v)),
      };
      const audit = new AdminAuditService(
        repo as unknown as Repository<AdminActionLog>,
      );
      return { guard: new AdminOriginGuard(audit), repo };
    }

    const ataque = (ip: string, pad: string) =>
      createExecutionContext({
        method: "POST",
        url: `/admin/auth/logout?pad=${pad}`,
        ip,
        headers: {
          origin: "https://x.example",
          referer: `https://x.example/${"r".repeat(5000)}`,
          "user-agent": "U".repeat(10000),
        },
      });

    it("muchas peticiones desde una IP dejan una sola fila acotada", async () => {
      const { guard, repo } = guardConAuditoriaReal();
      for (let i = 0; i < 50; i++) {
        await expect(
          guard.canActivate(ataque("6.6.6.6", "x".repeat(15000))),
        ).rejects.toBeInstanceOf(ForbiddenException);
      }

      expect(repo.save).toHaveBeenCalledTimes(1);
      const fila = repo.save.mock.calls[0][0] as {
        description: string;
        userAgent: string;
        metadata: Record<string, unknown>;
      };
      // Solo la ruta, sin la query de 15 KB.
      expect(fila.description).not.toContain("pad=");
      expect(fila.description.length).toBeLessThanOrEqual(301);
      expect(fila.userAgent.length).toBeLessThanOrEqual(301);
      expect(JSON.stringify(fila.metadata).length).toBeLessThanOrEqual(2048);
      expect(fila.metadata).not.toHaveProperty("allowedOrigins");
    });

    it("rotando IPs, el total de filas tiene un tope por ventana", async () => {
      const { guard, repo } = guardConAuditoriaReal();
      for (let i = 0; i < 300; i++) {
        await expect(
          guard.canActivate(
            ataque(`7.7.${Math.floor(i / 250)}.${i % 250}`, "x"),
          ),
        ).rejects.toBeInstanceOf(ForbiddenException);
      }
      expect(repo.save.mock.calls.length).toBeLessThanOrEqual(100);
    });
  });
});
