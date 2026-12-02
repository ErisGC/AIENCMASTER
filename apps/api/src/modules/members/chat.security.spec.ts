import {
  BadRequestException,
  ForbiddenException,
  HttpException,
  NotFoundException,
} from "@nestjs/common";
import { v2 as cloudinary } from "cloudinary";
import type { DataSource } from "typeorm";

import type { CloudinaryService } from "../cloudinary/cloudinary.service";
import { pareceArchivoSinCifrar, urlFirmadaDelChat } from "./chat-media";
import { ChatHub, ChatService, MAX_PRECLAVES } from "./chat.service";
import type { MemberNotificationsService } from "./member-notifications.service";
import type { Member } from "./members.entities";

type Manejador = (p: unknown[]) => unknown;

/** Base de mentiras: cada consulta se reconoce por cómo empieza. */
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
const OTRA = "bbbbbbbb-0000-4000-8000-000000000002";

function servicio(reglas: Array<[string, Manejador]>) {
  const base = baseFalsa(reglas);
  const notify = jest.fn();
  const hub = new ChatHub();
  const nube = {
    uploadPrivateDocument: jest.fn((_b: Buffer, publicId: string) =>
      Promise.resolve({ publicId, bytes: 100 }),
    ),
    deletePrivateDocument: jest.fn(() => Promise.resolve()),
  };
  const chat = new ChatService(
    base.db,
    hub,
    { notify } as unknown as MemberNotificationsService,
    nube as unknown as CloudinaryService,
  );
  return { chat, notify, hub, nube, vistas: base.vistas };
}

const usa = (vistas: Array<{ sql: string }>, inicio: string) =>
  vistas.filter((v) => v.sql.startsWith(inicio)).length;

beforeAll(() => {
  cloudinary.config({
    cloud_name: "demo",
    api_key: "1",
    api_secret: "secreto",
  });
});

describe("teléfono nuevo en la cuenta (S12)", () => {
  const registrar = (creado: boolean) =>
    servicio([
      [
        "INSERT INTO member_devices",
        () => [{ id: "dev-1", identityKey: "ik", creado }],
      ],
      ["SELECT count(*)::int AS n FROM member_prekeys", () => [{ n: 0 }]],
    ]);
  const claves = {
    identityKey: "ik",
    signingKey: "sk",
    signedPreKey: { id: 1, publicKey: "p", signature: "s" },
  };

  it("se le avisa a la dueña con el nombre del teléfono", async () => {
    const { chat, notify } = registrar(true);
    await chat.registerDevice(yo, "s1", claves, "Moto G");
    expect(notify).toHaveBeenCalledWith(
      { memberIds: [yo.id] },
      {
        category: "ACCOUNT",
        title: "Se agregó un teléfono a tu cuenta",
        body: "Se activó el chat en Moto G. Si no fuiste tú, cambia tu contraseña y cierra las demás sesiones.",
        data: { route: "sessions" },
        urgent: false,
      },
    );
  });

  it("renovar las claves del mismo teléfono no avisa", async () => {
    const { chat, notify } = registrar(false);
    await chat.registerDevice(yo, "s1", claves, "Moto G");
    expect(notify).not.toHaveBeenCalled();
  });
});

describe("claves de otros (S62)", () => {
  const reglas = (compartenChat: boolean): Array<[string, Manejador]> => [
    ["SELECT count(*)::int AS n FROM member_blocks", () => [{ n: 0 }]],
    ["SELECT status FROM members WHERE id = $1", () => [{ status: "ACTIVE" }]],
    [
      "SELECT EXISTS (SELECT 1 FROM chat_members a",
      () => [{ ok: compartenChat }],
    ],
    [
      `SELECT d.id AS "deviceId"`,
      () => [
        {
          id: "dev-b",
          deviceId: "dev-b",
          memberId: OTRA,
          identityKey: "ik",
          createdAt: new Date("2026-11-30T10:00:00Z"),
        },
      ],
    ],
    ["DELETE FROM member_prekeys", () => [[{ keyId: 7, publicKey: "opk" }], 1]],
  ];

  it("de alguien con quien no comparto ningún chat: 404 y no se gasta nada", async () => {
    const { chat, vistas } = servicio(reglas(false));
    await expect(chat.bundles(yo, OTRA, "dev-a")).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(usa(vistas, "DELETE FROM member_prekeys")).toBe(0);
  });

  it("con chat compartido: trae createdAt y gasta una preclave por teléfono al día", async () => {
    const { chat, vistas } = servicio(reglas(true));
    const a = await chat.bundles(yo, OTRA, "dev-a");
    expect(a[0]).toMatchObject({
      deviceId: "dev-b",
      createdAt: new Date("2026-11-30T10:00:00Z"),
      oneTimePreKeyId: 7,
    });
    const b = await chat.bundles(yo, OTRA, "dev-a");
    expect(b[0]).toMatchObject({ oneTimePreKeyId: null, oneTimePreKey: null });
    expect(usa(vistas, "DELETE FROM member_prekeys")).toBe(1);
    // Otro teléfono mío sí recibe la suya.
    await chat.bundles(yo, OTRA, "dev-a2");
    expect(usa(vistas, "DELETE FROM member_prekeys")).toBe(2);
  });

  it("las mías (mis otros teléfonos) no piden chat compartido", async () => {
    const { chat, vistas } = servicio(reglas(false));
    await expect(chat.bundles(yo, yo.id, "dev-a")).resolves.toHaveLength(1);
    expect(usa(vistas, "SELECT EXISTS (SELECT 1 FROM chat_members a")).toBe(0);
  });

  it("las preclaves guardadas tienen tope por teléfono", async () => {
    const { chat, vistas } = servicio([
      [
        "SELECT count(*)::int AS n FROM member_prekeys",
        () => [{ n: MAX_PRECLAVES - 2 }],
      ],
      ["INSERT INTO member_prekeys", () => []],
    ]);
    await chat.addPreKeys(
      "dev-a",
      Array.from({ length: 200 }, (_, i) => ({ id: i, publicKey: "k" })),
    );
    expect(usa(vistas, "INSERT INTO member_prekeys")).toBe(2);
  });
});

describe("un bloqueo corta el chat directo que ya existía (S34)", () => {
  const reglas = (bloqueo: number): Array<[string, Manejador]> => [
    [
      "SELECT cm.role, c.kind FROM chat_members cm",
      () => [{ role: "MEMBER", kind: "DIRECT" }],
    ],
    [
      `SELECT "memberId" FROM chat_members WHERE "chatId" = $1 AND "memberId" <> $2`,
      () => [{ memberId: OTRA }],
    ],
    ["SELECT count(*)::int AS n FROM member_blocks", () => [{ n: bloqueo }]],
    [
      `UPDATE chat_receipts r SET "readAt"`,
      () => [[{ messageId: "m1", senderId: OTRA }], 1],
    ],
    ["SELECT privacy FROM members", () => [{ privacy: {} }]],
    [`SELECT r."messageId"`, () => []],
  ];

  it("quien fue bloqueado (o bloqueó) ya no puede escribir: 403 sin guardar ni avisar", async () => {
    const { chat, notify, vistas } = servicio(reglas(1));
    const e = await chat
      .send(yo, "dev-a", "c1", "m1", [{ deviceId: "dev-b", ciphertext: "x" }])
      .catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ForbiddenException);
    expect(vistas.some((v) => v.sql.startsWith("INSERT"))).toBe(false);
    expect(notify).not.toHaveBeenCalled();
  });

  it("al leer, la persona bloqueada no recibe el 'leído' en vivo", async () => {
    const con = servicio(reglas(1));
    const emitir = jest.spyOn(con.hub, "aMiembro");
    await expect(con.chat.read(yo, "c1", "m1")).resolves.toEqual({ read: 1 });
    expect(emitir).not.toHaveBeenCalled();

    const sin = servicio(reglas(0));
    const emitir2 = jest.spyOn(sin.hub, "aMiembro");
    await sin.chat.read(yo, "c1", "m1");
    expect(emitir2).toHaveBeenCalledWith(
      OTRA,
      expect.objectContaining({ type: "receipt" }),
    );
  });
});

describe("archivos del chat (S32)", () => {
  const cifrado = () => {
    const b = Buffer.alloc(64);
    for (let i = 0; i < b.length; i++) b[i] = (i * 73 + 41) % 251;
    return b;
  };
  const reglas = (uso: { bytes: number; n: number }, insertar?: Manejador) =>
    servicio([
      ["SELECT COALESCE(sum(bytes), 0) AS bytes", () => [uso]],
      ["INSERT INTO chat_media", insertar ?? (() => [])],
      ["SELECT cm.role, c.kind FROM chat_members cm", () => []],
    ]);

  it("se guarda como archivo crudo privado, con nombre al azar y URL firmada", async () => {
    const { chat, nube, vistas } = reglas({ bytes: 0, n: 0 });
    const r = await chat.uploadEncrypted(yo.id, cifrado());
    const publicId = nube.uploadPrivateDocument.mock.calls[0][1];
    expect(publicId).toMatch(/^chat-cifrado\/[0-9a-f-]{36}$/);
    expect(r.url).toMatch(
      new RegExp(
        `^https://res\\.cloudinary\\.com/demo/raw/authenticated/s--[^/]+--/v1/${publicId}$`,
      ),
    );
    const fila = vistas.find((v) => v.sql.startsWith("INSERT INTO chat_media"));
    expect(fila?.p).toEqual([publicId.split("/")[1], yo.id, publicId, 64]);
  });

  it("una foto o un video sin cifrar no se aloja", async () => {
    const { chat, nube } = reglas({ bytes: 0, n: 0 });
    const jpeg = Buffer.concat([
      Buffer.from([0xff, 0xd8, 0xff, 0xe0]),
      cifrado(),
    ]);
    await expect(chat.uploadEncrypted(yo.id, jpeg)).rejects.toBeInstanceOf(
      BadRequestException,
    );
    const mp4 = Buffer.concat([Buffer.from("0000ftypisom"), cifrado()]);
    await expect(chat.uploadEncrypted(yo.id, mp4)).rejects.toBeInstanceOf(
      BadRequestException,
    );
    expect(nube.uploadPrivateDocument).not.toHaveBeenCalled();
  });

  it("pasada la cuota del día responde 429", async () => {
    const { chat } = reglas({ bytes: 300 * 1024 * 1024 - 10, n: 3 });
    const e = await chat
      .uploadEncrypted(yo.id, cifrado())
      .catch((x: unknown) => x);
    expect((e as HttpException).getStatus()).toBe(429);
  });

  it("si viene el chat, hay que estar en él", async () => {
    const { chat } = reglas({ bytes: 0, n: 0 });
    await expect(
      chat.uploadEncrypted(yo.id, cifrado(), "c-ajeno"),
    ).rejects.toBeInstanceOf(NotFoundException);
  });

  it("si no se puede anotar, se borra de la nube", async () => {
    const { chat, nube } = reglas({ bytes: 0, n: 0 }, () => {
      throw new Error("sin base");
    });
    await expect(chat.uploadEncrypted(yo.id, cifrado())).rejects.toThrow(
      "sin base",
    );
    expect(nube.deletePrivateDocument).toHaveBeenCalledTimes(1);
  });

  it("lo cifrado (bytes al azar) casi nunca parece un formato conocido", () => {
    let falsos = 0;
    for (let i = 0; i < 5000; i++) {
      const b = Buffer.alloc(32);
      for (let j = 0; j < b.length; j++) b[j] = Math.floor(Math.random() * 256);
      if (pareceArchivoSinCifrar(b)) falsos++;
    }
    // Las firmas más cortas son de 3 bytes: ~1 en 16 millones.
    expect(falsos).toBeLessThanOrEqual(1);
    expect(pareceArchivoSinCifrar(Buffer.from("  <svg onload=x>"))).toBe(true);
    expect(pareceArchivoSinCifrar(Buffer.from("%PDF-1.7 ......."))).toBe(true);
    expect(urlFirmadaDelChat("chat-cifrado/x")).toContain(
      "/raw/authenticated/s--",
    );
  });

  it("los archivos vencidos se borran de la nube y de la tabla", async () => {
    const { chat, nube, vistas } = servicio([
      [
        `SELECT id, "publicId" FROM chat_media`,
        () => [{ id: "a", publicId: "chat-cifrado/a" }],
      ],
      ["DELETE FROM chat_media", () => []],
    ]);
    await expect(chat.limpiarArchivosViejos()).resolves.toBe(1);
    expect(nube.deletePrivateDocument).toHaveBeenCalledWith("chat-cifrado/a");
    expect(usa(vistas, "DELETE FROM chat_media")).toBe(1);
  });
});

describe("respaldo y canales", () => {
  it("descargar el respaldo le avisa a la dueña", async () => {
    const { chat, notify } = servicio([
      [
        `SELECT blob, "updatedAt", version FROM chat_backups`,
        () => [{ blob: "b", version: 1, updatedAt: new Date() }],
      ],
    ]);
    await expect(chat.downloadBackup(yo, "Tableta")).resolves.toMatchObject({
      blob: "b",
    });
    expect(notify).toHaveBeenCalledWith(
      { memberIds: [yo.id] },
      expect.objectContaining({
        category: "ACCOUNT",
        title: "Se descargó tu copia del chat",
      }),
    );
  });

  it("como mucho dos canales en vivo por teléfono: el nuevo cierra el más viejo", () => {
    const hub = new ChatHub();
    const cerrados: number[] = [];
    const subs = [0, 1, 2, 3].map((i) =>
      hub.conectar("ana", "d1").subscribe({ complete: () => cerrados.push(i) }),
    );
    expect(cerrados).toEqual([0, 1]);
    const recibidos: string[] = [];
    hub.conectar("ana", "d1").subscribe((e) => recibidos.push(e.type));
    expect(cerrados).toEqual([0, 1, 2]);
    hub.aDispositivo("d1", { type: "chat", data: {} });
    expect(recibidos).toEqual(["chat"]);
    subs.forEach((s) => s.unsubscribe());
    hub.desconectar("d1");
  });
});
