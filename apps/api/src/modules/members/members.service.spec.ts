import { NotFoundException } from "@nestjs/common";
import type { DataSource, Repository } from "typeorm";

import type { CloudinaryService } from "../cloudinary/cloudinary.service";
import type { Church } from "../churches/church.entity";
import {
  MemberStatus,
  type Member,
  type MemberBlock,
} from "./members.entities";
import { MembersService, publicProfileOf } from "./members.service";

const viewer = { memberId: "yo", churchId: "iglesia-1" };
const base = {
  id: "otro",
  displayName: "Otro",
  photoUrl: null,
  bio: null,
  churchId: "iglesia-2",
  phone: "3001112233",
  email: "otro@prueba.co",
  birthday: "1990-03-14",
  privacy: {},
};
const rel = {
  status: MemberStatus.ACTIVE,
  blocked: false,
  directChat: false,
  mutedByMe: false,
};

describe("perfil público con lo que se le puede ofrecer", () => {
  it("por defecto se le puede escribir y meter a un grupo", () => {
    expect(publicProfileOf(base, "Betania", viewer, rel)).toMatchObject({
      canMessage: true,
      canAddToGroup: true,
      mutedByMe: false,
      phone: null, // de otra iglesia y por defecto solo la iglesia lo ve
    });
  });

  it("respeta su privacidad de mensajes y grupos", () => {
    const p = publicProfileOf(
      { ...base, privacy: { messages: "CHURCH", groupAdd: "NOBODY" } },
      "Betania",
      viewer,
      { ...rel, mutedByMe: true },
    );
    expect(p).toMatchObject({
      canMessage: false,
      canAddToGroup: false,
      mutedByMe: true,
    });
    // Si ya hablaban, el chat sigue.
    expect(
      publicProfileOf(
        { ...base, privacy: { messages: "NOBODY" } },
        "Betania",
        viewer,
        { ...rel, directChat: true },
      ).canMessage,
    ).toBe(true);
  });

  it("bloqueado, suspendido o yo mismo: nada que ofrecer", () => {
    for (const r of [
      { ...rel, blocked: true },
      { ...rel, status: MemberStatus.SUSPENDED },
    ]) {
      expect(publicProfileOf(base, "B", viewer, r)).toMatchObject({
        canMessage: false,
        canAddToGroup: false,
      });
    }
    expect(
      publicProfileOf({ ...base, id: "yo" }, "B", viewer, rel),
    ).toMatchObject({ canMessage: false, canAddToGroup: false });
  });
});

describe("guardar ajustes sin pisar lo anterior", () => {
  it("mezcla con lo guardado ahora, no con la copia vieja de la guardia", async () => {
    // La guardia cargó la cuenta antes de que otro PUT guardara phone y messages.
    const viejo = {
      id: "yo",
      churchId: "iglesia-1",
      privacy: {},
      notificationPrefs: {},
    } as unknown as Member;
    const guardado = {
      privacy: { phone: "EVERYONE", messages: "CHURCH" },
      notificationPrefs: { categories: { EVENTS: false } },
    };
    const consultas: Array<{ sql: string; p: unknown[] }> = [];
    const t = {
      query: jest.fn((sql: string, p: unknown[]) => {
        consultas.push({ sql, p });
        return Promise.resolve(
          sql.includes("FOR NO KEY UPDATE") ? [guardado] : [],
        );
      }),
    };
    const db = {
      transaction: jest.fn((fn: (m: typeof t) => Promise<unknown>) => fn(t)),
    };
    const svc = new MembersService(
      {} as Repository<Member>,
      {} as Repository<MemberBlock>,
      {
        findOne: jest.fn(() => Promise.resolve({ name: "Betania" })),
      } as unknown as Repository<Church>,
      db as unknown as DataSource,
      {} as CloudinaryService,
    );

    const r = await svc.updateSettings(viejo, {
      privacy: { directory: false },
      notificationPrefs: { showPreview: false },
    });

    expect(r.privacy).toMatchObject({
      phone: "EVERYONE",
      messages: "CHURCH",
      directory: false,
    });
    expect(r.notificationPrefs.categories.EVENTS).toBe(false);
    expect(r.notificationPrefs.showPreview).toBe(false);
    const update = consultas.find((c) => c.sql.includes("UPDATE members"));
    expect(JSON.parse(update?.p[1] as string)).toMatchObject({
      phone: "EVERYONE",
      messages: "CHURCH",
      directory: false,
    });
  });
});

/**
 * El servicio con la base de mentiras. `otro` es lo que la base dice de la
 * persona a silenciar: su estado y si hay un bloqueo en cualquier sentido.
 * El repositorio dice que la fila existe, como pasa con alguien que bloqueó
 * a quien mira o que está suspendido: existir no basta para silenciarlo.
 */
function silencios(otro: { status: MemberStatus; blocked: boolean } | null) {
  const consultas: Array<{ sql: string; p: unknown[] }> = [];
  const query = jest.fn((sql: string, p: unknown[] = []) => {
    consultas.push({ sql, p });
    if (sql.includes("FROM members m WHERE m.id = $2"))
      return Promise.resolve(otro ? [otro] : []);
    if (sql.includes("INSERT INTO member_mutes")) return Promise.resolve([]);
    if (sql.includes("FROM member_mutes mu")) return Promise.resolve([]);
    return Promise.reject(new Error(`Consulta no prevista: ${sql}`));
  });
  const svc = new MembersService(
    {
      exist: jest.fn(() => Promise.resolve(true)),
    } as unknown as Repository<Member>,
    {} as Repository<MemberBlock>,
    {} as Repository<Church>,
    { query } as unknown as DataSource,
    {} as CloudinaryService,
  );
  const inserto = () =>
    consultas.some((c) => c.sql.includes("INSERT INTO member_mutes"));
  return { svc, consultas, inserto };
}

describe("silenciar no se salta la regla del perfil", () => {
  it("a quien me bloqueó, a un suspendido o a un pendiente responde 404 como su perfil", async () => {
    for (const otro of [
      { status: MemberStatus.ACTIVE, blocked: true },
      { status: MemberStatus.SUSPENDED, blocked: false },
      { status: MemberStatus.PENDING, blocked: false },
      null,
    ]) {
      const s = silencios(otro);
      await expect(s.svc.mute("yo", "otro")).rejects.toBeInstanceOf(
        NotFoundException,
      );
      expect(s.inserto()).toBe(false);
    }
  });

  it("revisa el bloqueo en los dos sentidos con quien mira como $1", async () => {
    const s = silencios({ status: MemberStatus.ACTIVE, blocked: false });
    await expect(s.svc.mute("yo", "otro")).resolves.toEqual({ muted: true });
    const revision = s.consultas.find((c) =>
      c.sql.includes("FROM members m WHERE m.id = $2"),
    );
    expect(revision?.p).toEqual(["yo", "otro"]);
    const sql = revision?.sql.replace(/\s+/g, " ") ?? "";
    expect(sql).toContain(`x."blockerId" = $1 AND x."blockedId" = m.id`);
    expect(sql).toContain(`x."blockerId" = m.id AND x."blockedId" = $1`);
    expect(s.inserto()).toBe(true);
  });

  it("la lista de silenciados deja fuera a quien no está activo o tiene un bloqueo", async () => {
    const s = silencios(null);
    await s.svc.listMuted(viewer);
    const lista = s.consultas.find((c) =>
      c.sql.includes("FROM member_mutes mu"),
    );
    expect(lista?.p).toEqual(["yo"]);
    // Solo el WHERE de la consulta: PERFIL también nombra status y bloqueos,
    // pero como columnas, no como filtro.
    const where = (lista?.sql ?? "")
      .replace(/\s+/g, " ")
      .split(`WHERE mu."muterId" = $1`)[1];
    expect(where).toContain(`m.status = 'ACTIVE'`);
    expect(where).toMatch(/AND NOT EXISTS \(SELECT 1 FROM member_blocks x/);
    expect(where).toContain(`x."blockerId" = $1 AND x."blockedId" = m.id`);
    expect(where).toContain(`x."blockerId" = m.id AND x."blockedId" = $1`);
  });
});

describe("directorio y borrar la cuenta (S57, S32)", () => {
  const conBase = (respuesta: (sql: string) => unknown[] = () => []) => {
    const query = jest.fn((...[sql]: [string, unknown[]?]) =>
      Promise.resolve(respuesta(sql)),
    );
    const nube = {
      delete: jest.fn(() => Promise.resolve()),
      deletePrivateDocument: jest.fn(() => Promise.resolve()),
    };
    const members = { delete: jest.fn(() => Promise.resolve()) };
    const svc = new MembersService(
      members as unknown as Repository<Member>,
      {} as Repository<MemberBlock>,
      {} as Repository<Church>,
      { query } as unknown as DataSource,
      nube as unknown as CloudinaryService,
    );
    return { svc, query, nube, members };
  };

  it("un offset raro (Infinity, 1e21, 1.5, negativo) nunca llega crudo a Postgres", async () => {
    const casos: Array<[number, number]> = [
      [Infinity, 0],
      [Number.NaN, 0],
      [1e21, 10_000],
      [1.5, 1],
      [-5, 0],
      [80, 80],
    ];
    for (const [pedido, esperado] of casos) {
      const { svc, query } = conBase();
      await svc.directory(
        { memberId: "yo", churchId: "iglesia-1" },
        { offset: pedido },
      );
      const p = query.mock.calls[0][1] as unknown[];
      expect(p[p.length - 1]).toBe(esperado);
    }
  });

  it("al borrar la cuenta se borran también sus archivos cifrados del chat", async () => {
    const { svc, nube, members } = conBase((sql) =>
      sql.includes("FROM chat_media")
        ? [{ publicId: "chat-cifrado/1" }, { publicId: "chat-cifrado/2" }]
        : [],
    );
    await svc.deleteAccount({ id: "yo", photoPublicId: null } as Member);
    expect(members.delete).toHaveBeenCalledWith("yo");
    expect(nube.deletePrivateDocument.mock.calls).toEqual([
      ["chat-cifrado/1"],
      ["chat-cifrado/2"],
    ]);
  });
});
