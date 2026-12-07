import {
  CATEGORIAS,
  categoriaDe,
  condicionCategoria,
  esBorrado,
  esCambio,
  esIngreso,
  etiquetaDe,
  navegadorDe,
} from "./monitoring.catalog";
import { MonitoringService, dispositivoEnLinea } from "./monitoring.service";

describe("catálogo del monitoreo", () => {
  it.each([
    ["LOGIN_FAILED", "fallido"],
    ["LOGIN_BLOCKED_INACTIVE_ACCOUNT", "fallido"],
    ["LOGIN_RATE_LIMITED", "fallido"],
    ["ROOT_ACCESS_DENIED_NOT_ROOT", "fallido"],
    ["ACCESS_REQUEST_CODE_MISMATCH", "fallido"],
    ["ADMIN_PROFILE_PHOTO_UPDATED", "perfil"],
    ["ANNOUNCEMENT_CREATED", "anuncios"],
    ["CHURCH_ANNOUNCEMENT_DELETED", "anuncios"],
    ["EVENT_UPDATED", "eventos"],
    ["REPORT_CREATED", "informes"],
    ["CHURCH_UPDATED", "iglesias"],
    ["CHURCH_DIRECTOR_CREATED", "iglesias"],
    ["SITE_SETTINGS_UPDATED", "portal"],
    ["ADMIN_INVITATION_CREATED", "cuentas"],
    ["ADMIN_PERMISSIONS_UPDATED", "cuentas"],
    ["DEVICE_REVOKED", "cuentas"],
    ["ACCESS_REQUEST_APPROVED", "cuentas"],
    ["LOGIN_SUCCEEDED", "acceso"],
    ["LOGOUT", "acceso"],
    ["ACCESS_REQUEST_APPROVED_BY_APP", "acceso"],
    ["DEVICE_RENAMED", "acceso"],
    ["ALGO_NUEVO", "otros"],
  ])("%s cae en %s", (tipo, categoria) => {
    expect(categoriaDe(tipo)).toBe(categoria);
  });

  it("cuenta como cambio el trabajo hecho, no entrar ni fallar", () => {
    expect(esCambio("ANNOUNCEMENT_CREATED")).toBe(true);
    expect(esCambio("ADMIN_PROFILE_PHOTO_UPDATED")).toBe(true);
    expect(esCambio("LOGIN_SUCCEEDED")).toBe(false);
    expect(esCambio("LOGIN_FAILED")).toBe(false);
  });

  it("reconoce ingresos y borrados", () => {
    expect(esIngreso("LOGIN_SUCCEEDED")).toBe(true);
    expect(esIngreso("LOGIN_FAILED")).toBe(false);
    expect(esBorrado("CHURCH_ANNOUNCEMENT_DELETED")).toBe(true);
    expect(esBorrado("ADMIN_CHURCH_UNASSIGNED")).toBe(true);
    // Revocar un dispositivo propio no es un borrado de contenido.
    expect(esBorrado("LOGIN_SUCCEEDED")).toBe(false);
  });

  it("dice cada acción en palabras y humaniza las que no conoce", () => {
    expect(etiquetaDe("ANNOUNCEMENT_CREATED")).not.toBe("Announcement created");
    expect(etiquetaDe("MEMBER_INVITATION_CREATED")).toBe("Member invitation created");
    expect(etiquetaDe("")).toBe("Acción");
  });

  it("arma la condición SQL respetando el orden de las reglas", () => {
    const c = condicionCategoria("anuncios", `l."actionType"`, 3);
    // fallido y perfil van antes: se excluyen, y luego se pide anuncios.
    expect(c.sql).toBe(`(l."actionType" !~ $3 AND l."actionType" !~ $4 AND l."actionType" ~ $5)`);
    expect(c.params).toHaveLength(3);
    expect(new RegExp(c.params[2]).test("CHURCH_ANNOUNCEMENT_CREATED")).toBe(true);

    const primera = condicionCategoria("fallido", "x", 1);
    expect(primera.sql).toBe("(x ~ $1)");

    // "otros" no tiene regla propia: es lo que ninguna regla tomó.
    const otros = condicionCategoria("otros", "x", 1);
    expect(otros.sql).not.toContain(" ~ ");
    expect(otros.params.length).toBeGreaterThan(5);
  });

  it("las reglas valen igual en JavaScript que en el filtro SQL", () => {
    // Simula el filtro de Postgres con las mismas expresiones.
    const pasa = (clave: (typeof CATEGORIAS)[number]["clave"], tipo: string) => {
      const c = condicionCategoria(clave, "t", 1);
      const partes = c.sql.replace(/^\(|\)$/g, "").split(" AND ");
      return partes.every((p, i) => {
        const re = new RegExp(c.params[i]);
        return p.includes("!~") ? !re.test(tipo) : re.test(tipo);
      });
    };
    const tipos = ["LOGIN_FAILED", "ADMIN_PROFILE_PHOTO_UPDATED", "ADMIN_INVITATION_CREATED", "LOGOUT", "ALGO"];
    for (const t of tipos) {
      const coinciden = CATEGORIAS.filter((c) => pasa(c.clave, t)).map((c) => c.clave);
      expect(coinciden).toEqual([categoriaDe(t)]);
    }
  });

  it("reconoce la app, el navegador y el sistema", () => {
    expect(navegadorDe("AIENCAdmin/0.3.9 (Android; Flutter)")).toBe("App AIENC (Android)");
    expect(navegadorDe("Dart/3.5 (dart:io)")).toBe("App AIENC (Android)");
    expect(
      navegadorDe(
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36",
      ),
    ).toBe("Chrome en Windows");
    expect(
      navegadorDe(
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36 Edg/131.0",
      ),
    ).toBe("Edge en Windows");
    expect(navegadorDe("")).toBeNull();
    expect(navegadorDe(null)).toBeNull();
  });
});

/* ─────────── Alertas ─────────── */

type Fila = Record<string, unknown>;

const AHORA = Date.parse("2026-12-07T15:00:00Z");

function fila(parcial: Partial<Record<string, unknown>> & { actionType: string }): Fila {
  const createdAt = (parcial.createdAt as Date) ?? new Date("2026-12-06T15:00:00Z");
  return {
    id: Math.random().toString(36).slice(2),
    actor: "a1",
    device: null,
    targetType: "X",
    targetId: null,
    description: "",
    ip: "1.1.1.1",
    userAgent: null,
    metadata: null,
    dia: "2026-12-06",
    dow: 6,
    hora: 10,
    minuto: 0,
    ...parcial,
    createdAt,
  };
}

const cuenta = (id: string, extra: Record<string, unknown> = {}) => ({
  id,
  username: `u${id}`,
  displayName: `Admin ${id}`,
  role: "ADMIN",
  isActive: true,
  profilePhotoUrl: null,
  createdAt: new Date("2026-11-01T12:00:00Z"),
  lastLoginAt: null,
  globalPermissions: [],
  ...extra,
});

function alertas(filas: Fila[], cuentas = [cuenta("a1")], dispositivos: unknown[] = [], previas = new Map<string, Set<string>>()) {
  const servicio = new MonitoringService({} as never);
  return (
    servicio as unknown as {
      alertas: (...a: unknown[]) => Array<{ tipo: string; nivel: string; titulo: string; adminId: string | null }>;
    }
  ).alertas(filas, cuentas, dispositivos, previas, "2026-11-08", AHORA);
}

describe("alertas del monitoreo", () => {
  it("avisa con nivel alto desde 3 intentos fallidos en un día", () => {
    const dos = [fila({ actionType: "LOGIN_FAILED" }), fila({ actionType: "LOGIN_FAILED" })];
    expect(alertas(dos).some((a) => a.tipo === "fallidos_repetidos")).toBe(false);
    const tres = [...dos, fila({ actionType: "LOGIN_FAILED" })];
    const a = alertas(tres).find((x) => x.tipo === "fallidos_repetidos");
    expect(a).toMatchObject({ nivel: "alta", adminId: "a1" });
    expect(a?.titulo).toContain("3 intentos fallidos de Admin a1");
  });

  it("agrupa los fallidos sin cuenta por el usuario que escribieron", () => {
    const filas = [1, 2, 3].map(() =>
      fila({ actionType: "LOGIN_FAILED", actor: null, metadata: { username: "pastor" } }),
    );
    const a = alertas(filas).find((x) => x.tipo === "fallidos_repetidos");
    expect(a?.titulo).toContain("@pastor");
    expect(a?.adminId).toBeNull();
  });

  it("avisa de cambios de madrugada, pero no de entrar a esa hora", () => {
    expect(alertas([fila({ actionType: "LOGIN_SUCCEEDED", hora: 2 })]).some((a) => a.tipo === "fuera_de_horario")).toBe(false);
    const a = alertas([fila({ actionType: "ANNOUNCEMENT_CREATED", hora: 2 })]).find((x) => x.tipo === "fuera_de_horario");
    expect(a?.nivel).toBe("baja");
  });

  it("avisa de 5 o más borrados de la misma cuenta en un día", () => {
    const cuatro = [1, 2, 3, 4].map(() => fila({ actionType: "CHURCH_ANNOUNCEMENT_DELETED" }));
    expect(alertas(cuatro).some((a) => a.tipo === "borrados_en_lote")).toBe(false);
    const cinco = [...cuatro, fila({ actionType: "EVENT_DELETED" })];
    expect(alertas(cinco).find((a) => a.tipo === "borrados_en_lote")?.nivel).toBe("media");
  });

  it("avisa de una dirección nueva solo si la cuenta ya tenía otras", () => {
    const entrada = fila({ actionType: "LOGIN_SUCCEEDED", ip: "9.9.9.9" });
    expect(alertas([entrada]).some((a) => a.tipo === "ip_nueva")).toBe(false);
    const previas = new Map([["a1", new Set(["1.1.1.1"])]]);
    expect(alertas([entrada], undefined, [], previas).some((a) => a.tipo === "ip_nueva")).toBe(true);
    const conocida = fila({ actionType: "LOGIN_SUCCEEDED", ip: "1.1.1.1" });
    expect(alertas([conocida], undefined, [], previas).some((a) => a.tipo === "ip_nueva")).toBe(false);
  });

  it("avisa de cuentas activas que no se mueven en un mes, nunca de la principal", () => {
    const cuentas = [
      cuenta("a1", { createdAt: new Date("2026-09-01T12:00:00Z") }),
      cuenta("r1", { role: "ROOT", createdAt: new Date("2026-09-01T12:00:00Z") }),
      cuenta("a2", { isActive: false, createdAt: new Date("2026-09-01T12:00:00Z") }),
    ];
    const tipos = alertas([], cuentas).filter((a) => a.tipo === "sin_actividad");
    expect(tipos.map((a) => a.adminId)).toEqual(["a1"]);
  });

  it("ordena por nivel: primero lo alto", () => {
    const filas = [
      fila({ actionType: "ANNOUNCEMENT_CREATED", hora: 1 }),
      ...[1, 2, 3].map(() => fila({ actionType: "LOGIN_FAILED" })),
      fila({ actionType: "ROOT_ACCESS_DENIED_NOT_ROOT" }),
    ];
    expect(alertas(filas).map((a) => a.nivel)).toEqual(["alta", "media", "baja"]);
  });
});

describe("dispositivo en línea", () => {
  const base = {
    id: "d",
    adminAccountId: "a1",
    deviceName: "x",
    customName: null,
    browser: "",
    userAgent: "",
    ipLastSeen: null,
    status: "APPROVED",
    clientKind: "WEB" as const,
    lastSeenAt: new Date(AHORA - 60_000),
    signedOutAt: null,
    windowClosedAt: null,
    pausedAt: null,
    revokedAt: null,
    createdAt: new Date(AHORA - 86_400_000),
  };

  it("cuenta lo visto en los últimos 5 minutos", () => {
    expect(dispositivoEnLinea(base, AHORA)).toBe(true);
    expect(dispositivoEnLinea({ ...base, lastSeenAt: new Date(AHORA - 6 * 60_000) }, AHORA)).toBe(false);
  });

  it("no cuenta si cerró la sesión, cerró la ventana o está en pausa", () => {
    expect(dispositivoEnLinea({ ...base, signedOutAt: new Date(AHORA - 30_000) }, AHORA)).toBe(false);
    expect(dispositivoEnLinea({ ...base, windowClosedAt: new Date(AHORA - 30_000) }, AHORA)).toBe(false);
    expect(dispositivoEnLinea({ ...base, pausedAt: new Date(AHORA - 30_000) }, AHORA)).toBe(false);
    expect(dispositivoEnLinea({ ...base, status: "REVOKED" }, AHORA)).toBe(false);
  });
});
