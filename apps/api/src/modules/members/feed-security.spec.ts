import {
  BadRequestException,
  ForbiddenException,
  NotFoundException,
} from "@nestjs/common";
import type { DataSource, Repository } from "typeorm";

import type { CloudinaryService } from "../cloudinary/cloudinary.service";
import { FeedService, MAX_ACTUALIZACIONES } from "./feed.service";
import {
  MemberNotificationsService,
  type FcmService,
} from "./member-notifications.service";
import {
  PostKind,
  PostVisibility,
  ReportTarget,
  type Member,
  type MemberComment,
  type MemberNotification,
  type MemberPost,
  type MemberPushToken,
  type MemberReport,
} from "./members.entities";

const ANA = { id: "ana", churchId: "iglesia-1", displayName: "Ana" } as Member;
const BETO = {
  id: "beto",
  churchId: "iglesia-2",
  displayName: "Beto",
} as Member;
const PETICION = "22222222-0000-4000-8000-000000000002";

type Manejador = (sql: string, p: unknown[]) => unknown;

function muro(opts: {
  consultas?: Array<[string, Manejador]>;
  padre?: Partial<MemberPost> | null;
}) {
  const vistas: Array<{ sql: string; p: unknown[] }> = [];
  const query = jest.fn((sql: string, p: unknown[] = []) => {
    const q = sql.replace(/\s+/g, " ").trim();
    vistas.push({ sql: q, p });
    const r = (opts.consultas ?? []).find(([inicio]) => q.includes(inicio));
    if (!r) return Promise.reject(new Error(`Consulta no prevista: ${q}`));
    return Promise.resolve(r[1](q, p));
  });
  const insert = jest.fn(() => Promise.resolve());
  const increment = jest.fn(() => Promise.resolve());
  const transaction = jest.fn((fn: (t: unknown) => Promise<unknown>) =>
    fn({ insert, increment }),
  );
  const posts = {
    findOne: jest.fn(() => Promise.resolve(opts.padre ?? null)),
    update: jest.fn(() => Promise.resolve()),
    decrement: jest.fn(() => Promise.resolve()),
  };
  const reports = {
    create: jest.fn((x: object) => x),
    save: jest.fn(() => Promise.resolve()),
  };
  const notify = jest.fn();
  const feed = new FeedService(
    posts as unknown as Repository<MemberPost>,
    {} as Repository<MemberComment>,
    reports as unknown as Repository<MemberReport>,
    { query, transaction } as unknown as DataSource,
    {
      delete: jest.fn(() => Promise.resolve()),
    } as unknown as CloudinaryService,
    { notify } as unknown as MemberNotificationsService,
  );
  jest
    .spyOn(feed, "detail")
    .mockImplementation((_v, id) => Promise.resolve({ id } as never));
  return { feed, vistas, notify, posts, reports, insert };
}

const peticion = (extra: Partial<MemberPost> = {}): Partial<MemberPost> => ({
  id: PETICION,
  authorId: ANA.id,
  churchId: ANA.churchId,
  kind: PostKind.PRAYER,
  body: "Salud de mi mamá",
  visibility: PostVisibility.CHURCH,
  hiddenAt: null,
  deletedAt: null,
  updateCount: 0,
  media: [],
  ...extra,
});

describe("peticiones borradas u ocultadas y sus actualizaciones (S35)", () => {
  it("el muro exige que la petición de cada actualización siga viva y visible", async () => {
    const { feed, vistas } = muro({
      consultas: [["FROM member_posts p", () => []]],
    });
    await feed.feed({ memberId: "beto", churchId: "iglesia-2" }, {});
    const sql = vistas[0].sql;
    expect(sql).toContain(
      `(p."parentId" IS NULL OR parent."deletedAt" IS NULL)`,
    );
    expect(sql).toContain(
      `(p."parentId" IS NULL OR parent."hiddenAt" IS NULL)`,
    );
  });

  it("una petición ocultada por un moderador no admite actualizaciones", async () => {
    const { feed, insert, notify } = muro({
      padre: peticion({ hiddenAt: new Date() }),
    });
    await expect(
      feed.addUpdate(ANA, PETICION, "Sigue igual"),
    ).rejects.toBeInstanceOf(ForbiddenException);
    expect(insert).not.toHaveBeenCalled();
    expect(notify).not.toHaveBeenCalled();
  });

  it(`con ${MAX_ACTUALIZACIONES} actualizaciones ya no se agregan más`, async () => {
    const { feed, insert } = muro({
      padre: peticion({ updateCount: MAX_ACTUALIZACIONES }),
    });
    await expect(feed.addUpdate(ANA, PETICION, "Otra")).rejects.toBeInstanceOf(
      BadRequestException,
    );
    expect(insert).not.toHaveBeenCalled();
  });

  it("borrar la petición borra también sus actualizaciones", async () => {
    const { feed, vistas } = muro({
      padre: peticion(),
      consultas: [
        [
          `UPDATE member_posts SET "deletedAt" = now() WHERE "parentId"`,
          () => [],
        ],
      ],
    });
    await feed.remove(ANA, PETICION);
    expect(vistas.map((v) => v.p)).toEqual([[PETICION]]);
  });

  it("el detalle trae las actualizaciones más recientes, con tope", async () => {
    const { feed, vistas } = muro({
      consultas: [
        [
          "WHERE p.id = $3",
          () => [{ id: PETICION, authorId: "ana", media: [] }],
        ],
        [`WHERE p."parentId" = $3`, () => []],
        ["FROM member_comments k", () => []],
        ["FROM member_post_prayers x", () => []],
      ],
    });
    (feed.detail as jest.Mock).mockRestore();
    await feed.detail({ memberId: "beto", churchId: "iglesia-1" }, PETICION);
    const act = vistas.find((v) => v.sql.includes(`p."parentId" = $3`));
    expect(act?.sql).toContain(
      `ORDER BY p."createdAt" DESC LIMIT ${MAX_ACTUALIZACIONES}`,
    );
    // Quiénes oran: sin bloqueos en ningún sentido y solo cuentas activas (S64).
    const orando = vistas.find((v) =>
      v.sql.startsWith(
        `SELECT m.id, m."displayName", m."photoUrl" FROM member_post_prayers x`,
      ),
    );
    expect(orando?.sql).toContain("member_blocks");
    expect(orando?.sql).toContain(`m.status = 'ACTIVE'`);
    expect(orando?.p).toEqual([PETICION, "beto"]);
  });
});

describe("avisos de una actualización (S64)", () => {
  const conPadre = (visibility: PostVisibility) =>
    muro({
      padre: peticion({ visibility }),
      consultas: [["FROM member_post_prayers x", () => [{ memberId: "caro" }]]],
    });

  it("solo a quien ora, no tiene bloqueo con la autora y la puede ver", async () => {
    const { feed, vistas, notify } = conPadre(PostVisibility.CHURCH);
    await feed.addUpdate(ANA, PETICION, "Ya salió de cuidados intensivos");
    const q = vistas.find((v) => v.sql.includes("FROM member_post_prayers x"));
    expect(q?.sql).toContain("member_blocks");
    expect(q?.sql).toContain(`m."churchId" = $3`);
    expect(q?.p).toEqual([PETICION, ANA.id, ANA.churchId]);
    expect(notify).toHaveBeenCalledWith(
      { memberIds: ["caro"] },
      expect.objectContaining({ title: "Actualización de: Salud de mi mamá" }),
      ANA.id,
    );
  });

  it("una petición confidencial no avisa a nadie más", async () => {
    const { feed, vistas, notify } = conPadre(PostVisibility.PASTORS);
    await feed.addUpdate(ANA, PETICION, "Gracias");
    expect(vistas.some((v) => v.sql.includes("member_post_prayers"))).toBe(
      false,
    );
    expect(notify).toHaveBeenCalledWith(
      { memberIds: [] },
      expect.anything(),
      ANA.id,
    );
  });
});

describe("amén y orar avisan una sola vez (S33)", () => {
  it("quitar y volver a poner no manda otro push", async () => {
    const { feed, notify } = muro({
      consultas: [
        [
          "WHERE p.id = $3",
          () => [
            {
              id: PETICION,
              authorId: "ana",
              kind: "POST",
              body: "Gracias",
              parentId: null,
            },
          ],
        ],
        ["INSERT INTO member_post_reactions", () => [{ x: 1 }]],
        ["DELETE FROM member_post_reactions", () => [[{ x: 1 }], 1]],
        [`UPDATE member_posts SET "amenCount"`, () => []],
        [`SELECT p."prayerCount"`, () => [{ prayerCount: 0, amenCount: 1 }]],
      ],
    });
    for (let i = 0; i < 10; i++) {
      await feed.amen(BETO, PETICION, true);
      await feed.amen(BETO, PETICION, false);
    }
    expect(notify).toHaveBeenCalledTimes(1);
  });
});

describe("denunciar a alguien bloqueado o suspendido (S34)", () => {
  const conPersona = (fila: object | null) =>
    muro({ consultas: [[`SELECT m."churchId"`, () => (fila ? [fila] : [])]] });

  it("se puede, aunque haya un bloqueo: la iglesia sale de su cuenta", async () => {
    const { feed, reports } = conPersona({
      churchId: "iglesia-2",
      compartenChat: true,
    });
    await feed.report(ANA, {
      targetType: ReportTarget.MEMBER,
      targetId: BETO.id,
      reason: "ACOSO",
    });
    expect(reports.save).toHaveBeenCalledWith(
      expect.objectContaining({ churchId: "iglesia-2", targetId: BETO.id }),
    );
  });

  it("un mensaje solo lo denuncia quien comparte un chat con esa persona", async () => {
    const { feed, reports } = conPersona({
      churchId: "iglesia-2",
      compartenChat: false,
    });
    await expect(
      feed.report(ANA, {
        targetType: ReportTarget.MESSAGE,
        targetId: BETO.id,
        reason: "ACOSO",
      }),
    ).rejects.toBeInstanceOf(NotFoundException);
    expect(reports.save).not.toHaveBeenCalled();
  });

  it("no puedo denunciarme a mí mismo", async () => {
    const { feed } = conPersona(null);
    await expect(
      feed.report(ANA, {
        targetType: ReportTarget.MEMBER,
        targetId: ANA.id,
        reason: "OTRO",
      }),
    ).rejects.toBeInstanceOf(BadRequestException);
  });
});

describe("cursor inválido (S57)", () => {
  it("en las notificaciones también: 400, no 500", async () => {
    interface Consulta {
      where: jest.Mock<Consulta>;
      orderBy: jest.Mock<Consulta>;
      limit: jest.Mock<Consulta>;
      andWhere: jest.Mock<Consulta>;
      getMany: jest.Mock<Promise<unknown[]>>;
    }
    const qb = {} as Consulta;
    qb.where = jest.fn(() => qb);
    qb.orderBy = jest.fn(() => qb);
    qb.limit = jest.fn(() => qb);
    qb.andWhere = jest.fn(() => qb);
    qb.getMany = jest.fn(() => Promise.resolve([]));
    const s = new MemberNotificationsService(
      {
        createQueryBuilder: () => qb,
      } as unknown as Repository<MemberNotification>,
      {} as Repository<MemberPushToken>,
      {} as Repository<Member>,
      {} as DataSource,
      {} as FcmService,
    );
    await expect(s.list("ana", "basura")).rejects.toBeInstanceOf(
      BadRequestException,
    );
    expect(qb.getMany).not.toHaveBeenCalled();
    await expect(s.list("ana", "2026-11-30T10:00:00Z")).resolves.toEqual([]);
  });

  it("responde 400 sin llegar a la base", async () => {
    const { feed, vistas } = muro({});
    await expect(
      feed.feed(
        { memberId: "ana", churchId: "iglesia-1" },
        { before: "basura" },
      ),
    ).rejects.toBeInstanceOf(BadRequestException);
    expect(vistas).toHaveLength(0);
  });
});
