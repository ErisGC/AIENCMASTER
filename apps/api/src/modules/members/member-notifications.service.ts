import { createSign } from "crypto";

import { BadRequestException, Injectable, Logger } from "@nestjs/common";
import { InjectDataSource, InjectRepository } from "@nestjs/typeorm";
import { DataSource, In, Repository } from "typeorm";

import {
  Member,
  MemberNotification,
  MemberPushToken,
  MemberStatus,
} from "./members.entities";
import {
  decideDelivery,
  effectiveNotificationPrefs,
  fechaDeCursor,
  type NotificationCategory,
} from "./members.rules";

/* ───────────────────────── Firebase Cloud Messaging ───────────────────────── */

interface CuentaServicio {
  project_id: string;
  client_email: string;
  private_key: string;
}

export interface PushMessage {
  token: string;
  title: string;
  body: string;
  category: NotificationCategory;
  data: Record<string, string>;
}

/**
 * Envío por FCM HTTP v1 (Android y, a través de APNs, iPhone). La cuenta de
 * servicio de Firebase va en FCM_SERVICE_ACCOUNT (JSON en base64). Sin ella
 * no se envía nada y todo lo demás sigue funcionando: las notificaciones
 * quedan en la bandeja de la app.
 */
@Injectable()
export class FcmService {
  private readonly logger = new Logger(FcmService.name);
  private cuenta: CuentaServicio | null | undefined;
  private acceso: { token: string; vence: number } | null = null;

  private leerCuenta(): CuentaServicio | null {
    if (this.cuenta !== undefined) return this.cuenta;
    const raw = process.env.FCM_SERVICE_ACCOUNT?.trim();
    if (!raw) {
      this.logger.log(
        "FCM_SERVICE_ACCOUNT no está configurada: no se enviarán push.",
      );
      this.cuenta = null;
      return null;
    }
    try {
      const json = JSON.parse(
        raw.startsWith("{") ? raw : Buffer.from(raw, "base64").toString("utf8"),
      ) as CuentaServicio;
      this.cuenta =
        json.project_id && json.client_email && json.private_key ? json : null;
    } catch {
      this.cuenta = null;
    }
    if (!this.cuenta) this.logger.warn("FCM_SERVICE_ACCOUNT no se pudo leer.");
    return this.cuenta;
  }

  get enabled(): boolean {
    return this.leerCuenta() !== null;
  }

  private async tokenDeAcceso(cuenta: CuentaServicio): Promise<string> {
    if (this.acceso && this.acceso.vence > Date.now() + 60_000)
      return this.acceso.token;
    const ahora = Math.floor(Date.now() / 1000);
    const b64 = (o: object) =>
      Buffer.from(JSON.stringify(o)).toString("base64url");
    const sinFirma = `${b64({ alg: "RS256", typ: "JWT" })}.${b64({
      iss: cuenta.client_email,
      scope: "https://www.googleapis.com/auth/firebase.messaging",
      aud: "https://oauth2.googleapis.com/token",
      iat: ahora,
      exp: ahora + 3600,
    })}`;
    const firma = createSign("RSA-SHA256")
      .update(sinFirma)
      .sign(cuenta.private_key, "base64url");
    const res = await fetch("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
        assertion: `${sinFirma}.${firma}`,
      }),
      signal: AbortSignal.timeout(10_000),
    });
    if (!res.ok) throw new Error(`OAuth de Google respondió ${res.status}`);
    const j = (await res.json()) as {
      access_token: string;
      expires_in: number;
    };
    this.acceso = {
      token: j.access_token,
      vence: Date.now() + j.expires_in * 1000,
    };
    return j.access_token;
  }

  /** Envía y devuelve los tokens que ya no sirven (para borrarlos). */
  async send(messages: PushMessage[]): Promise<string[]> {
    const cuenta = this.leerCuenta();
    if (!cuenta || messages.length === 0) return [];
    let acceso: string;
    try {
      acceso = await this.tokenDeAcceso(cuenta);
    } catch (e) {
      this.logger.warn(`Sin token de acceso de FCM: ${String(e)}`);
      return [];
    }
    const url = `https://fcm.googleapis.com/v1/projects/${cuenta.project_id}/messages:send`;
    const muertos: string[] = [];
    // De a pocos en paralelo: suficiente para una asociación de iglesias.
    for (let i = 0; i < messages.length; i += 20) {
      await Promise.all(
        messages.slice(i, i + 20).map(async (m) => {
          try {
            const res = await fetch(url, {
              method: "POST",
              headers: {
                Authorization: `Bearer ${acceso}`,
                "Content-Type": "application/json",
              },
              body: JSON.stringify({
                message: {
                  token: m.token,
                  notification: { title: m.title, body: m.body },
                  data: { ...m.data, category: m.category },
                  android: {
                    priority: "high",
                    notification: { channel_id: m.category.toLowerCase() },
                  },
                  apns: {
                    payload: {
                      aps: { sound: "default", "thread-id": m.category },
                    },
                  },
                },
              }),
              signal: AbortSignal.timeout(10_000),
            });
            if (res.status === 404 || res.status === 400) {
              const txt = await res.text();
              if (
                /UNREGISTERED|INVALID_ARGUMENT|registration-token/i.test(txt)
              ) {
                muertos.push(m.token);
              }
            }
          } catch (e) {
            this.logger.warn(`Push no enviado: ${String(e)}`);
          }
        }),
      );
    }
    return muertos;
  }
}

/* ───────────────────────── Notificaciones ───────────────────────── */

export interface NotifyInput {
  category: NotificationCategory;
  title: string;
  body: string;
  data?: Record<string, string>;
  /** Puede atravesar el horario de silencio (si la persona lo permite). */
  urgent?: boolean;
  /** false = solo push, sin fila en la bandeja (los mensajes del chat). */
  inbox?: boolean;
}

/** A quién va: personas concretas, una iglesia o toda la asociación. */
export type Audience =
  | { memberIds: string[] }
  | { churchId: string }
  | { everyone: true };

@Injectable()
export class MemberNotificationsService {
  private readonly logger = new Logger(MemberNotificationsService.name);

  constructor(
    @InjectRepository(MemberNotification)
    private readonly inbox: Repository<MemberNotification>,
    @InjectRepository(MemberPushToken)
    private readonly tokens: Repository<MemberPushToken>,
    @InjectRepository(Member) private readonly members: Repository<Member>,
    @InjectDataSource() private readonly db: DataSource,
    private readonly fcm: FcmService,
  ) {}

  /**
   * Avisa a una audiencia, sin frenar a quien lo dispara: los errores se
   * anotan y ya. Excluye a `exceptMemberId` (quien causó el aviso).
   */
  notify(
    audience: Audience,
    input: NotifyInput,
    exceptMemberId?: string,
  ): void {
    void this.deliver(audience, input, exceptMemberId).catch((e) =>
      this.logger.warn(`Notificación no entregada: ${String(e)}`),
    );
  }

  async deliver(
    audience: Audience,
    input: NotifyInput,
    exceptMemberId?: string,
  ) {
    const qb = this.members
      .createQueryBuilder("m")
      .select(["m.id", "m.notificationPrefs"])
      .where("m.status = :st", { st: MemberStatus.ACTIVE });
    if ("memberIds" in audience) {
      if (audience.memberIds.length === 0) return;
      qb.andWhere("m.id IN (:...ids)", { ids: audience.memberIds });
    } else if ("churchId" in audience) {
      qb.andWhere(`m."churchId" = :c`, { c: audience.churchId });
    }
    if (exceptMemberId) qb.andWhere("m.id <> :yo", { yo: exceptMemberId });
    const destinatarios = await qb.getMany();

    const filas: Partial<MemberNotification>[] = [];
    const conPush: Array<{ id: string; preview: boolean }> = [];
    const ahora = new Date();
    for (const m of destinatarios) {
      const prefs = effectiveNotificationPrefs(m.notificationPrefs);
      const d = decideDelivery(
        prefs,
        input.category,
        input.urgent ?? false,
        ahora,
      );
      if (!d.inbox) continue;
      filas.push({
        memberId: m.id,
        category: input.category,
        title: input.title.slice(0, 140),
        body: input.body.slice(0, 400),
        data: input.data ?? {},
      });
      if (d.push) conPush.push({ id: m.id, preview: prefs.showPreview });
    }
    for (let i = 0; i < filas.length && input.inbox !== false; i += 500) {
      await this.inbox.insert(filas.slice(i, i + 500));
    }

    if (!this.fcm.enabled || conPush.length === 0) return;
    const preview = new Map(conPush.map((c) => [c.id, c.preview]));
    // Solo tokens de sesiones vigentes: un teléfono cuya sesión se cerró
    // (desde otro teléfono, por cambio de contraseña o por el pastor) no debe
    // seguir recibiendo avisos aunque su token haya quedado guardado.
    const tokens = await this.db.query<
      Array<{ token: string; memberId: string }>
    >(
      `SELECT t.token, t."memberId"
         FROM member_push_tokens t JOIN member_sessions s ON s.id = t."sessionId"
        WHERE t."memberId" = ANY($1::uuid[]) AND s."revokedAt" IS NULL AND s."expiresAt" > now()`,
      [conPush.map((c) => c.id)],
    );
    const muertos = await this.fcm.send(
      tokens.map((t) => ({
        token: t.token,
        title: preview.get(t.memberId) ? input.title : "AIENC",
        body: preview.get(t.memberId)
          ? input.body
          : "Tienes una notificación nueva.",
        category: input.category,
        data: input.data ?? {},
      })),
    );
    if (muertos.length) await this.tokens.delete({ token: In(muertos) });
  }

  async list(memberId: string, before?: string, limit = 30) {
    const qb = this.inbox
      .createQueryBuilder("n")
      .where(`n."memberId" = :memberId`, { memberId })
      .orderBy(`n."createdAt"`, "DESC")
      .limit(Math.min(Math.max(limit, 1), 100));
    if (before) {
      // Una fecha inválida llegaba a Postgres y salía un 500.
      const antes = fechaDeCursor(before);
      if (!antes) throw new BadRequestException("Fecha no válida.");
      qb.andWhere(`n."createdAt" < :before`, { before: antes });
    }
    const items = await qb.getMany();
    return items.map((n) => ({
      id: n.id,
      category: n.category,
      title: n.title,
      body: n.body,
      data: n.data,
      read: n.readAt !== null,
      createdAt: n.createdAt,
    }));
  }

  unreadCount(memberId: string) {
    return this.db
      .query(
        `SELECT count(*)::int AS n FROM member_notifications WHERE "memberId" = $1 AND "readAt" IS NULL`,
        [memberId],
      )
      .then((r: Array<{ n: number }>) => r[0]?.n ?? 0);
  }

  async markRead(memberId: string, ids: string[] | "all") {
    const qb = this.inbox
      .createQueryBuilder()
      .update()
      .set({ readAt: () => "now()" })
      .where(`"memberId" = :memberId AND "readAt" IS NULL`, { memberId });
    if (ids !== "all") {
      if (ids.length === 0) return;
      qb.andWhere("id IN (:...ids)", { ids });
    }
    await qb.execute();
  }

  async registerToken(
    memberId: string,
    sessionId: string,
    token: string,
    platform: string,
  ) {
    await this.db.query(
      `INSERT INTO member_push_tokens ("memberId", "sessionId", token, platform, "lastSeenAt")
       VALUES ($1, $2, $3, $4, now())
       ON CONFLICT (token) DO UPDATE
          SET "memberId" = EXCLUDED."memberId", "sessionId" = EXCLUDED."sessionId",
              platform = EXCLUDED.platform, "lastSeenAt" = now()`,
      [memberId, sessionId, token, platform.slice(0, 20)],
    );
  }

  async removeTokensOfSession(sessionId: string) {
    await this.tokens.delete({ sessionId });
  }
}
