import { ConflictException } from "@nestjs/common";
import type { DataSource, Repository } from "typeorm";

import type { CloudinaryService } from "../cloudinary/cloudinary.service";
import { FeedService } from "./feed.service";
import type { MemberNotificationsService } from "./member-notifications.service";
import {
  PostKind,
  PostVisibility,
  type Member,
  type MemberComment,
  type MemberPost,
  type MemberReport,
} from "./members.entities";
import type { MembersService } from "./members.service";

const ANA = { id: "ana", churchId: "iglesia-1", displayName: "Ana" } as Member;
const ID = "11111111-0000-4000-8000-000000000001";
const PETICION = "22222222-0000-4000-8000-000000000002";

/**
 * El muro con la base, Cloudinary y las notificaciones de mentiras. `existente`
 * es lo que devuelve la búsqueda por id (lo que ya guardó un envío anterior).
 */
function muro(opts: {
  existente?: () => Array<Record<string, unknown>>;
  insertar?: () => unknown;
  comentario?: Partial<MemberComment> | null;
}) {
  const subir = jest.fn(() =>
    Promise.resolve({ secure_url: "https://x/f.jpg", public_id: "f1" }),
  );
  const borrar = jest.fn(() => Promise.resolve());
  const insert = jest.fn(() => Promise.resolve(opts.insertar?.()));
  const query = jest.fn((sql: string) => {
    if (sql.includes(`FROM member_posts WHERE id = $1`))
      return Promise.resolve(opts.existente?.() ?? []);
    return Promise.reject(new Error(`Consulta no prevista: ${sql}`));
  });
  const transaction = jest.fn();
  const comments = {
    findOne: jest.fn(() => Promise.resolve(opts.comentario ?? null)),
  };
  const feed = new FeedService(
    { insert } as unknown as Repository<MemberPost>,
    comments as unknown as Repository<MemberComment>,
    {} as Repository<MemberReport>,
    { query, transaction } as unknown as DataSource,
    { uploadToFolder: subir, delete: borrar } as unknown as CloudinaryService,
    {} as MembersService,
    { notify: jest.fn() } as unknown as MemberNotificationsService,
  );
  const detalle = jest
    .spyOn(feed, "detail")
    .mockImplementation((_v, id) => Promise.resolve({ id } as never));
  return { feed, subir, borrar, insert, transaction, detalle };
}

const publicacion = (id?: string) => ({
  id,
  kind: PostKind.POST as const,
  body: "Gracias por el culto",
  visibility: PostVisibility.CHURCH,
  images: [Buffer.from("foto")],
});

describe("publicar con el id del teléfono", () => {
  it("un reintento devuelve la misma publicación sin subir fotos de nuevo", async () => {
    const m = muro({
      existente: () => [{ authorId: "ana", kind: "POST", parentId: null }],
    });
    await expect(m.feed.create(ANA, publicacion(ID))).resolves.toEqual({
      id: ID,
    });
    expect(m.subir).not.toHaveBeenCalled();
    expect(m.insert).not.toHaveBeenCalled();
  });

  it("el mismo id de otra persona responde 409 antes de subir nada", async () => {
    const m = muro({
      existente: () => [{ authorId: "beto", kind: "POST", parentId: null }],
    });
    await expect(m.feed.create(ANA, publicacion(ID))).rejects.toBeInstanceOf(
      ConflictException,
    );
    expect(m.subir).not.toHaveBeenCalled();
  });

  it("la primera vez guarda con ese id", async () => {
    const m = muro({ existente: () => [] });
    await m.feed.create(ANA, publicacion(ID.toUpperCase()));
    expect(m.subir).toHaveBeenCalledTimes(1);
    expect(m.insert).toHaveBeenCalledWith(
      expect.objectContaining({ id: ID, authorId: "ana" }),
    );
  });

  it("sin id del teléfono, el servidor pone uno", async () => {
    const m = muro({});
    await m.feed.create(ANA, publicacion());
    const [[fila]] = m.insert.mock.calls as unknown as Array<[{ id: string }]>;
    expect(fila.id).toMatch(/^[0-9a-f-]{36}$/);
  });

  it("dos envíos a la vez: el que choca borra sus fotos y devuelve la guardada", async () => {
    let guardada = false;
    const m = muro({
      existente: () =>
        guardada ? [{ authorId: "ana", kind: "POST", parentId: null }] : [],
      insertar: () => {
        guardada = true;
        throw Object.assign(new Error("llave repetida"), { code: "23505" });
      },
    });
    await expect(m.feed.create(ANA, publicacion(ID))).resolves.toEqual({
      id: ID,
    });
    expect(m.borrar).toHaveBeenCalledWith("f1", "image");
  });
});

describe("actualizaciones y comentarios con el id del teléfono", () => {
  it("una actualización repetida devuelve la misma y no vuelve a sumar", async () => {
    const m = muro({
      existente: () => [
        { authorId: "ana", kind: "UPDATE", parentId: PETICION },
      ],
    });
    await expect(
      m.feed.addUpdate(ANA, PETICION, "Ya salió del hospital", ID),
    ).resolves.toEqual({ id: ID });
    expect(m.transaction).not.toHaveBeenCalled();
  });

  it("un id usado en otra cosa no sirve para una actualización (409)", async () => {
    const m = muro({
      existente: () => [{ authorId: "ana", kind: "POST", parentId: null }],
    });
    await expect(
      m.feed.addUpdate(ANA, PETICION, "Sigue igual", ID),
    ).rejects.toBeInstanceOf(ConflictException);
  });

  it("un comentario repetido devuelve el mismo; en otra publicación, 409", async () => {
    const comentario = {
      id: ID,
      postId: PETICION,
      authorId: "ana",
      body: "Dios la sane",
      createdAt: new Date(),
    };
    const m = muro({ comentario });
    await expect(
      m.feed.comment(ANA, PETICION, "Dios la sane", ID),
    ).resolves.toMatchObject({ id: ID, body: "Dios la sane", mine: true });
    expect(m.transaction).not.toHaveBeenCalled();

    await expect(
      m.feed.comment(ANA, "33333333-0000-4000-8000-000000000003", "x", ID),
    ).rejects.toBeInstanceOf(ConflictException);
    const ajeno = muro({ comentario: { ...comentario, authorId: "beto" } });
    await expect(
      ajeno.feed.comment(ANA, PETICION, "x", ID),
    ).rejects.toBeInstanceOf(ConflictException);
  });
});
