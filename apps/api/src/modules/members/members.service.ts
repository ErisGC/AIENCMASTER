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
import {
  audienceAllows,
  birthdayDayMonth,
  effectiveNotificationPrefs,
  effectivePrivacy,
  type MemberNotificationPrefs,
  type MemberPrivacy,
} from "./members.rules";

export interface Viewer {
  memberId: string;
  churchId: string;
}

/** Lo que ve otra persona de un hermano, según lo que él decidió mostrar. */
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
) {
  const p = effectivePrivacy(m.privacy);
  const self = m.id === viewer.memberId;
  const same = m.churchId === viewer.churchId;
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
  };
}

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

  async updateSettings(
    member: Member,
    input: {
      privacy?: Partial<MemberPrivacy>;
      notificationPrefs?: Partial<MemberNotificationPrefs>;
    },
  ) {
    const cambios: Partial<Member> = {};
    if (input.privacy) {
      cambios.privacy = effectivePrivacy({
        ...effectivePrivacy(member.privacy),
        ...input.privacy,
      });
    }
    if (input.notificationPrefs) {
      const actual = effectiveNotificationPrefs(member.notificationPrefs);
      const n = input.notificationPrefs;
      cambios.notificationPrefs = effectiveNotificationPrefs({
        ...actual,
        ...n,
        categories: { ...actual.categories, ...(n.categories ?? {}) },
        quietHours: { ...actual.quietHours, ...(n.quietHours ?? {}) },
      });
    }
    if (Object.keys(cambios).length)
      await this.members.update(member.id, cambios);
    return this.me({ ...member, ...cambios } as Member);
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

  /** IDs bloqueados en cualquiera de los dos sentidos. */
  async blockedIds(memberId: string): Promise<Set<string>> {
    const rows: Array<{ id: string }> = await this.db.query(
      `SELECT "blockedId" AS id FROM member_blocks WHERE "blockerId" = $1
       UNION SELECT "blockerId" AS id FROM member_blocks WHERE "blockedId" = $1`,
      [memberId],
    );
    return new Set(rows.map((r) => r.id));
  }

  async directory(
    viewer: Viewer,
    opts: { q?: string; churchId?: string; offset?: number; limit?: number },
  ) {
    const limit = Math.min(Math.max(opts.limit ?? 40, 1), 100);
    const params: unknown[] = [viewer.memberId];
    let where = `m.status = 'ACTIVE' AND m.id NOT IN (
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
    params.push(limit + 1, Math.max(opts.offset ?? 0, 0));
    const rows: Array<Member & { churchName: string }> = await this.db.query(
      `SELECT m.id, m."displayName", m."photoUrl", m.bio, m."churchId", m.phone, m.email,
              m.birthday::text AS birthday, m.privacy, c.name AS "churchName"
         FROM members m JOIN churches c ON c.id = m."churchId"
        WHERE ${where}
        ORDER BY ${SIN_TILDES.replace("%s", `m."displayName"`)}, m.id
        LIMIT $${params.length - 1} OFFSET $${params.length}`,
      params,
    );
    return {
      items: rows
        .slice(0, limit)
        .map((r) => publicProfileOf(r, r.churchName, viewer)),
      hasMore: rows.length > limit,
    };
  }

  /** Cumpleaños de los próximos días (de quienes lo muestran). */
  async upcomingBirthdays(viewer: Viewer, days = 30) {
    const rows: Array<Member & { churchName: string; faltan: number }> =
      await this.db.query(
        `WITH base AS (
         SELECT m.id, m."displayName", m."photoUrl", m.bio, m."churchId", m.phone, m.email,
                m.birthday::text AS birthday, m.privacy, c.name AS "churchName",
                (make_date(EXTRACT(YEAR FROM (now() AT TIME ZONE 'America/Bogota'))::int,
                           EXTRACT(MONTH FROM m.birthday)::int,
                           LEAST(EXTRACT(DAY FROM m.birthday)::int, 28 + (EXTRACT(MONTH FROM m.birthday)::int <> 2)::int * 3))
                  - (now() AT TIME ZONE 'America/Bogota')::date) AS dif
           FROM members m JOIN churches c ON c.id = m."churchId"
          WHERE m.status = 'ACTIVE' AND m.birthday IS NOT NULL
            AND COALESCE((m.privacy->>'birthday')::boolean, true)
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
      ...publicProfileOf(r, r.churchName, viewer),
      daysUntil: Number(r.faltan),
    }));
  }

  async profile(viewer: Viewer, id: string) {
    const blocked = await this.blockedIds(viewer.memberId);
    const m = await this.members.findOne({ where: { id } });
    if (
      !m ||
      m.status !== MemberStatus.ACTIVE ||
      (blocked.has(id) && id !== viewer.memberId)
    ) {
      throw new NotFoundException("No encontramos a ese hermano.");
    }
    const yoLoBloquee = await this.blocks.exist({
      where: { blockerId: viewer.memberId, blockedId: id },
    });
    return {
      ...publicProfileOf(m, await this.churchName(m.churchId), viewer),
      blockedByMe: yoLoBloquee,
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
    const rows: Array<Member & { churchName: string }> = await this.db.query(
      `SELECT m.id, m."displayName", m."photoUrl", m.bio, m."churchId", m.phone, m.email,
              m.birthday::text AS birthday, m.privacy, c.name AS "churchName"
         FROM member_blocks b JOIN members m ON m.id = b."blockedId"
         JOIN churches c ON c.id = m."churchId"
        WHERE b."blockerId" = $1 ORDER BY m."displayName"`,
      [viewer.memberId],
    );
    return rows.map((r) => publicProfileOf(r, r.churchName, viewer));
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
    await this.members.delete(member.id);
    const ids = [
      ...(member.photoPublicId ? [member.photoPublicId] : []),
      ...fotos.flatMap((f) => (f.media ?? []).map((x) => x.publicId)),
    ];
    for (const id of ids)
      await this.cloudinary.delete(id, "image").catch(() => undefined);
  }
}
