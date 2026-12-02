import { randomUUID } from "crypto";

import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import { InjectDataSource, InjectRepository } from "@nestjs/typeorm";
import { DataSource, Repository } from "typeorm";

import { CloudinaryService } from "../cloudinary/cloudinary.service";
import { MemberNotificationsService } from "./member-notifications.service";
import {
  Member,
  MemberComment,
  MemberPost,
  MemberReport,
  PostKind,
  PostMedia,
  PostVisibility,
  ReportTarget,
  UrgentStatus,
} from "./members.entities";
import { esDuplicado, filas } from "./members.db";
import { cleanText, fechaDeCursor, summaryOf } from "./members.rules";
import type { Viewer } from "./members.service";

export const MAX_POST_IMAGES = 4;

interface FilaPost {
  id: string;
  authorId: string;
  churchId: string;
  kind: PostKind;
  parentId: string | null;
  body: string;
  visibility: PostVisibility;
  media: PostMedia[];
  urgentStatus: UrgentStatus;
  prayerCount: number;
  amenCount: number;
  commentCount: number;
  updateCount: number;
  hiddenAt: Date | null;
  hiddenReason: string | null;
  editedAt: Date | null;
  createdAt: Date;
  authorName: string;
  authorPhoto: string | null;
  churchName: string;
  parentBody: string | null;
  iPrayed: boolean;
  iAmen: boolean;
}

const SELECT_POST = `
  SELECT p.id, p."authorId", p."churchId", p.kind, p."parentId", p.body, p.visibility,
         p.media, p."urgentStatus", p."prayerCount", p."amenCount", p."commentCount",
         p."updateCount", p."hiddenAt", p."hiddenReason", p."editedAt", p."createdAt",
         a."displayName" AS "authorName", a."photoUrl" AS "authorPhoto",
         c.name AS "churchName", parent.body AS "parentBody",
         EXISTS (SELECT 1 FROM member_post_prayers x WHERE x."postId" = p.id AND x."memberId" = $1) AS "iPrayed",
         EXISTS (SELECT 1 FROM member_post_reactions x WHERE x."postId" = p.id AND x."memberId" = $1) AS "iAmen"
    FROM member_posts p
    JOIN members a ON a.id = p."authorId"
    JOIN churches c ON c.id = p."churchId"
    LEFT JOIN member_posts parent ON parent.id = p."parentId"`;

/**
 * Visibilidad para un hermano ($1 = yo, $2 = mi iglesia), en SQL. Necesita el
 * alias `parent` de SELECT_POST: una actualización sigue a su petición. Si la
 * petición se borró, sus actualizaciones desaparecen para todos; si un
 * moderador la ocultó, solo su autora las sigue viendo. Antes seguían en el
 * muro con el comienzo del motivo borrado u ocultado.
 */
const VISIBLE = `
  p."deletedAt" IS NULL
  AND (p."parentId" IS NULL OR parent."deletedAt" IS NULL)
  AND (
    p."authorId" = $1 OR (
      p."hiddenAt" IS NULL
      AND (p."parentId" IS NULL OR parent."hiddenAt" IS NULL)
      AND (p.visibility = 'ASSOCIATION' OR (p.visibility = 'CHURCH' AND p."churchId" = $2))
      AND p."authorId" NOT IN (
        SELECT "blockedId" FROM member_blocks WHERE "blockerId" = $1
        UNION SELECT "blockerId" FROM member_blocks WHERE "blockedId" = $1)
    )
  )`;

/** Actualizaciones por petición (y las que se muestran en su detalle). */
export const MAX_ACTUALIZACIONES = 100;

/** Un mismo "estoy orando" o "amén" avisa una sola vez en este tiempo. */
const AVISO_REACCION_MS = 6 * 60 * 60 * 1000;

function serializar(r: FilaPost, viewerId: string) {
  return {
    id: r.id,
    kind: r.kind,
    parentId: r.parentId,
    /** "Actualización de: (motivo)". */
    parentSummary: r.parentBody ? summaryOf(r.parentBody) : null,
    body: r.body,
    visibility: r.visibility,
    media: (r.media ?? []).map((m) => ({
      url: m.url,
      width: m.width,
      height: m.height,
    })),
    urgent: r.urgentStatus === UrgentStatus.APPROVED,
    urgentStatus: r.authorId === viewerId ? r.urgentStatus : undefined,
    prayerCount: r.prayerCount,
    amenCount: r.amenCount,
    commentCount: r.commentCount,
    updateCount: r.updateCount,
    iPrayed: r.iPrayed,
    iAmen: r.iAmen,
    mine: r.authorId === viewerId,
    hidden: r.hiddenAt !== null,
    hiddenReason: r.authorId === viewerId ? r.hiddenReason : null,
    edited: r.editedAt !== null,
    createdAt: r.createdAt,
    author: {
      id: r.authorId,
      displayName: r.authorName,
      photoUrl: r.authorPhoto,
      churchId: r.churchId,
      churchName: r.churchName,
    },
  };
}

export type FeedFilter = "all" | "prayers" | "posts" | "church";

/**
 * Quien silencié no sale en el muro ni en urgentes ($1 = yo). No va en
 * VISIBLE: su publicación tiene que seguir abriendo desde un enlace, un aviso
 * o su perfil.
 */
const SIN_SILENCIADOS = `p."authorId" NOT IN (SELECT "mutedId" FROM member_mutes WHERE "muterId" = $1)`;

const ID_EN_USO = "Ese identificador ya está en uso.";

@Injectable()
export class FeedService {
  /** Avisos de reacciones ya enviados: "tipo:post:persona" → cuándo. */
  private readonly avisados = new Map<string, number>();
  private ultimaPodaAvisos = 0;

  constructor(
    @InjectRepository(MemberPost)
    private readonly posts: Repository<MemberPost>,
    @InjectRepository(MemberComment)
    private readonly comments: Repository<MemberComment>,
    @InjectRepository(MemberReport)
    private readonly reports: Repository<MemberReport>,
    @InjectDataSource() private readonly db: DataSource,
    private readonly cloudinary: CloudinaryService,
    private readonly notifications: MemberNotificationsService,
  ) {}

  /* ───────────────────────── Leer ───────────────────────── */

  async feed(
    viewer: Viewer,
    opts: {
      filter?: FeedFilter;
      before?: string;
      authorId?: string;
      limit?: number;
    },
  ) {
    const limit = Math.min(Math.max(opts.limit ?? 20, 1), 50);
    const params: unknown[] = [viewer.memberId, viewer.churchId];
    let where = VISIBLE;
    // En el perfil de alguien (authorId) se ve todo lo suyo aunque esté silenciado.
    if (!opts.authorId) where += ` AND ${SIN_SILENCIADOS}`;
    switch (opts.filter) {
      case "prayers":
        where += ` AND p.kind IN ('PRAYER', 'UPDATE')`;
        break;
      case "posts":
        where += ` AND p.kind = 'POST'`;
        break;
      case "church":
        where += ` AND p."churchId" = $2`;
        break;
    }
    if (opts.authorId) {
      params.push(opts.authorId);
      where += ` AND p."authorId" = $${params.length}`;
    }
    if (opts.before) {
      const antes = fechaDeCursor(opts.before);
      if (!antes) throw new BadRequestException("Fecha no válida.");
      params.push(antes);
      where += ` AND p."createdAt" < $${params.length}`;
    }
    params.push(limit + 1);
    const rows: FilaPost[] = await this.db.query(
      `${SELECT_POST} WHERE ${where} ORDER BY p."createdAt" DESC LIMIT $${params.length}`,
      params,
    );
    return {
      items: rows.slice(0, limit).map((r) => serializar(r, viewer.memberId)),
      hasMore: rows.length > limit,
    };
  }

  /** Peticiones urgentes aprobadas de los últimos 7 días (franja de arriba). */
  async urgent(viewer: Viewer) {
    const rows: FilaPost[] = await this.db.query(
      `${SELECT_POST} WHERE ${VISIBLE} AND ${SIN_SILENCIADOS} AND p.kind = 'PRAYER' AND p."urgentStatus" = 'APPROVED' AND p."hiddenAt" IS NULL
         AND p."urgentDecidedAt" > now() - interval '7 days'
       ORDER BY p."urgentDecidedAt" DESC LIMIT 10`,
      [viewer.memberId, viewer.churchId],
    );
    return rows.map((r) => serializar(r, viewer.memberId));
  }

  private async visiblePost(viewer: Viewer, id: string): Promise<FilaPost> {
    const rows: FilaPost[] = await this.db.query(
      `${SELECT_POST} WHERE p.id = $3 AND ${VISIBLE}`,
      [viewer.memberId, viewer.churchId, id],
    );
    if (!rows[0])
      throw new NotFoundException(
        "Esa publicación no existe o no la puedes ver.",
      );
    return rows[0];
  }

  async detail(viewer: Viewer, id: string) {
    const post = await this.visiblePost(viewer, id);
    const [updates, comments, prayers] = await Promise.all([
      // Las más recientes, con tope (antes se traían todas, sin límite).
      filas<FilaPost>(
        this.db,
        `${SELECT_POST} WHERE p."parentId" = $3 AND ${VISIBLE}
          ORDER BY p."createdAt" DESC LIMIT ${MAX_ACTUALIZACIONES}`,
        [viewer.memberId, viewer.churchId, id],
      ).then((u) => u.reverse()),
      filas<{
        id: string;
        body: string;
        createdAt: Date;
        authorId: string;
        displayName: string;
        photoUrl: string | null;
      }>(
        this.db,
        `SELECT k.id, k.body, k."createdAt", k."authorId", m."displayName", m."photoUrl"
           FROM member_comments k JOIN members m ON m.id = k."authorId"
          WHERE k."postId" = $2 AND (k."hiddenAt" IS NULL OR k."authorId" = $1)
            AND k."authorId" NOT IN (
              SELECT "blockedId" FROM member_blocks WHERE "blockerId" = $1
              UNION SELECT "blockerId" FROM member_blocks WHERE "blockedId" = $1)
          ORDER BY k."createdAt" ASC LIMIT 300`,
        [viewer.memberId, id],
      ),
      // Quiénes están orando (los primeros, para "Ana, Luis y 12 más"). Sin
      // nadie con quien haya un bloqueo, en ningún sentido, y solo cuentas
      // activas.
      filas<{ id: string; displayName: string; photoUrl: string | null }>(
        this.db,
        `SELECT m.id, m."displayName", m."photoUrl" FROM member_post_prayers x
           JOIN members m ON m.id = x."memberId"
          WHERE x."postId" = $1 AND m.status = 'ACTIVE'
            AND m.id NOT IN (
              SELECT "blockedId" FROM member_blocks WHERE "blockerId" = $2
              UNION SELECT "blockerId" FROM member_blocks WHERE "blockedId" = $2)
          ORDER BY x."createdAt" DESC LIMIT 12`,
        [id, viewer.memberId],
      ),
    ]);
    return {
      ...serializar(post, viewer.memberId),
      updates: updates.map((u) => serializar(u, viewer.memberId)),
      comments: comments.map((k) => ({
        id: k.id,
        body: k.body,
        createdAt: k.createdAt,
        mine: k.authorId === viewer.memberId,
        author: {
          id: k.authorId,
          displayName: k.displayName,
          photoUrl: k.photoUrl,
        },
      })),
      praying: prayers,
    };
  }

  /* ───────────────────────── Publicar ───────────────────────── */

  /**
   * ¿Ya existe una publicación con el id que generó el teléfono? Si es mía y
   * del mismo tipo es un reintento (true); si es de otra persona, o de otra
   * cosa, el id no se puede reusar (409).
   */
  private async yaPublicada(
    id: string,
    authorId: string,
    esLaMisma: (p: { kind: PostKind; parentId: string | null }) => boolean,
  ): Promise<boolean> {
    const [p] = await filas<{
      authorId: string;
      kind: PostKind;
      parentId: string | null;
    }>(
      this.db,
      `SELECT "authorId", kind, "parentId" FROM member_posts WHERE id = $1`,
      [id],
    );
    if (!p) return false;
    if (p.authorId !== authorId || !esLaMisma(p))
      throw new ConflictException(ID_EN_USO);
    return true;
  }

  async create(
    author: Member,
    input: {
      /** Id que genera el teléfono para que un reintento no duplique nada. */
      id?: string;
      kind: PostKind.POST | PostKind.PRAYER;
      body: string;
      visibility: PostVisibility;
      requestUrgent?: boolean;
      images?: Buffer[];
    },
  ) {
    const yo = { memberId: author.id, churchId: author.churchId };
    const clientId = input.id?.toLowerCase();
    const esPublicacion = (p: { kind: PostKind; parentId: string | null }) =>
      p.kind !== PostKind.UPDATE && p.parentId === null;
    // Antes de subir fotos: un reintento no debe dejar copias en Cloudinary.
    if (
      clientId &&
      (await this.yaPublicada(clientId, author.id, esPublicacion))
    )
      return this.detail(yo, clientId);

    const body = cleanText(input.body);
    if (!body && !input.images?.length) {
      throw new BadRequestException("Escribe algo antes de publicar.");
    }
    if ((input.images?.length ?? 0) > MAX_POST_IMAGES) {
      throw new BadRequestException(
        `Hasta ${MAX_POST_IMAGES} fotos por publicación.`,
      );
    }
    if (input.requestUrgent && input.kind !== PostKind.PRAYER) {
      throw new BadRequestException(
        "Solo una petición de oración puede ser urgente.",
      );
    }
    if (input.requestUrgent && input.visibility === PostVisibility.PASTORS) {
      throw new BadRequestException(
        "Una petición confidencial no se puede anunciar como urgente.",
      );
    }

    const media: PostMedia[] = [];
    for (const img of input.images ?? []) {
      const r = await this.cloudinary.uploadToFolder(img, "member-posts");
      media.push({
        url: r.secure_url,
        publicId: r.public_id,
        width: null,
        height: null,
      });
    }

    const id = clientId ?? randomUUID();
    try {
      // insert y no save: save con un id dado actualizaría la fila si otra
      // petición ya la creó, aunque fuera de otra persona.
      await this.posts.insert({
        id,
        authorId: author.id,
        churchId: author.churchId,
        kind: input.kind,
        parentId: null,
        body,
        visibility: input.visibility,
        media,
        urgentStatus: input.requestUrgent
          ? UrgentStatus.REQUESTED
          : UrgentStatus.NONE,
      });
    } catch (e) {
      if (!clientId || !esDuplicado(e)) throw e;
      // Dos envíos iguales a la vez: ganó el otro. Las fotos de este sobran.
      for (const m of media) {
        await this.cloudinary
          .delete(m.publicId, "image")
          .catch(() => undefined);
      }
      if (!(await this.yaPublicada(clientId, author.id, esPublicacion)))
        throw e;
    }
    return this.detail(yo, id);
  }

  /** "Actualización de: (motivo)": solo quien pidió la oración. */
  async addUpdate(
    author: Member,
    parentId: string,
    bodyRaw: string,
    idRaw?: string,
  ) {
    const yo = { memberId: author.id, churchId: author.churchId };
    const clientId = idRaw?.toLowerCase();
    const esEsta = (p: { kind: PostKind; parentId: string | null }) =>
      p.kind === PostKind.UPDATE && p.parentId === parentId.toLowerCase();
    if (clientId && (await this.yaPublicada(clientId, author.id, esEsta)))
      return this.detail(yo, clientId);

    const parent = await this.posts.findOne({ where: { id: parentId } });
    if (!parent || parent.deletedAt)
      throw new NotFoundException("Esa petición ya no existe.");
    if (parent.authorId !== author.id) {
      throw new ForbiddenException(
        "Solo quien pidió la oración puede actualizarla.",
      );
    }
    if (parent.kind !== PostKind.PRAYER) {
      throw new BadRequestException(
        "Solo las peticiones de oración tienen actualizaciones.",
      );
    }
    // Lo ocultado por un moderador no se reabre por la puerta de las
    // actualizaciones (antes cada una salía en el muro y avisaba a todos).
    if (parent.hiddenAt) {
      throw new ForbiddenException(
        "Un moderador ocultó esta petición; no admite actualizaciones.",
      );
    }
    if (parent.updateCount >= MAX_ACTUALIZACIONES) {
      throw new BadRequestException(
        "Esta petición ya tiene demasiadas actualizaciones. Puedes publicar una nueva.",
      );
    }
    const body = cleanText(bodyRaw);
    if (!body) throw new BadRequestException("Cuenta cómo sigue el motivo.");

    const id = clientId ?? randomUUID();
    try {
      // La fila y el contador juntos: un reintento que choca no suma dos veces.
      await this.db.transaction(async (t) => {
        await t.insert(MemberPost, {
          id,
          authorId: author.id,
          churchId: parent.churchId,
          kind: PostKind.UPDATE,
          parentId: parent.id,
          body,
          visibility: parent.visibility,
          media: [],
          urgentStatus: UrgentStatus.NONE,
        });
        await t.increment(MemberPost, { id: parent.id }, "updateCount", 1);
      });
    } catch (e) {
      if (!clientId || !esDuplicado(e)) throw e;
      if (!(await this.yaPublicada(clientId, author.id, esEsta))) throw e;
      return this.detail(yo, id);
    }

    // Avisa a quienes estaban orando por ese motivo y todavía lo pueden ver:
    // sin bloqueos en ningún sentido con la autora y, si es de su iglesia,
    // solo a los de esa iglesia.
    const orando = await this.quienesOranYLoVen(parent);
    this.notifications.notify(
      { memberIds: orando.map((o) => o.memberId) },
      {
        category: "PRAYER",
        title: `Actualización de: ${summaryOf(parent.body, 60)}`,
        body: `${author.displayName}: ${summaryOf(body, 120)}`,
        data: { route: "post", id: parent.id },
      },
      author.id,
    );
    return this.detail(yo, id);
  }

  /** Quienes oran por una petición y hoy la pueden ver (para avisarles). */
  private async quienesOranYLoVen(
    parent: Pick<MemberPost, "id" | "authorId" | "churchId" | "visibility">,
  ) {
    if (parent.visibility === PostVisibility.PASTORS) return [];
    const params: unknown[] = [parent.id, parent.authorId];
    let iglesia = "";
    if (parent.visibility === PostVisibility.CHURCH) {
      params.push(parent.churchId);
      iglesia = ` AND m."churchId" = $3`;
    }
    return filas<{ memberId: string }>(
      this.db,
      `SELECT x."memberId" FROM member_post_prayers x
         JOIN members m ON m.id = x."memberId"
        WHERE x."postId" = $1 AND m.status = 'ACTIVE'
          AND x."memberId" NOT IN (
            SELECT "blockedId" FROM member_blocks WHERE "blockerId" = $2
            UNION SELECT "blockerId" FROM member_blocks WHERE "blockedId" = $2)${iglesia}`,
      params,
    );
  }

  /**
   * ¿Se avisa este "estoy orando" o "amén"? Solo la primera vez en unas
   * horas: antes, quitar y volver a poner mandaba un push nuevo cada vez.
   */
  private primerAviso(clave: string): boolean {
    const ahora = Date.now();
    if (ahora - this.ultimaPodaAvisos > 10 * 60 * 1000) {
      this.ultimaPodaAvisos = ahora;
      for (const [k, t] of this.avisados)
        if (ahora - t >= AVISO_REACCION_MS) this.avisados.delete(k);
    }
    const antes = this.avisados.get(clave);
    if (antes !== undefined && ahora - antes < AVISO_REACCION_MS) return false;
    this.avisados.set(clave, ahora);
    return true;
  }

  async edit(author: Member, id: string, bodyRaw: string) {
    const post = await this.posts.findOne({ where: { id } });
    if (!post || post.deletedAt)
      throw new NotFoundException("Esa publicación ya no existe.");
    if (post.authorId !== author.id)
      throw new ForbiddenException("Solo puedes editar lo tuyo.");
    const body = cleanText(bodyRaw);
    if (!body && post.media.length === 0)
      throw new BadRequestException("La publicación no puede quedar vacía.");
    await this.posts.update(id, { body, editedAt: new Date() });
    return this.detail({ memberId: author.id, churchId: author.churchId }, id);
  }

  async remove(author: Member, id: string) {
    const post = await this.posts.findOne({ where: { id } });
    if (!post || post.deletedAt) return;
    if (post.authorId !== author.id)
      throw new ForbiddenException("Solo puedes borrar lo tuyo.");
    await this.posts.update(id, { deletedAt: new Date() });
    // Borrar una petición borra también sus actualizaciones: antes quedaban
    // en el muro de todos con el comienzo del motivo (a veces de salud).
    if (post.kind === PostKind.PRAYER) {
      await this.db.query(
        `UPDATE member_posts SET "deletedAt" = now() WHERE "parentId" = $1 AND "deletedAt" IS NULL`,
        [id],
      );
    }
    if (post.parentId)
      await this.posts.decrement({ id: post.parentId }, "updateCount", 1);
    for (const m of post.media) {
      await this.cloudinary.delete(m.publicId, "image").catch(() => undefined);
    }
  }

  /* ───────────────────────── Orar, amén y comentar ───────────────────────── */

  async pray(me: Member, id: string, on: boolean) {
    const post = await this.visiblePost(
      { memberId: me.id, churchId: me.churchId },
      id,
    );
    if (post.kind === PostKind.POST) {
      throw new BadRequestException(
        "Para orar, la publicación debe ser una petición.",
      );
    }
    const objetivo =
      post.kind === PostKind.UPDATE && post.parentId ? post.parentId : id;
    const cambio = await this.toggle(
      "member_post_prayers",
      "prayerCount",
      objetivo,
      me.id,
      on,
    );
    if (
      cambio > 0 &&
      post.authorId !== me.id &&
      this.primerAviso(`orar:${objetivo}:${me.id}`)
    ) {
      this.notifications.notify(
        { memberIds: [post.authorId] },
        {
          category: "PRAYER",
          title: "Están orando por ti",
          body: `${me.displayName} está orando por: ${summaryOf(post.parentBody ?? post.body, 80)}`,
          data: { route: "post", id: objetivo },
        },
      );
    }
    return this.counts(objetivo, me.id);
  }

  async amen(me: Member, id: string, on: boolean) {
    const post = await this.visiblePost(
      { memberId: me.id, churchId: me.churchId },
      id,
    );
    const cambio = await this.toggle(
      "member_post_reactions",
      "amenCount",
      id,
      me.id,
      on,
    );
    if (
      cambio > 0 &&
      post.authorId !== me.id &&
      this.primerAviso(`amen:${id}:${me.id}`)
    ) {
      this.notifications.notify(
        { memberIds: [post.authorId] },
        {
          category: "REACTIONS",
          title: "Amén",
          body: `${me.displayName} dijo amén a: ${summaryOf(post.body, 80)}`,
          data: { route: "post", id },
        },
      );
    }
    return this.counts(id, me.id);
  }

  /** Inserta o borra la fila y ajusta el contador. Devuelve +1, -1 o 0. */
  private async toggle(
    tabla: string,
    contador: string,
    postId: string,
    memberId: string,
    on: boolean,
  ) {
    const res = on
      ? await filas<{ x: number }>(
          this.db,
          `INSERT INTO ${tabla} ("postId", "memberId") VALUES ($1, $2) ON CONFLICT DO NOTHING RETURNING 1 AS x`,
          [postId, memberId],
        )
      : await filas<{ x: number }>(
          this.db,
          `DELETE FROM ${tabla} WHERE "postId" = $1 AND "memberId" = $2 RETURNING 1 AS x`,
          [postId, memberId],
        );
    const cambio = res.length ? (on ? 1 : -1) : 0;
    if (cambio) {
      await this.db.query(
        `UPDATE member_posts SET "${contador}" = GREATEST("${contador}" + $2, 0) WHERE id = $1`,
        [postId, cambio],
      );
    }
    return cambio;
  }

  private async counts(postId: string, memberId: string) {
    const [r] = await filas<{
      prayerCount: number;
      amenCount: number;
      iPrayed: boolean;
      iAmen: boolean;
    }>(
      this.db,
      `SELECT p."prayerCount", p."amenCount",
              EXISTS (SELECT 1 FROM member_post_prayers x WHERE x."postId" = p.id AND x."memberId" = $2) AS "iPrayed",
              EXISTS (SELECT 1 FROM member_post_reactions x WHERE x."postId" = p.id AND x."memberId" = $2) AS "iAmen"
         FROM member_posts p WHERE p.id = $1`,
      [postId, memberId],
    );
    return { postId, ...r };
  }

  /**
   * Comentario que ya existe con el id del teléfono: el mismo (mío y en la
   * misma publicación) se devuelve; si no, el id no se puede reusar.
   */
  private async comentarioExistente(me: Member, postId: string, id: string) {
    const c = await this.comments.findOne({ where: { id } });
    if (!c) return null;
    if (c.authorId !== me.id || c.postId !== postId.toLowerCase())
      throw new ConflictException(ID_EN_USO);
    return this.serializarComentario(me, c);
  }

  private serializarComentario(me: Member, c: MemberComment) {
    return {
      id: c.id,
      body: c.body,
      createdAt: c.createdAt,
      mine: true,
      author: { id: me.id, displayName: me.displayName, photoUrl: me.photoUrl },
    };
  }

  async comment(me: Member, postId: string, bodyRaw: string, idRaw?: string) {
    const clientId = idRaw?.toLowerCase();
    if (clientId) {
      const ya = await this.comentarioExistente(me, postId, clientId);
      if (ya) return ya;
    }
    const post = await this.visiblePost(
      { memberId: me.id, churchId: me.churchId },
      postId,
    );
    const body = cleanText(bodyRaw);
    if (!body) throw new BadRequestException("Escribe el comentario.");
    const id = clientId ?? randomUUID();
    try {
      // El comentario y el contador juntos, como las actualizaciones.
      await this.db.transaction(async (t) => {
        await t.insert(MemberComment, {
          id,
          postId,
          authorId: me.id,
          body,
          hiddenAt: null,
        });
        await t.increment(MemberPost, { id: postId }, "commentCount", 1);
      });
    } catch (e) {
      if (!clientId || !esDuplicado(e)) throw e;
      const ya = await this.comentarioExistente(me, postId, clientId);
      if (ya) return ya;
      throw e;
    }
    const c = await this.comments.findOneByOrFail({ id });
    if (post.authorId !== me.id) {
      this.notifications.notify(
        { memberIds: [post.authorId] },
        {
          category: "COMMENTS",
          title: `${me.displayName} comentó`,
          body: summaryOf(body, 120),
          data: { route: "post", id: postId },
        },
      );
    }
    return this.serializarComentario(me, c);
  }

  /** Borra un comentario: quien lo escribió o el autor de la publicación. */
  async removeComment(me: Member, commentId: string) {
    const c = await this.comments.findOne({ where: { id: commentId } });
    if (!c) return;
    const post = await this.posts.findOne({ where: { id: c.postId } });
    if (c.authorId !== me.id && post?.authorId !== me.id) {
      throw new ForbiddenException("No puedes borrar ese comentario.");
    }
    await this.comments.delete(commentId);
    await this.db.query(
      `UPDATE member_posts SET "commentCount" = GREATEST("commentCount" - 1, 0) WHERE id = $1`,
      [c.postId],
    );
  }

  /* ───────────────────────── Denuncias ───────────────────────── */

  async report(
    me: Member,
    input: {
      targetType: ReportTarget;
      targetId: string;
      reason: string;
      details?: string;
      evidence?: string;
    },
  ) {
    const viewer = { memberId: me.id, churchId: me.churchId };
    let churchId: string;
    switch (input.targetType) {
      case ReportTarget.POST: {
        const p = await this.visiblePost(viewer, input.targetId);
        churchId = p.churchId;
        break;
      }
      case ReportTarget.COMMENT: {
        const c = await this.comments.findOne({
          where: { id: input.targetId },
        });
        if (!c) throw new NotFoundException("Ese comentario ya no existe.");
        const p = await this.visiblePost(viewer, c.postId);
        churchId = p.churchId;
        break;
      }
      case ReportTarget.MEMBER:
      case ReportTarget.MESSAGE: {
        // En mensajes, targetId es el remitente: el contenido cifrado solo
        // lo conoce quien denuncia y decide mostrarlo en `evidence`.
        //
        // No se usa el perfil público: ese responde 404 con un bloqueo en
        // cualquier sentido o con la cuenta suspendida, y así quien acosaba
        // podía bloquear primero para que no lo denunciaran. Aquí basta con
        // que la persona exista.
        const objetivo = input.targetId.toLowerCase();
        if (objetivo === me.id)
          throw new BadRequestException("No puedes denunciarte a ti mismo.");
        const [t] = await filas<{ churchId: string; compartenChat: boolean }>(
          this.db,
          `SELECT m."churchId",
                  EXISTS (SELECT 1 FROM chat_members a
                            JOIN chat_members b ON b."chatId" = a."chatId"
                           WHERE a."memberId" = $2 AND b."memberId" = m.id) AS "compartenChat"
             FROM members m WHERE m.id = $1`,
          [objetivo, me.id],
        );
        if (!t) throw new NotFoundException("No encontramos a esa persona.");
        // Un mensaje solo lo puede denunciar quien comparte (o compartió) un chat.
        if (input.targetType === ReportTarget.MESSAGE && !t.compartenChat)
          throw new NotFoundException("No encontramos a esa persona.");
        churchId = t.churchId;
        break;
      }
    }
    await this.reports.save(
      this.reports.create({
        reporterId: me.id,
        targetType: input.targetType,
        targetId: input.targetId,
        churchId,
        reason: input.reason,
        details: input.details ?? "",
        evidence: input.evidence ?? null,
      }),
    );
  }
}
