import {
  BadRequestException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import { InjectDataSource, InjectRepository } from "@nestjs/typeorm";
import { DataSource, Repository } from "typeorm";

import { CloudinaryService } from "../cloudinary/cloudinary.service";
import { Church } from "../churches/church.entity";
import { Member, MemberBlock, MemberStatus } from "./members.entities";
import { filas, filasEn } from "./members.db";
import {
  audienceAllows,
  birthdayDayMonth,
  contactFlags,
  effectiveNotificationPrefs,
  effectivePrivacy,
  type MemberNotificationPrefs,
  type MemberPrivacy,
} from "./members.rules";

export interface Viewer {
  memberId: string;
  churchId: string;
}

/** Relación de quien mira con ese hermano (sale de las columnas de PERFIL). */
export interface Relacion {
  status: MemberStatus;
  /** Bloqueo en cualquiera de los dos sentidos. */
  blocked: boolean;
  /** Ya tienen un chat directo. */
  directChat: boolean;
  /** Quien mira lo silenció en el muro. */
  mutedByMe: boolean;
}

/**
 * Lo que ve otra persona de un hermano, según lo que él decidió mostrar, y
 * lo que la app le puede ofrecer (escribirle, meterlo a un grupo), para que
 * no muestre un botón que el servidor va a rechazar.
 */
export function publicProfileOf(
  m: Pick<
    Member,
    | "id"
    | "displayName"
    | "photoUrl"
    | "bio"
    | "churchId"
    | "phone"
    | "email"
    | "birthday"
    | "privacy"
  >,
  churchName: string | null,
  viewer: Viewer,
  rel: Relacion,
) {
  const p = effectivePrivacy(m.privacy);
  const self = m.id === viewer.memberId;
  const same = m.churchId === viewer.churchId;
  const flags = contactFlags({
    isSelf: self,
    sameChurch: same,
    active: rel.status === MemberStatus.ACTIVE,
    blocked: rel.blocked,
    directChat: rel.directChat,
    privacy: p,
  });
  return {
    id: m.id,
    displayName: m.displayName,
    photoUrl: m.photoUrl,
    bio: m.bio,
    churchId: m.churchId,
    churchName,
    phone: audienceAllows(p.phone, same, self) ? m.phone : null,
    email: audienceAllows(p.email, same, self) ? m.email : null,
    birthday: p.birthday || self ? birthdayDayMonth(m.birthday) : null,
    canMessage: flags.canMessage,
    canAddToGroup: flags.canAddToGroup,
    mutedByMe: rel.mutedByMe,
  };
}

/** Bloqueo en cualquiera de los dos sentidos entre quien mira ($1) y m. */
const HAY_BLOQUEO = `EXISTS (SELECT 1 FROM member_blocks x
           WHERE (x."blockerId" = $1 AND x."blockedId" = m.id)
              OR (x."blockerId" = m.id AND x."blockedId" = $1))`;

/**
 * Columnas de un perfil público (alias m = members, c = churches) y su
 * relación con quien mira ($1). Todas las listas de personas las usan para
 * que canMessage, canAddToGroup y mutedByMe salgan iguales en todas partes.
 */
const PERFIL = `
  m.id, m."displayName", m."photoUrl", m.bio, m."churchId", m.phone, m.email,
  m.birthday::text AS birthday, m.privacy, m.status, c.name AS "churchName",
  EXISTS (SELECT 1 FROM member_mutes x WHERE x."muterId" = $1 AND x."mutedId" = m.id) AS "mutedByMe",
  ${HAY_BLOQUEO} AS blocked,
  EXISTS (SELECT 1 FROM chat_members yo_cm
            JOIN chat_members otro_cm ON otro_cm."chatId" = yo_cm."chatId"
            JOIN chats ch ON ch.id = yo_cm."chatId"
           WHERE ch.kind = 'DIRECT' AND yo_cm."memberId" = $1 AND otro_cm."memberId" = m.id) AS "directChat"`;

type FilaPerfil = Member & Relacion & { churchName: string };

/** Quien apagó "aparecer en el directorio" no sale en listas ajenas. */
const EN_DIRECTORIO = `(m.id = $1 OR COALESCE(m.privacy->'directory', 'true'::jsonb) <> 'false'::jsonb)`;

/** Hasta dónde se puede paginar el directorio. */
export const MAX_OFFSET_DIRECTORIO = 10_000;

/** Quita tildes para buscar "Jose" y encontrar "José". */
const SIN_TILDES = `translate(lower(%s), 'áéíóúüñ', 'aeiouun')`;

@Injectable()
export class MembersService {
  constructor(
    @InjectRepository(Member) private readonly members: Repository<Member>,
    @InjectRepository(MemberBlock)
    private readonly blocks: Repository<MemberBlock>,
    @InjectRepository(Church) private readonly churches: Repository<Church>,
    @InjectDataSource() private readonly db: DataSource,
    private readonly cloudinary: CloudinaryService,
  ) {}

  async churchName(churchId: string): Promise<string | null> {
    const c = await this.churches.findOne({
      where: { id: churchId },
      select: ["name"],
    });
    return c?.name ?? null;
  }

  /** Mi cuenta completa (solo para mí). */
  async me(member: Member) {
    return {
      id: member.id,
      displayName: member.displayName,
      email: member.email,
      phone: member.phone,
      bio: member.bio,
      photoUrl: member.photoUrl,
      birthday: member.birthday,
      churchId: member.churchId,
      churchName: await this.churchName(member.churchId),
      status: member.status,
      mustChangePassword: member.mustChangePassword,
      privacy: effectivePrivacy(member.privacy),
      notificationPrefs: effectiveNotificationPrefs(member.notificationPrefs),
      createdAt: member.createdAt,
    };
  }

  async updateProfile(
    member: Member,
    input: {
      displayName?: string;
      bio?: string | null;
      phone?: string | null;
      birthday?: string | null;
    },
  ) {
    const cambios: Partial<Member> = {};
    if (input.displayName !== undefined)
      cambios.displayName = input.displayName.trim();
    if (input.bio !== undefined) cambios.bio = input.bio?.trim() || null;
    if (input.phone !== undefined) cambios.phone = input.phone?.trim() || null;
    if (input.birthday !== undefined) {
      if (input.birthday) {
        const d = new Date(`${input.birthday}T12:00:00Z`);
        if (Number.isNaN(d.getTime()) || d.getTime() > Date.now()) {
          throw new BadRequestException("La fecha de cumpleaños no es válida.");
        }
      }
      cambios.birthday = input.birthday || null;
    }
    if (Object.keys(cambios).length)
      await this.members.update(member.id, cambios);
    return this.me({ ...member, ...cambios } as Member);
  }

  /**
   * Mezcla los ajustes con lo que hay guardado AHORA, no con la copia que
   * cargó la guardia al empezar la petición: con la app aplicando los
   * cambios al instante, dos PUT seguidos pueden cruzarse y el segundo
   * borraba lo del primero. La fila se lee bloqueada dentro de la
   * transacción, así las escrituras de una misma persona van en fila.
   */
  async updateSettings(
    member: Member,
    input: {
      privacy?: Partial<MemberPrivacy>;
      notificationPrefs?: Partial<MemberNotificationPrefs>;
    },
  ) {
    if (!input.privacy && !input.notificationPrefs) return this.me(member);
    const guardado = await this.db.transaction(async (t) => {
      const [actual] = await filasEn<{
        privacy: unknown;
        notificationPrefs: unknown;
      }>(
        t,
        `SELECT privacy, "notificationPrefs" FROM members WHERE id = $1 FOR NO KEY UPDATE`,
        [member.id],
      );
      if (!actual) throw new NotFoundException("Tu cuenta ya no existe.");
      const privacy = input.privacy
        ? effectivePrivacy({
            ...effectivePrivacy(actual.privacy),
            ...input.privacy,
          })
        : effectivePrivacy(actual.privacy);
      const prefs = effectiveNotificationPrefs(actual.notificationPrefs);
      const n = input.notificationPrefs;
      const notificationPrefs = n
        ? effectiveNotificationPrefs({
            ...prefs,
            ...n,
            categories: { ...prefs.categories, ...(n.categories ?? {}) },
            quietHours: { ...prefs.quietHours, ...(n.quietHours ?? {}) },
          })
        : prefs;
      await t.query(
        `UPDATE members SET privacy = $2::jsonb, "notificationPrefs" = $3::jsonb, "updatedAt" = now()
          WHERE id = $1`,
        [member.id, JSON.stringify(privacy), JSON.stringify(notificationPrefs)],
      );
      return { privacy, notificationPrefs };
    });
    return this.me({ ...member, ...guardado } as Member);
  }

  async setPhoto(member: Member, buffer: Buffer) {
    const subida = await this.cloudinary.uploadToFolder(buffer, "members");
    const anterior = member.photoPublicId;
    await this.members.update(member.id, {
      photoUrl: subida.secure_url,
      photoPublicId: subida.public_id,
    });
    if (anterior)
      await this.cloudinary.delete(anterior, "image").catch(() => undefined);
    return { photoUrl: subida.secure_url };
  }

  async removePhoto(member: Member) {
    if (member.photoPublicId) {
      await this.cloudinary
        .delete(member.photoPublicId, "image")
        .catch(() => undefined);
    }
    await this.members.update(member.id, {
      photoUrl: null,
      photoPublicId: null,
    });
  }

  async directory(
    viewer: Viewer,
    opts: { q?: string; churchId?: string; offset?: number; limit?: number },
  ) {
    const limit = Math.min(Math.max(opts.limit ?? 40, 1), 100);
    const params: unknown[] = [viewer.memberId];
    let where = `m.status = 'ACTIVE' AND ${EN_DIRECTORIO} AND m.id NOT IN (
        SELECT "blockedId" FROM member_blocks WHERE "blockerId" = $1
        UNION SELECT "blockerId" FROM member_blocks WHERE "blockedId" = $1)`;
    if (opts.q?.trim()) {
      params.push(
        `%${opts.q.trim().toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "")}%`,
      );
      where += ` AND ${SIN_TILDES.replace("%s", `m."displayName"`)} LIKE $${params.length}`;
    }
    if (opts.churchId) {
      params.push(opts.churchId);
      where += ` AND m."churchId" = $${params.length}`;
    }
    // Infinity, 1e21 o 1.5 llegaban tal cual al OFFSET y Postgres respondía 500.
    const o = opts.offset ?? 0;
    const offset = Number.isFinite(o)
      ? Math.min(Math.max(Math.trunc(o), 0), MAX_OFFSET_DIRECTORIO)
      : 0;
    params.push(limit + 1, offset);
    const rows = await filas<FilaPerfil>(
      this.db,
      `SELECT ${PERFIL}
         FROM members m JOIN churches c ON c.id = m."churchId"
        WHERE ${where}
        ORDER BY ${SIN_TILDES.replace("%s", `m."displayName"`)}, m.id
        LIMIT $${params.length - 1} OFFSET $${params.length}`,
      params,
    );
    return {
      items: rows
        .slice(0, limit)
        .map((r) => publicProfileOf(r, r.churchName, viewer, r)),
      hasMore: rows.length > limit,
    };
  }

  /** Cumpleaños de los próximos días (de quienes lo muestran). */
  async upcomingBirthdays(viewer: Viewer, days = 30) {
    const rows: Array<FilaPerfil & { faltan: number }> = await this.db.query(
      `WITH base AS (
         SELECT ${PERFIL},
                (make_date(EXTRACT(YEAR FROM (now() AT TIME ZONE 'America/Bogota'))::int,
                           EXTRACT(MONTH FROM m.birthday)::int,
                           LEAST(EXTRACT(DAY FROM m.birthday)::int, 28 + (EXTRACT(MONTH FROM m.birthday)::int <> 2)::int * 3))
                  - (now() AT TIME ZONE 'America/Bogota')::date) AS dif
           FROM members m JOIN churches c ON c.id = m."churchId"
          WHERE m.status = 'ACTIVE' AND m.birthday IS NOT NULL
            AND COALESCE((m.privacy->>'birthday')::boolean, true)
            AND ${EN_DIRECTORIO}
            AND m.id NOT IN (SELECT "blockedId" FROM member_blocks WHERE "blockerId" = $1
                             UNION SELECT "blockerId" FROM member_blocks WHERE "blockedId" = $1))
       SELECT *, CASE WHEN dif < 0 THEN dif + 365 ELSE dif END AS faltan
         FROM base
        WHERE (CASE WHEN dif < 0 THEN dif + 365 ELSE dif END) <= $2
        ORDER BY faltan, "displayName"
        LIMIT 100`,
      [viewer.memberId, days],
    );
    return rows.map((r) => ({
      ...publicProfileOf(r, r.churchName, viewer, r),
      daysUntil: Number(r.faltan),
    }));
  }

  /**
   * Perfil de un hermano. Abre aunque se haya quitado del directorio (desde
   * un chat, una publicación o una denuncia hay que poder verlo).
   */
  async profile(viewer: Viewer, id: string) {
    const [m] = await filas<FilaPerfil & { blockedByMe: boolean }>(
      this.db,
      `SELECT ${PERFIL},
              EXISTS (SELECT 1 FROM member_blocks x WHERE x."blockerId" = $1 AND x."blockedId" = m.id) AS "blockedByMe"
         FROM members m JOIN churches c ON c.id = m."churchId"
        WHERE m.id = $2`,
      [viewer.memberId, id],
    );
    if (
      !m ||
      m.status !== MemberStatus.ACTIVE ||
      (m.blocked && id !== viewer.memberId)
    ) {
      throw new NotFoundException("No encontramos a ese hermano.");
    }
    return {
      ...publicProfileOf(m, m.churchName, viewer, m),
      blockedByMe: m.blockedByMe,
    };
  }

  async block(memberId: string, otherId: string) {
    if (memberId === otherId)
      throw new BadRequestException("No puedes bloquearte a ti mismo.");
    if (!(await this.members.exist({ where: { id: otherId } }))) {
      throw new NotFoundException("No encontramos a ese hermano.");
    }
    await this.db.query(
      `INSERT INTO member_blocks ("blockerId", "blockedId") VALUES ($1, $2) ON CONFLICT DO NOTHING`,
      [memberId, otherId],
    );
  }

  async unblock(memberId: string, otherId: string) {
    await this.blocks.delete({ blockerId: memberId, blockedId: otherId });
  }

  async listBlocked(viewer: Viewer) {
    const rows = await filas<FilaPerfil>(
      this.db,
      `SELECT ${PERFIL}
         FROM member_blocks b JOIN members m ON m.id = b."blockedId"
         JOIN churches c ON c.id = m."churchId"
        WHERE b."blockerId" = $1 ORDER BY m."displayName"`,
      [viewer.memberId],
    );
    return rows.map((r) => publicProfileOf(r, r.churchName, viewer, r));
  }

  /**
   * Silenciar a alguien en el muro: sus publicaciones dejan de salir en el
   * muro y en la franja de urgentes, pero el chat y su perfil siguen igual.
   * Más suave que bloquear, y la otra persona no se entera.
   */
  async mute(memberId: string, otherId: string) {
    if (memberId === otherId.toLowerCase())
      throw new BadRequestException("No puedes silenciarte a ti mismo.");
    // Misma regla que el perfil: si no está activo o hay un bloqueo en
    // cualquier sentido, para quien mira esa persona no existe. Si no, con
    // un id viejo de un chat se podía silenciar y luego ver su perfil en la
    // lista de silenciados.
    const [otro] = await filas<{ status: MemberStatus; blocked: boolean }>(
      this.db,
      `SELECT m.status, ${HAY_BLOQUEO} AS blocked FROM members m WHERE m.id = $2`,
      [memberId, otherId],
    );
    if (!otro || otro.status !== MemberStatus.ACTIVE || otro.blocked) {
      throw new NotFoundException("No encontramos a ese hermano.");
    }
    await this.db.query(
      `INSERT INTO member_mutes ("muterId", "mutedId") VALUES ($1, $2) ON CONFLICT DO NOTHING`,
      [memberId, otherId],
    );
    return { muted: true };
  }

  async unmute(memberId: string, otherId: string) {
    await this.db.query(
      `DELETE FROM member_mutes WHERE "muterId" = $1 AND "mutedId" = $2`,
      [memberId, otherId],
    );
    return { muted: false };
  }

  /**
   * Silenciados que todavía se pueden ver. Un silencio hecho antes de un
   * bloqueo o de una suspensión queda guardado y sigue filtrando el muro
   * (vuelve a salir aquí si eso se levanta), pero mientras tanto la lista
   * no lo muestra: el perfil de esa persona está oculto para quien mira y
   * esta lista no puede ser la puerta de atrás.
   */
  async listMuted(viewer: Viewer) {
    const rows = await filas<FilaPerfil>(
      this.db,
      `SELECT ${PERFIL}
         FROM member_mutes mu JOIN members m ON m.id = mu."mutedId"
         JOIN churches c ON c.id = m."churchId"
        WHERE mu."muterId" = $1 AND m.status = 'ACTIVE' AND NOT ${HAY_BLOQUEO}
        ORDER BY m."displayName"`,
      [viewer.memberId],
    );
    return rows.map((r) => publicProfileOf(r, r.churchName, viewer, r));
  }

  /**
   * Borra la cuenta y todo lo suyo (publicaciones, comentarios, oraciones,
   * sesiones). Apple y Google exigen que se pueda hacer desde la app.
   */
  async deleteAccount(member: Member) {
    const fotos: Array<{ media: Array<{ publicId: string }> }> =
      await this.db.query(
        `SELECT media FROM member_posts WHERE "authorId" = $1`,
        [member.id],
      );
    // Los archivos cifrados que subió al chat (antes quedaban para siempre).
    const archivos = await filas<{ publicId: string }>(
      this.db,
      `SELECT "publicId" FROM chat_media WHERE "memberId" = $1`,
      [member.id],
    );
    await this.members.delete(member.id);
    const ids = [
      ...(member.photoPublicId ? [member.photoPublicId] : []),
      ...fotos.flatMap((f) => (f.media ?? []).map((x) => x.publicId)),
    ];
    for (const id of ids)
      await this.cloudinary.delete(id, "image").catch(() => undefined);
    for (const a of archivos)
      await this.cloudinary
        .deletePrivateDocument(a.publicId)
        .catch(() => undefined);
  }
}
