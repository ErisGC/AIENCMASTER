import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
} from "@nestjs/common";
import type { DataSource } from "typeorm";

import type { CloudinaryService } from "../cloudinary/cloudinary.service";
import { ChatHub, ChatService } from "./chat.service";
import type { MemberNotificationsService } from "./member-notifications.service";
import type { Member } from "./members.entities";

type Manejador = (p: unknown[]) => unknown;

/**
 * Base de mentiras: cada consulta se reconoce por cómo empieza (con los
 * espacios colapsados). Una consulta no prevista hace fallar la prueba, así
 * se nota si el servicio cambió de camino.
 */
function baseFalsa(reglas: Array<[string, Manejador]>) {
  const vistas: Array<{ sql: string; p: unknown[] }> = [];
  const query = jest.fn((sql: string, p: unknown[] = []) => {
    const q = sql.replace(/\s+/g, " ").trim();
    vistas.push({ sql: q, p });
    const regla = reglas.find(([inicio]) => q.startsWith(inicio));
    if (!regla) return Promise.reject(new Error(`Consulta no prevista: ${q}`));
    try {
      return Promise.resolve(regla[1](p));
    } catch (e) {
      return Promise.reject(e instanceof Error ? e : new Error(String(e)));
    }
  });
  const transaction = jest.fn(
    (fn: (t: { query: typeof query }) => Promise<unknown>) => fn({ query }),
  );
  return { db: { query, transaction } as unknown as DataSource, vistas };
}

const yo = {
  id: "aaaaaaaa-0000-4000-8000-000000000001",
  churchId: "iglesia-1",
  displayName: "Xavi",
} as Member;
const OTRO = "bbbbbbbb-0000-4000-8000-000000000002";

/**
 * Consultas comunes de detail(): soy miembro y la lista de chats. El id puede
 * ser una función cuando lo genera el servicio (grupo sin id del teléfono).
 */
function reglasDeDetalle(
  id: string | (() => string),
  kind = "DIRECT",
): Array<[string, Manejador]> {
  const chatId = () => (typeof id === "string" ? id : id());
  return [
    [
      "SELECT cm.role, c.kind FROM chat_members cm",
      () => [{ role: "ADMIN", kind }],
    ],
    [
      "SELECT c.id, c.kind, c.title",
      () => [
        {
          id: chatId(),
          kind,
          mutedFlag: false,
          mutedUntil: null,
          pinned: false,
          archived: false,
          unread: 0,
        },
      ],
    ],
    [
      `SELECT cm."chatId", m.id`,
      () => [
        {
          chatId: chatId(),
          id: yo.id,
          displayName: "Xavi",
          photoUrl: null,
          role: "ADMIN",
        },
      ],
    ],
  ];
}

function servicio(reglas: Array<[string, Manejador]>) {
  const base = baseFalsa(reglas);
  const notify = jest.fn();
  const chat = new ChatService(
    base.db,
    new ChatHub(),
    { notify } as unknown as MemberNotificationsService,
    {} as CloudinaryService,
  );
  return { chat, notify, vistas: base.vistas };
}

const sinBloqueo: Array<[string, Manejador]> = [
  ["SELECT count(*)::int AS n FROM member_blocks", () => [{ n: 0 }]],
  ["SELECT status FROM members WHERE id = $1", () => [{ status: "ACTIVE" }]],
];

describe("abrir un chat directo según la privacidad", () => {
  const conPrivacidad = (messages: string, iglesia: string, existe: boolean) =>
    servicio([
      ...sinBloqueo,
      [
        `SELECT id FROM chats WHERE "directKey" = $1`,
        () => (existe ? [{ id: "c1" }] : []),
      ],
      [
        `SELECT "churchId", privacy FROM members`,
        () => [{ churchId: iglesia, privacy: { messages } }],
      ],
      ["INSERT INTO chats", () => [{ id: "c1" }]],
      ["INSERT INTO chat_members", () => []],
      ...reglasDeDetalle("c1"),
    ]);

  it("NOBODY rechaza un chat nuevo con 403 y un mensaje claro", async () => {
    const { chat } = conPrivacidad("NOBODY", "iglesia-1", false);
    const e = await chat.direct(yo, OTRO).catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ForbiddenException);
    expect((e as ForbiddenException).getResponse()).toEqual({
      code: "MESSAGES_NOT_ALLOWED",
      message: "Esta persona no recibe mensajes nuevos.",
    });
  });

  it("CHURCH deja pasar a los de su iglesia y frena a los demás", async () => {
    await expect(
      conPrivacidad("CHURCH", "iglesia-1", false).chat.direct(yo, OTRO),
    ).resolves.toMatchObject({ id: "c1" });
    await expect(
      conPrivacidad("CHURCH", "iglesia-2", false).chat.direct(yo, OTRO),
    ).rejects.toBeInstanceOf(ForbiddenException);
  });

  it("si ya hablaban, el chat sigue abriendo aunque ahora diga NOBODY", async () => {
    const { chat, vistas } = conPrivacidad("NOBODY", "iglesia-2", true);
    await expect(chat.direct(yo, OTRO.toUpperCase())).resolves.toMatchObject({
      id: "c1",
    });
    // La llave del chat directo se arma en minúsculas.
    const llave = vistas.find((v) => v.sql.startsWith("SELECT id FROM chats"));
    expect(llave?.p[0]).toBe([yo.id, OTRO].sort().join(":"));
  });
});

describe("grupos: a quién se puede meter", () => {
  const ACEPTA = "cccccccc-0000-4000-8000-000000000003";
  const NADIE = "dddddddd-0000-4000-8000-000000000004";
  const SOLO_IGLESIA = "eeeeeeee-0000-4000-8000-000000000005";
  const BLOQUEADO = "ffffffff-0000-4000-8000-000000000006";
  const NO_EXISTE = "99999999-0000-4000-8000-000000000009";
  const filas = [
    {
      id: ACEPTA,
      churchId: "iglesia-2",
      status: "ACTIVE",
      privacy: {},
      blocked: false,
    },
    {
      id: NADIE,
      churchId: "iglesia-1",
      status: "ACTIVE",
      privacy: { groupAdd: "NOBODY" },
      blocked: false,
    },
    {
      id: SOLO_IGLESIA,
      churchId: "iglesia-2",
      status: "ACTIVE",
      privacy: { groupAdd: "CHURCH" },
      blocked: false,
    },
    {
      id: BLOQUEADO,
      churchId: "iglesia-1",
      status: "ACTIVE",
      privacy: {},
      blocked: true,
    },
  ];

  it("crea el grupo con los que aceptan y devuelve los omitidos", async () => {
    let creado = "";
    const { chat, vistas } = servicio([
      [`SELECT m.id, m."churchId", m.status`, () => filas],
      [
        "INSERT INTO chats",
        (p) => {
          creado = String(p[0]);
          return [];
        },
      ],
      ["INSERT INTO chat_members", () => []],
      ...reglasDeDetalle(() => creado, "GROUP"),
    ]);
    const r = await chat.createGroup(yo, {
      title: "Jóvenes",
      kind: "GROUP",
      memberIds: [
        ACEPTA,
        NADIE,
        SOLO_IGLESIA,
        BLOQUEADO,
        NO_EXISTE,
        yo.id,
        ACEPTA,
      ],
    });
    expect(r.skipped).toEqual([NADIE, SOLO_IGLESIA, BLOQUEADO, NO_EXISTE]);
    // Sin id del teléfono, el servidor genera uno (uuid v4).
    expect(r.id).toMatch(/^[0-9a-f-]{36}$/);
    const insercion = vistas.find((v) =>
      v.sql.startsWith(
        `INSERT INTO chat_members ("chatId", "memberId") SELECT`,
      ),
    );
    expect(insercion?.p[1]).toEqual([ACEPTA]);
  });

  it("un reintento con el mismo id devuelve el mismo grupo sin crear otro", async () => {
    const id = "12345678-0000-4000-8000-000000000010";
    const { chat, vistas } = servicio([
      [
        `SELECT kind, "createdById" FROM chats`,
        () => [{ kind: "GROUP", createdById: yo.id }],
      ],
      ...reglasDeDetalle(id, "GROUP"),
    ]);
    const r = await chat.createGroup(yo, {
      id,
      title: "Jóvenes",
      kind: "GROUP",
      memberIds: [ACEPTA],
    });
    expect(r.id).toBe(id);
    expect(r.skipped).toEqual([ACEPTA]);
    expect(vistas.some((v) => v.sql.startsWith("INSERT"))).toBe(false);
  });

  it("el id de un grupo ajeno no se puede reusar (409)", async () => {
    const { chat } = servicio([
      [
        `SELECT kind, "createdById" FROM chats`,
        () => [{ kind: "GROUP", createdById: OTRO }],
      ],
    ]);
    await expect(
      chat.createGroup(yo, {
        id: "12345678-0000-4000-8000-000000000011",
        title: "Otro",
        kind: "GROUP",
        memberIds: [],
      }),
    ).rejects.toBeInstanceOf(ConflictException);
  });

  it("si dos reintentos chocan (23505), gana el que ya quedó guardado", async () => {
    const id = "12345678-0000-4000-8000-000000000012";
    let creado = false;
    const { chat } = servicio([
      [
        `SELECT kind, "createdById" FROM chats`,
        () => (creado ? [{ kind: "GROUP", createdById: yo.id }] : []),
      ],
      [`SELECT m.id, m."churchId", m.status`, () => filas],
      [
        "INSERT INTO chats",
        () => {
          creado = true;
          throw Object.assign(new Error("duplicada"), { code: "23505" });
        },
      ],
      ...reglasDeDetalle(id, "GROUP"),
    ]);
    const r = await chat.createGroup(yo, {
      id,
      title: "Jóvenes",
      kind: "GROUP",
      memberIds: [ACEPTA],
    });
    expect(r.id).toBe(id);
  });
});

describe("fijar chats", () => {
  const conFijados = (n: number, yaFijado = false) =>
    servicio([
      [
        "SELECT cm.role, c.kind FROM chat_members cm",
        () => [{ role: "MEMBER", kind: "DIRECT" }],
      ],
      ["SELECT pg_advisory_xact_lock", () => [{}]],
      [
        `SELECT "pinnedAt" FROM chat_members`,
        () => [{ pinnedAt: yaFijado ? new Date() : null }],
      ],
      ["SELECT count(*)::int AS n FROM chat_members", () => [{ n }]],
      [`UPDATE chat_members SET "pinnedAt"`, () => []],
    ]);

  it("hasta tres; el cuarto responde 400 con el mensaje", async () => {
    await expect(conFijados(2).chat.setPinned(yo, "c1", true)).resolves.toEqual(
      {
        pinned: true,
      },
    );
    const e = await conFijados(3)
      .chat.setPinned(yo, "c1", true)
      .catch((x: unknown) => x);
    expect(e).toBeInstanceOf(BadRequestException);
    expect((e as BadRequestException).message).toBe(
      "Puedes fijar hasta 3 chats.",
    );
  });

  it("fijar uno que ya estaba fijado no falla ni lo mueve", async () => {
    const { chat, vistas } = conFijados(3, true);
    await expect(chat.setPinned(yo, "c1", true)).resolves.toEqual({
      pinned: true,
    });
    expect(
      vistas.some((v) =>
        v.sql.startsWith(`UPDATE chat_members SET "pinnedAt"`),
      ),
    ).toBe(false);
  });
});

describe("enviar: silencio, archivo y reintentos", () => {
  const Y = "yoli";
  const Z = "zoe";
  const reglasEnvio = (insertar: Manejador, yaEnviado: () => unknown[]) =>
    servicio([
      [
        "SELECT cm.role, c.kind FROM chat_members cm",
        () => [{ role: "ADMIN", kind: "GROUP" }],
      ],
      [`SELECT "createdAt" FROM chat_messages`, () => yaEnviado()],
      [
        `SELECT "memberId", muted, "mutedUntil" FROM chat_members`,
        () => [
          { memberId: yo.id, muted: false, mutedUntil: null },
          {
            memberId: Y,
            muted: true,
            mutedUntil: new Date(Date.now() - 60_000),
          },
          {
            memberId: Z,
            muted: true,
            mutedUntil: new Date(Date.now() + 3_600_000),
          },
        ],
      ],
      [
        `SELECT d.id, d."memberId" FROM member_devices d`,
        () => [
          { id: "dev-y", memberId: Y },
          { id: "dev-z", memberId: Z },
        ],
      ],
      ["INSERT INTO chat_messages", insertar],
      ["INSERT INTO chat_envelopes", () => []],
      ["INSERT INTO chat_receipts", () => []],
      [`UPDATE chats SET "lastMessageAt"`, () => []],
      [`UPDATE chat_members SET "archivedAt" = NULL`, () => []],
      [
        "SELECT kind, title FROM chats",
        () => [{ kind: "GROUP", title: "Jóvenes" }],
      ],
    ]);
  const sobres = [
    { deviceId: "dev-y", ciphertext: "x" },
    { deviceId: "dev-z", ciphertext: "y" },
  ];

  it("no hay push para quien silenció el chat (el silencio vencido ya no cuenta)", async () => {
    const { chat, notify, vistas } = reglasEnvio(
      () => [{ createdAt: new Date() }],
      () => [],
    );
    const r = await chat.send(yo, "dev-x", "g1", "m1", sobres);
    expect(r.duplicate).toBe(false);
    expect(notify).toHaveBeenCalledTimes(1);
    expect(notify).toHaveBeenCalledWith(
      { memberIds: [Y] },
      expect.objectContaining({ category: "GROUPS", inbox: false }),
    );
    // Y el chat sale del archivo de quienes lo reciben (no del mío).
    const desarchivar = vistas.find((v) =>
      v.sql.startsWith(`UPDATE chat_members SET "archivedAt" = NULL`),
    );
    expect(desarchivar?.p).toEqual(["g1", yo.id]);
  });

  it("dos envíos del mismo mensaje a la vez: el segundo responde duplicate", async () => {
    let guardado = false;
    const { chat, notify } = reglasEnvio(
      () => {
        guardado = true;
        throw Object.assign(new Error("llave repetida"), { code: "23505" });
      },
      () => (guardado ? [{ createdAt: new Date() }] : []),
    );
    const r = await chat.send(yo, "dev-x", "g1", "m1", sobres);
    expect(r.duplicate).toBe(true);
    expect(notify).not.toHaveBeenCalled();
  });

  it("dos sobres para el mismo teléfono se rechazan con 400", async () => {
    const { chat } = reglasEnvio(
      () => [],
      () => [],
    );
    await expect(
      chat.send(yo, "dev-x", "g1", "m1", [sobres[0], sobres[0], sobres[1]]),
    ).rejects.toBeInstanceOf(BadRequestException);
  });
});
