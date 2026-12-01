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
