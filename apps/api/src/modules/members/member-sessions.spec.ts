import { NotFoundException } from "@nestjs/common";
import type { DataSource, Repository } from "typeorm";

import { ChatHub } from "./chat.service";
import { MemberAuthService } from "./member-auth";
import type { Member, MemberJoinCode, MemberSession } from "./members.entities";
import type { Church } from "../churches/church.entity";

/**
 * Base de datos de mentiras para las sesiones: solo entiende las consultas
 * que usan listSessions, revokeSession, revokeAll y logout.
 */
function baseFalsa() {
  const ahora = Date.now();
  const futuro = new Date(ahora + 86_400_000);
  const pasado = new Date(ahora - 86_400_000);
  const sesiones = [
    {
      id: "s-actual",
      memberId: "ana",
      revokedAt: null as Date | null,
      expiresAt: futuro,
      createdAt: new Date(ahora - 3000),
    },
    {
      id: "s-tablet",
      memberId: "ana",
      revokedAt: null as Date | null,
      expiresAt: futuro,
      createdAt: new Date(ahora - 2000),
    },
    {
      id: "s-vieja",
      memberId: "ana",
      revokedAt: null as Date | null,
      expiresAt: pasado,
      createdAt: new Date(ahora - 9000),
    },
    {
      id: "s-beto",
      memberId: "beto",
      revokedAt: null as Date | null,
      expiresAt: futuro,
      createdAt: new Date(ahora - 1000),
    },
  ];
  let tokens = [
    { sessionId: "s-actual" },
    { sessionId: "s-tablet" },
    { sessionId: "s-vieja" },
    { sessionId: "s-beto" },
  ];
  const dispositivos = [
    { id: "d-actual", sessionId: "s-actual" },
    { id: "d-tablet", sessionId: "s-tablet" },
    { id: "d-beto", sessionId: "s-beto" },
  ];
  const vigente = (s: (typeof sesiones)[number]) =>
    !s.revokedAt && s.expiresAt.getTime() > Date.now();

  const query = jest.fn((sql: string, p: unknown[] = []) => {
    const q = sql.replace(/\s+/g, " ");
    if (q.startsWith("SELECT id FROM member_sessions WHERE id = $1")) {
      return Promise.resolve(
        sesiones.filter((s) => s.id === p[0] && s.memberId === p[1]),
      );
    }
    if (
      q.startsWith(
        `UPDATE member_sessions SET "revokedAt" = now() WHERE id = $1`,
      )
    ) {
      for (const s of sesiones)
        if (s.id === p[0] && !s.revokedAt) s.revokedAt = new Date();
      return Promise.resolve([[], 1]);
    }
    if (
      q.startsWith(
        `UPDATE member_sessions SET "revokedAt" = now() WHERE "memberId" = $1`,
      )
    ) {
      const cerradas = sesiones.filter(
        (s) =>
          s.memberId === p[0] &&
          !s.revokedAt &&
          (p[1] === null || s.id !== p[1]),
      );
      const filas = cerradas.map((s) => ({
        id: s.id,
        vigente: s.expiresAt.getTime() > Date.now(),
      }));
      for (const s of cerradas) s.revokedAt = new Date();
      return Promise.resolve([filas, filas.length]);
    }
    if (q.startsWith("DELETE FROM member_push_tokens")) {
      const ids = p[0] as string[];
      tokens = tokens.filter((t) => !ids.includes(t.sessionId));
      return Promise.resolve([]);
    }
    if (q.startsWith("SELECT id FROM member_devices")) {
      const ids = p[0] as string[];
      return Promise.resolve(
        dispositivos
          .filter((d) => ids.includes(d.sessionId))
          .map((d) => ({ id: d.id })),
      );
    }
    if (q.startsWith(`SELECT s.id, s."deviceName"`)) {
      return Promise.resolve(
        sesiones
          .filter((s) => s.memberId === p[0] && vigente(s))
          .sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime())
          .map((s) => ({
            id: s.id,
            deviceName: "Teléfono",
            platform: "",
            createdAt: s.createdAt,
            lastUsedAt: s.createdAt,
          })),
      );
    }
    return Promise.reject(new Error(`Consulta no prevista: ${q}`));
  });
  return {
    db: { query } as unknown as DataSource,
    sesiones,
    tokens: () => tokens,
  };
}

function servicio() {
  const base = baseFalsa();
  const hub = new ChatHub();
  const desconectar = jest.spyOn(hub, "desconectar");
  const auth = new MemberAuthService(
    {} as Repository<Member>,
    {} as Repository<MemberSession>,
    {} as Repository<MemberJoinCode>,
    {} as Repository<Church>,
    base.db,
    hub,
  );
  return { auth, base, hub, desconectar };
}

describe("sesiones abiertas", () => {
  it("lista solo las vigentes, la más nueva primero, y marca la actual", async () => {
    const { auth } = servicio();
    const lista = await auth.listSessions("ana", "s-actual");
    expect(lista.map((s) => s.id)).toEqual(["s-tablet", "s-actual"]);
    expect(lista.find((s) => s.id === "s-actual")?.current).toBe(true);
    expect(lista.find((s) => s.id === "s-tablet")?.current).toBe(false);
    expect(lista[0].platform).toBeNull();
  });

  it("cerrar una sesión ajena responde 404 (no se puede adivinar ids)", async () => {
    const { auth, base } = servicio();
    await expect(auth.revokeSession("ana", "s-beto")).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(base.sesiones.find((s) => s.id === "s-beto")?.revokedAt).toBeNull();
  });

  it("cerrar una sesión mía borra sus tokens, corta su chat y se puede repetir", async () => {
    const { auth, base, desconectar } = servicio();
    await auth.revokeSession("ana", "s-tablet");
    expect(
      base.sesiones.find((s) => s.id === "s-tablet")?.revokedAt,
    ).not.toBeNull();
    expect(base.tokens().some((t) => t.sessionId === "s-tablet")).toBe(false);
    expect(desconectar).toHaveBeenCalledWith("d-tablet");
    await expect(
      auth.revokeSession("ana", "s-tablet"),
    ).resolves.toBeUndefined();
  });

  it("cerrar las demás deja esta y cuenta solo las que seguían vigentes", async () => {
    const { auth, base, desconectar } = servicio();
    expect(await auth.revokeAll("ana", "s-actual")).toBe(1);
    expect(
      base.sesiones.find((s) => s.id === "s-actual")?.revokedAt,
    ).toBeNull();
    // La vencida también se marca, para limpiar su token.
    expect(
      base.sesiones.find((s) => s.id === "s-vieja")?.revokedAt,
    ).not.toBeNull();
    expect(
      base
        .tokens()
        .map((t) => t.sessionId)
        .sort(),
    ).toEqual(["s-actual", "s-beto"]);
    expect(desconectar).toHaveBeenCalledWith("d-tablet");
    expect(desconectar).not.toHaveBeenCalledWith("d-actual");
    expect(await auth.revokeAll("ana", "s-actual")).toBe(0);
  });

  it("restablecer (sin excepción) cierra todas, y salir limpia la propia", async () => {
    const { auth, base, desconectar } = servicio();
    await auth.revokeAll("ana");
    expect(
      base.sesiones
        .filter((s) => s.memberId === "ana")
        .every((s) => s.revokedAt),
    ).toBe(true);
    expect(desconectar).toHaveBeenCalledWith("d-actual");

    const otro = servicio();
    await otro.auth.logout("s-beto");
    expect(otro.base.tokens().some((t) => t.sessionId === "s-beto")).toBe(
      false,
    );
    expect(otro.desconectar).toHaveBeenCalledWith("d-beto");
  });
});

describe("canal en tiempo real", () => {
  it("desconectar cierra el canal de ese teléfono y deja de entregarle", () => {
    const hub = new ChatHub();
    const a: string[] = [];
    const b: string[] = [];
    let aTermino = false;
    hub.conectar("ana", "d1").subscribe({
      next: (e) => a.push(e.type),
      complete: () => (aTermino = true),
    });
    const sub2 = hub.conectar("ana", "d2").subscribe((e) => b.push(e.type));

    hub.desconectar("d1");
    expect(aTermino).toBe(true);
    expect(hub.conectado("d1")).toBe(false);
    expect(hub.conectado("d2")).toBe(true);

    hub.aMiembro("ana", { type: "chat", data: {} });
    expect(a).toEqual([]);
    expect(b).toEqual(["chat"]);

    // Desconectar algo que no está abierto no falla.
    expect(() => hub.desconectar("nada")).not.toThrow();
    sub2.unsubscribe();
    expect(hub.conectado("d2")).toBe(false);
  });
});
