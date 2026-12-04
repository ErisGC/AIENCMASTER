import { randomUUID } from "crypto";

import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  HttpException,
  HttpStatus,
  Injectable,
  Logger,
  NotFoundException,
  OnModuleDestroy,
  OnModuleInit,
  Optional,
} from "@nestjs/common";
import { InjectDataSource } from "@nestjs/typeorm";
import { Observable, Subject } from "rxjs";
import { DataSource } from "typeorm";

import { CloudinaryService } from "../cloudinary/cloudinary.service";
import {
  CUOTA_DIARIA_CHAT,
  DIAS_RETENCION_CHAT,
  MAX_ARCHIVO_CHAT,
  MAX_ARCHIVOS_DIA_CHAT,
  MIN_ARCHIVO_CHAT,
  pareceArchivoSinCifrar,
  publicIdDeArchivo,
  urlFirmadaDelChat,
} from "./chat-media";
import { AreaMiembrosService } from "./area-miembros";
import { MemberNotificationsService } from "./member-notifications.service";
import { Member } from "./members.entities";
import { esDuplicado, filas, filasEn } from "./members.db";
import {
  MAX_PINNED_CHATS,
  canAddToGroup,
  canStartChat,
  chatRefusedMessage,
  effectivePrivacy,
  isMutedNow,
  muteUntil,
  type MuteDuration,
} from "./members.rules";

/* ───────────────────────── Tiempo real ───────────────────────── */

export interface ChatEvent {
  type: "envelope" | "receipt" | "chat" | "ping";
  data: Record<string, unknown>;
}

/**
 * Conexiones abiertas por dispositivo (Server-Sent Events). Vive en la memoria
 * del proceso: con una sola instancia de la API basta. Si algún día hay
 * varias, esto pasa a Redis (publicar/suscribir).
 */
/** Canales abiertos a la vez por teléfono (el que reconecta reemplaza al viejo). */
export const MAX_CANALES_POR_DISPOSITIVO = 2;

@Injectable()
export class ChatHub {
  private readonly porDispositivo = new Map<string, Set<Subject<ChatEvent>>>();
  private readonly porMiembro = new Map<string, Set<string>>();

  conectar(memberId: string, deviceId: string): Observable<ChatEvent> {
    // Antes cada conexión quedaba abierta para siempre, con su latido. Se
    // cierran las más viejas en vez de rechazar la nueva: un teléfono que
    // reconecta reemplaza su canal colgado.
    const previos = [...(this.porDispositivo.get(deviceId) ?? [])];
    for (const viejo of previos.slice(
      0,
      Math.max(0, previos.length - (MAX_CANALES_POR_DISPOSITIVO - 1)),
    )) {
      viejo.complete();
      this.porDispositivo.get(deviceId)?.delete(viejo);
    }
    const s = new Subject<ChatEvent>();
    if (!this.porDispositivo.has(deviceId))
      this.porDispositivo.set(deviceId, new Set());
    this.porDispositivo.get(deviceId)!.add(s);
    if (!this.porMiembro.has(memberId))
      this.porMiembro.set(memberId, new Set());
    this.porMiembro.get(memberId)!.add(deviceId);
    const latido = setInterval(
      () => s.next({ type: "ping", data: { t: Date.now() } }),
      25_000,
    );
    return new Observable<ChatEvent>((obs) => {
      const sub = s.subscribe(obs);
      return () => {
        clearInterval(latido);
        sub.unsubscribe();
        const set = this.porDispositivo.get(deviceId);
        set?.delete(s);
        if (set && set.size === 0) {
          this.porDispositivo.delete(deviceId);
          this.porMiembro.get(memberId)?.delete(deviceId);
        }
      };
    });
  }

  conectado(deviceId: string) {
    return (this.porDispositivo.get(deviceId)?.size ?? 0) > 0;
  }

  aDispositivo(deviceId: string, e: ChatEvent) {
    this.porDispositivo.get(deviceId)?.forEach((s) => s.next(e));
  }

  aMiembro(memberId: string, e: ChatEvent) {
    for (const d of this.porMiembro.get(memberId) ?? [])
      this.aDispositivo(d, e);
  }

  /**
   * Corta los canales abiertos de un dispositivo cuya sesión se cerró. Sin
   * esto, un teléfono que se cerró desde otro (o con la contraseña temporal)
   * seguía recibiendo estados y avisos por el canal que ya tenía abierto. Al
   * completar, Nest termina la respuesta y el teléfono, al reconectar, recibe
   * 401.
   */
  desconectar(deviceId: string) {
    const abiertos = this.porDispositivo.get(deviceId);
    // Se copia antes: completar dispara la limpieza, que borra del mismo Set.
    for (const s of [...(abiertos ?? [])]) s.complete();
    this.porDispositivo.delete(deviceId);
    for (const [memberId, ds] of this.porMiembro) {
      ds.delete(deviceId);
      if (ds.size === 0) this.porMiembro.delete(memberId);
    }
  }
}

/* ───────────────────────── Tipos ───────────────────────── */

export interface DeviceKeysInput {
  identityKey: string;
  signingKey: string;
  signedPreKey: { id: number; publicKey: string; signature: string };
  oneTimePreKeys?: Array<{ id: number; publicKey: string }>;
}

export interface EnvelopeInput {
  deviceId: string;
  ciphertext: string;
}

const MAX_SOBRE = 64 * 1024;
/** Preclaves de un solo uso guardadas por teléfono (la app mantiene 50-100). */
export const MAX_PRECLAVES = 300;
/** Un mismo teléfono gasta una preclave de otro como mucho una vez al día. */
const OPK_CADA_MS = 24 * 60 * 60 * 1000;

@Injectable()
export class ChatService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(ChatService.name);
  /** "miTeléfono:suTeléfono" → cuándo se entregó la última preclave. */
  private readonly opkEntregadas = new Map<string, number>();
  private ultimaPodaOpk = 0;
  private limpieza: NodeJS.Timeout | null = null;

  constructor(
    @InjectDataSource() private readonly db: DataSource,
    private readonly hub: ChatHub,
    private readonly notifications: MemberNotificationsService,
    private readonly cloudinary: CloudinaryService,
    @Optional() private readonly area?: AreaMiembrosService,
  ) {}

  onModuleInit() {
    // Dos veces al día se borran de la nube los archivos del chat que ya
    // pasaron su tiempo de retención.
    this.limpieza = setInterval(
      () => void this.limpiarArchivosViejos().catch(() => undefined),
      12 * 60 * 60 * 1000,
    );
    this.limpieza.unref();
  }

  onModuleDestroy() {
    if (this.limpieza) clearInterval(this.limpieza);
  }

  /* ───────────── Dispositivos y preclaves ───────────── */

  /**
   * Registra (o renueva) las claves públicas del dispositivo de esta sesión.
   * Si el teléfono es nuevo, se le avisa a la dueña de la cuenta: un teléfono
   * agregado en silencio recibiría sus mensajes nuevos.
   */
  async registerDevice(
    member: Member,
    sessionId: string,
    k: DeviceKeysInput,
    deviceName = "",
  ) {
    const [d] = await filas<{
      id: string;
      identityKey: string;
      creado: boolean;
    }>(
      this.db,
      `INSERT INTO member_devices ("memberId", "sessionId", "identityKey", "signingKey",
                                   "signedPreKeyId", "signedPreKey", "signedPreKeySignature")
       VALUES ($1, $2, $3, $4, $5, $6, $7)
       ON CONFLICT ("sessionId") DO UPDATE
          SET "signedPreKeyId" = EXCLUDED."signedPreKeyId",
              "signedPreKey" = EXCLUDED."signedPreKey",
              "signedPreKeySignature" = EXCLUDED."signedPreKeySignature",
              "lastSeenAt" = now()
       RETURNING id, "identityKey", (xmax = 0) AS creado`,
      [
        member.id,
        sessionId,
        k.identityKey,
        k.signingKey,
        k.signedPreKey.id,
        k.signedPreKey.publicKey,
        k.signedPreKey.signature,
      ],
    );
    if (d.identityKey !== k.identityKey) {
      // La identidad de un dispositivo no cambia: si el teléfono la perdió,
      // debe registrarse como dispositivo nuevo (nueva sesión).
      throw new ConflictException({
        code: "DEVICE_IDENTITY_MISMATCH",
        message:
          "Este dispositivo ya tiene otra identidad. Cierra sesión y vuelve a entrar.",
      });
    }
    if (d.creado) {
      const nombre = deviceName.trim() || "un teléfono nuevo";
      this.notifications.notify(
        { memberIds: [member.id] },
        {
          category: "ACCOUNT",
          title: "Se agregó un teléfono a tu cuenta",
          body: `Se activó el chat en ${nombre}. Si no fuiste tú, cambia tu contraseña y cierra las demás sesiones.`,
          data: { route: "sessions" },
          urgent: false,
        },
      );
    }
    if (k.oneTimePreKeys?.length) await this.addPreKeys(d.id, k.oneTimePreKeys);
    return { deviceId: d.id, oneTimePreKeys: await this.preKeyCount(d.id) };
  }

  async deviceOfSession(sessionId: string) {
    const [d] = await filas<{ id: string }>(
      this.db,
      `SELECT id FROM member_devices WHERE "sessionId" = $1`,
      [sessionId],
    );
    if (!d) {
      throw new ConflictException({
        code: "DEVICE_NOT_REGISTERED",
        message: "Este teléfono todavía no tiene sus claves registradas.",
      });
    }
    return d.id;
  }

  /**
   * Guarda preclaves nuevas, sin pasar de MAX_PRECLAVES por teléfono (antes
   * cada llamada sumaba 200 más sin ningún tope).
   */
  async addPreKeys(
    deviceId: string,
    keys: Array<{ id: number; publicKey: string }>,
  ) {
    const libres = MAX_PRECLAVES - (await this.preKeyCount(deviceId));
    if (libres <= 0) return;
    for (const k of keys.slice(0, Math.min(200, libres))) {
      await this.db.query(
        `INSERT INTO member_prekeys ("deviceId", "keyId", "publicKey") VALUES ($1, $2, $3)
         ON CONFLICT DO NOTHING`,
        [deviceId, k.id, k.publicKey],
      );
    }
  }

  async preKeyCount(deviceId: string) {
    const [r] = await filas<{ n: number }>(
      this.db,
      `SELECT count(*)::int AS n FROM member_prekeys WHERE "deviceId" = $1`,
      [deviceId],
    );
    return r.n;
  }

  /** Dispositivos activos de un hermano (sesión vigente). */
  private dispositivosActivos(memberIds: string[]) {
    return filas<{ id: string; memberId: string }>(
      this.db,
      `SELECT d.id, d."memberId" FROM member_devices d
         JOIN member_sessions s ON s.id = d."sessionId"
        WHERE d."memberId" = ANY($1::uuid[]) AND s."revokedAt" IS NULL AND s."expiresAt" > now()`,
      [memberIds],
    );
  }

  /**
   * Paquetes de preclaves de los dispositivos de un hermano, con la fecha en
   * que se registró cada teléfono (`createdAt`) para que la app note uno
   * nuevo.
   *
   * Solo de alguien con quien comparto un chat (o de mí mismo): antes
   * cualquiera podía pedir las claves de toda la asociación, ver cuántos
   * teléfonos tenía cada persona y gastarle las preclaves. Un chat
   * compartido solo nace de direct() o de un grupo, que ya respetan la
   * privacidad de cada quien.
   *
   * Cada teléfono que pregunta gasta como mucho una preclave de un solo uso
   * por teléfono destino al día; si vuelve a preguntar (la app lo hace tras
   * un 409), recibe el paquete sin preclave, que X3DH acepta.
   */
  async bundles(viewer: Member, memberId: string, viewerDeviceId?: string) {
    const otro = memberId.toLowerCase();
    await this.assertPuedeEscribir(viewer.id, otro);
    if (otro !== viewer.id) {
      const [r] = await filas<{ ok: boolean }>(
        this.db,
        `SELECT EXISTS (SELECT 1 FROM chat_members a
                          JOIN chat_members b ON b."chatId" = a."chatId"
                         WHERE a."memberId" = $1 AND b."memberId" = $2) AS ok`,
        [viewer.id, otro],
      );
      if (!r?.ok)
        throw new NotFoundException("Esa persona no está disponible.");
    }
    const devs = await filas<Record<string, unknown> & { id: string }>(
      this.db,
      `SELECT d.id AS "deviceId", d."memberId", d."identityKey", d."signingKey", d."signedPreKeyId",
              d."signedPreKey", d."signedPreKeySignature", d."createdAt", d.id
         FROM member_devices d JOIN member_sessions s ON s.id = d."sessionId"
        WHERE d."memberId" = $1 AND s."revokedAt" IS NULL AND s."expiresAt" > now()`,
      [otro],
    );
    const ahora = Date.now();
    this.podarOpk(ahora);
    const out: Array<Record<string, unknown>> = [];
    for (const d of devs) {
      if (d.id === viewerDeviceId) continue;
      const llave = `${viewerDeviceId ?? viewer.id}:${d.id}`;
      const ultima = this.opkEntregadas.get(llave);
      let opk: { keyId: number; publicKey: string } | undefined;
      if (ultima === undefined || ahora - ultima >= OPK_CADA_MS) {
        [opk] = await filas<{ keyId: number; publicKey: string }>(
          this.db,
          `DELETE FROM member_prekeys WHERE ("deviceId", "keyId") IN (
             SELECT "deviceId", "keyId" FROM member_prekeys WHERE "deviceId" = $1 LIMIT 1
             FOR UPDATE SKIP LOCKED)
           RETURNING "keyId", "publicKey"`,
          [d.id],
        );
        if (opk) this.opkEntregadas.set(llave, ahora);
      }
      const { id: _id, ...resto } = d;
      void _id;
      out.push({
        ...resto,
        oneTimePreKeyId: opk?.keyId ?? null,
        oneTimePreKey: opk?.publicKey ?? null,
      });
    }
    return out;
  }

  private podarOpk(ahora: number) {
    if (ahora - this.ultimaPodaOpk < 10 * 60 * 1000) return;
    this.ultimaPodaOpk = ahora;
    for (const [k, t] of this.opkEntregadas)
      if (ahora - t >= OPK_CADA_MS) this.opkEntregadas.delete(k);
  }

  /** ¿Hay un bloqueo, en cualquier sentido, entre estas dos personas? */
  private async hayBloqueo(a: string, b: string): Promise<boolean> {
    if (a === b) return false;
    const [r] = await filas<{ n: number }>(
      this.db,
      `SELECT count(*)::int AS n FROM member_blocks
        WHERE ("blockerId" = $1 AND "blockedId" = $2) OR ("blockerId" = $2 AND "blockedId" = $1)`,
      [a, b],
    );
    return r.n > 0;
  }

  /** En un chat directo: el otro miembro (o null si ya no está). */
  private async otroDelDirecto(chatId: string, meId: string) {
    const [o] = await filas<{ memberId: string }>(
      this.db,
      `SELECT "memberId" FROM chat_members WHERE "chatId" = $1 AND "memberId" <> $2 LIMIT 1`,
      [chatId, meId],
    );
    return o?.memberId ?? null;
  }

  /** Con alguien bloqueado (en cualquier sentido) no se puede chatear. */
  private async assertPuedeEscribir(a: string, b: string) {
    if (a === b) return;
    if (await this.hayBloqueo(a, b))
      throw new ForbiddenException("No puedes escribirle a esa persona.");
    const [m] = await filas<{ status: string }>(
      this.db,
      `SELECT status FROM members WHERE id = $1`,
      [b],
    );
    if (!m || m.status !== "ACTIVE")
      throw new NotFoundException("Esa persona no está disponible.");
  }

  /* ───────────── Chats ───────────── */

  private async soyMiembro(chatId: string, memberId: string) {
    const [r] = await filas<{ role: string; kind: string }>(
      this.db,
      `SELECT cm.role, c.kind FROM chat_members cm JOIN chats c ON c.id = cm."chatId"
        WHERE cm."chatId" = $1 AND cm."memberId" = $2`,
      [chatId, memberId],
    );
    if (!r)
      throw new NotFoundException("Ese chat no existe o ya no estás en él.");
    return r;
  }

  async direct(me: Member, otherIdRaw: string) {
    // La llave del chat directo se arma con los dos ids en texto: en
    // minúsculas, como los devuelve Postgres, para no abrir un chat repetido.
    const otherId = otherIdRaw.toLowerCase();
    if (otherId === me.id)
      throw new BadRequestException("No puedes abrir un chat contigo mismo.");
    await this.assertPuedeEscribir(me.id, otherId);
    const clave = [me.id, otherId].sort().join(":");
    // La privacidad de "quién me escribe" solo frena chats nuevos: si ya
    // hablaban, la conversación sigue (por eso no va en assertPuedeEscribir,
    // que también usan las claves de los chats que ya existen).
    const [existente] = await filas<{ id: string }>(
      this.db,
      `SELECT id FROM chats WHERE "directKey" = $1`,
      [clave],
    );
    if (!existente) {
      const [otro] = await filas<{ churchId: string; privacy: unknown }>(
        this.db,
        `SELECT "churchId", privacy FROM members WHERE id = $1`,
        [otherId],
      );
      const privacidad = effectivePrivacy(otro?.privacy);
      if (!canStartChat(privacidad, otro?.churchId === me.churchId)) {
        throw new ForbiddenException({
          code: "MESSAGES_NOT_ALLOWED",
          message: chatRefusedMessage(privacidad.messages),
        });
      }
    }
    const [c] = await filas<{ id: string }>(
      this.db,
      `INSERT INTO chats (kind, "directKey", "createdById") VALUES ('DIRECT', $1, $2)
       ON CONFLICT ("directKey") WHERE "directKey" IS NOT NULL DO UPDATE SET "directKey" = EXCLUDED."directKey"
       RETURNING id`,
      [clave, me.id],
    );
    await this.db.query(
      `INSERT INTO chat_members ("chatId", "memberId") VALUES ($1, $2), ($1, $3) ON CONFLICT DO NOTHING`,
      [c.id, me.id, otherId],
    );
    return this.detail(me, c.id);
  }

  /** Ids pedidos sin repetir, en minúsculas y sin incluirme. */
  private idsPedidos(me: Member, ids: string[]) {
    return [
      ...new Set(
        ids.map((id) => id.toLowerCase()).filter((id) => id !== me.id),
      ),
    ].slice(0, 500);
  }

  /**
   * Separa a quién sí se puede meter en un grupo: cuentas activas, sin
   * bloqueo en ningún sentido y cuya privacidad de grupos me lo permite. A
   * los demás no se les mete y se devuelven en `skipped`, para que la app
   * quite solo esas filas en vez de fallar el grupo entero.
   */
  private async quienesSePuedenAgregar(
    me: Member,
    ids: string[],
  ): Promise<{ aceptados: string[]; omitidos: string[] }> {
    if (ids.length === 0) return { aceptados: [], omitidos: [] };
    const filasMiembros = await filas<{
      id: string;
      churchId: string;
      status: string;
      privacy: unknown;
      blocked: boolean;
    }>(
      this.db,
      `SELECT m.id, m."churchId", m.status, m.privacy,
              EXISTS (SELECT 1 FROM member_blocks b
                       WHERE (b."blockerId" = $1 AND b."blockedId" = m.id)
                          OR (b."blockerId" = m.id AND b."blockedId" = $1)) AS blocked
         FROM members m WHERE m.id = ANY($2::uuid[])`,
      [me.id, ids],
    );
    const porId = new Map(filasMiembros.map((f) => [f.id, f]));
    const aceptados: string[] = [];
    const omitidos: string[] = [];
    for (const id of ids) {
      const f = porId.get(id);
      const puede =
        !!f &&
        f.status === "ACTIVE" &&
        !f.blocked &&
        canAddToGroup(effectivePrivacy(f.privacy), f.churchId === me.churchId);
      (puede ? aceptados : omitidos).push(id);
    }
    return { aceptados, omitidos };
  }

  /**
   * Un grupo creado antes con el mismo id del teléfono (reintento): si es mío
   * lo devuelvo tal cual; si es de otro, el id no se puede reusar.
   */
  private async grupoYaCreado(me: Member, chatId: string, pedidos: string[]) {
    const [c] = await filas<{ kind: string; createdById: string | null }>(
      this.db,
      `SELECT kind, "createdById" FROM chats WHERE id = $1`,
      [chatId],
    );
    if (!c) return null;
    if (c.kind === "DIRECT" || c.createdById !== me.id) {
      throw new ConflictException("Ese identificador ya está en uso.");
    }
    const chat = await this.detail(me, chatId);
    const dentro = new Set(chat.members.map((m) => m.id));
    return { ...chat, skipped: pedidos.filter((id) => !dentro.has(id)) };
  }

  async createGroup(
    me: Member,
    input: {
      id?: string;
      title: string;
      memberIds: string[];
      kind: "GROUP" | "CHANNEL";
    },
  ) {
    const pedidos = this.idsPedidos(me, input.memberIds);
    const clientId = input.id?.toLowerCase();
    if (clientId) {
      const ya = await this.grupoYaCreado(me, clientId, pedidos);
      if (ya) return ya;
    }
    const { aceptados, omitidos } = await this.quienesSePuedenAgregar(
      me,
      pedidos,
    );
    const chatId = clientId ?? randomUUID();
    try {
      // Todo o nada: el grupo, su administrador y los demás.
      await this.db.transaction(async (t) => {
        await t.query(
          `INSERT INTO chats (id, kind, title, "createdById") VALUES ($1, $2, $3, $4)`,
          [chatId, input.kind, input.title.trim(), me.id],
        );
        await t.query(
          `INSERT INTO chat_members ("chatId", "memberId", role) VALUES ($1, $2, 'ADMIN')`,
          [chatId, me.id],
        );
        if (aceptados.length) {
          await t.query(
            `INSERT INTO chat_members ("chatId", "memberId")
             SELECT $1::uuid, unnest($2::uuid[]) ON CONFLICT DO NOTHING`,
            [chatId, aceptados],
          );
        }
      });
    } catch (e) {
      // Dos reintentos a la vez: el otro ganó y el grupo ya existe.
      if (clientId && esDuplicado(e)) {
        const ya = await this.grupoYaCreado(me, clientId, pedidos);
        if (ya) return ya;
      }
      throw e;
    }
    for (const id of aceptados)
      this.hub.aMiembro(id, { type: "chat", data: { chatId } });
    return { ...(await this.detail(me, chatId)), skipped: omitidos };
  }

  async rename(me: Member, chatId: string, title: string) {
    const r = await this.soyMiembro(chatId, me.id);
    if (r.kind === "DIRECT" || r.role !== "ADMIN")
      throw new ForbiddenException(
        "Solo un administrador del grupo puede cambiar el nombre.",
      );
    await this.db.query(`UPDATE chats SET title = $2 WHERE id = $1`, [
      chatId,
      title.trim(),
    ]);
    await this.avisarCambio(chatId);
    return this.detail(me, chatId);
  }

  async addMembers(me: Member, chatId: string, memberIds: string[]) {
    const r = await this.soyMiembro(chatId, me.id);
    if (r.kind === "DIRECT" || r.role !== "ADMIN")
      throw new ForbiddenException(
        "Solo un administrador del grupo puede agregar personas.",
      );
    const pedidos = this.idsPedidos(me, memberIds);
    // Quien ya está en el grupo no se vuelve a revisar ni cuenta como omitido.
    const yaEstan = new Set(
      (
        await filas<{ memberId: string }>(
          this.db,
          `SELECT "memberId" FROM chat_members WHERE "chatId" = $1 AND "memberId" = ANY($2::uuid[])`,
          [chatId, pedidos],
        )
      ).map((f) => f.memberId),
    );
    const { aceptados, omitidos } = await this.quienesSePuedenAgregar(
      me,
      pedidos.filter((id) => !yaEstan.has(id)),
    );
    if (aceptados.length) {
      // Una sola sentencia: entran todos los aceptados o ninguno (antes, un
      // 403 a mitad del ciclo dejaba adentro a los primeros).
      await this.db.query(
        `INSERT INTO chat_members ("chatId", "memberId")
         SELECT $1::uuid, unnest($2::uuid[]) ON CONFLICT DO NOTHING`,
        [chatId, aceptados],
      );
      await this.avisarCambio(chatId);
    }
    return { ...(await this.detail(me, chatId)), skipped: omitidos };
  }

  async removeMember(me: Member, chatId: string, memberId: string) {
    const r = await this.soyMiembro(chatId, me.id);
    if (r.kind === "DIRECT")
      throw new BadRequestException(
        "De un chat directo no se sale: se puede bloquear.",
      );
    if (memberId !== me.id && r.role !== "ADMIN") {
      throw new ForbiddenException(
        "Solo un administrador del grupo puede sacar a alguien.",
      );
    }
    await this.db.query(
      `DELETE FROM chat_members WHERE "chatId" = $1 AND "memberId" = $2`,
      [chatId, memberId],
    );
    // Si se fue el último administrador, el más antiguo pasa a serlo.
    await this.db.query(
      `UPDATE chat_members SET role = 'ADMIN'
        WHERE "chatId" = $1 AND NOT EXISTS (SELECT 1 FROM chat_members WHERE "chatId" = $1 AND role = 'ADMIN')
          AND "memberId" = (SELECT "memberId" FROM chat_members WHERE "chatId" = $1 ORDER BY "joinedAt" LIMIT 1)`,
      [chatId],
    );
    this.hub.aMiembro(memberId, {
      type: "chat",
      data: { chatId, removed: true },
    });
    await this.avisarCambio(chatId);
  }

  async setRole(
    me: Member,
    chatId: string,
    memberId: string,
    role: "ADMIN" | "MEMBER",
  ) {
    const r = await this.soyMiembro(chatId, me.id);
    if (r.role !== "ADMIN" || r.kind === "DIRECT")
      throw new ForbiddenException(
        "Solo un administrador del grupo puede hacerlo.",
      );
    await this.db.query(
      `UPDATE chat_members SET role = $3 WHERE "chatId" = $1 AND "memberId" = $2`,
      [chatId, memberId, role],
    );
    await this.avisarCambio(chatId);
  }

  private async avisarCambio(chatId: string) {
    const ms = await filas<{ memberId: string }>(
      this.db,
      `SELECT "memberId" FROM chat_members WHERE "chatId" = $1`,
      [chatId],
    );
    for (const m of ms)
      this.hub.aMiembro(m.memberId, { type: "chat", data: { chatId } });
  }

  async list(me: Member) {
    const ahora = new Date();
    const crudos = await filas<
      Record<string, unknown> & {
        id: string;
        kind: string;
        mutedFlag: boolean;
        mutedUntil: Date | null;
      }
    >(
      this.db,
      `SELECT c.id, c.kind, c.title, c."lastMessageAt", c."createdAt", cm.role,
              cm.muted AS "mutedFlag", cm."mutedUntil",
              cm."pinnedAt" IS NOT NULL AS pinned, cm."archivedAt" IS NOT NULL AS archived,
              (SELECT count(*)::int FROM chat_receipts r JOIN chat_messages m ON m.id = r."messageId"
                WHERE m."chatId" = c.id AND r."memberId" = $1 AND r."readAt" IS NULL) AS unread
         FROM chat_members cm JOIN chats c ON c.id = cm."chatId"
        WHERE cm."memberId" = $1
        ORDER BY cm."pinnedAt" DESC NULLS LAST, COALESCE(c."lastMessageAt", c."createdAt") DESC
        LIMIT 300`,
      [me.id],
    );
    if (crudos.length === 0) return [];
    // Fijados primero (el último que se fijó arriba) y luego por actividad.
    // El silencio que ya venció se informa como apagado.
    const chats = crudos.map(({ mutedFlag, mutedUntil, ...c }) => {
      const muted = isMutedNow(mutedFlag, mutedUntil, ahora);
      return { ...c, muted, mutedUntil: muted ? mutedUntil : null };
    });
    const miembros = await filas<{
      chatId: string;
      id: string;
      displayName: string;
      photoUrl: string | null;
      role: string;
    }>(
      this.db,
      `SELECT cm."chatId", m.id, m."displayName", m."photoUrl", cm.role
         FROM chat_members cm JOIN members m ON m.id = cm."memberId"
        WHERE cm."chatId" = ANY($1::uuid[])`,
      [chats.map((c) => c.id)],
    );
    return chats.map((c) => ({
      ...c,
      members: miembros
        .filter((m) => m.chatId === c.id)
        .map(({ chatId: _c, ...m }) => (void _c, m)),
    }));
  }

  async detail(me: Member, chatId: string) {
    await this.soyMiembro(chatId, me.id);
    const all = await this.list(me);
    const c = all.find((x) => x.id === chatId);
    if (!c) throw new NotFoundException("Ese chat no existe.");
    return c;
  }

  /* ───────────── Silenciar, fijar y archivar (solo para mí) ───────────── */

  /** Silencia el chat por un rato o siempre; null lo vuelve a activar. */
  async setMuted(me: Member, chatId: string, duration: MuteDuration | null) {
    await this.soyMiembro(chatId, me.id);
    if (!duration) {
      await this.db.query(
        `UPDATE chat_members SET muted = false, "mutedUntil" = NULL WHERE "chatId" = $1 AND "memberId" = $2`,
        [chatId, me.id],
      );
      return { muted: false };
    }
    const hasta = muteUntil(duration);
    await this.db.query(
      `UPDATE chat_members SET muted = true, "mutedUntil" = $3 WHERE "chatId" = $1 AND "memberId" = $2`,
      [chatId, me.id, hasta],
    );
    return { muted: true, mutedUntil: hasta ? hasta.toISOString() : null };
  }

  /**
   * Fija o suelta un chat. Fijar dos veces no cambia su lugar. El tope se
   * revisa con un candado por persona: dos toques casi simultáneos en chats
   * distintos no pueden dejar cuatro fijados.
   */
  async setPinned(me: Member, chatId: string, on: boolean) {
    await this.soyMiembro(chatId, me.id);
    if (!on) {
      await this.db.query(
        `UPDATE chat_members SET "pinnedAt" = NULL WHERE "chatId" = $1 AND "memberId" = $2`,
        [chatId, me.id],
      );
      return { pinned: false };
    }
    await this.db.transaction(async (t) => {
      await t.query(`SELECT pg_advisory_xact_lock(hashtext($1))`, [
        `chat-pin:${me.id}`,
      ]);
      const [fila] = await filasEn<{ pinnedAt: Date | null }>(
        t,
        `SELECT "pinnedAt" FROM chat_members WHERE "chatId" = $1 AND "memberId" = $2`,
        [chatId, me.id],
      );
      if (!fila || fila.pinnedAt) return;
      const [cuenta] = await filasEn<{ n: number }>(
        t,
        `SELECT count(*)::int AS n FROM chat_members WHERE "memberId" = $1 AND "pinnedAt" IS NOT NULL`,
        [me.id],
      );
      if (cuenta.n >= MAX_PINNED_CHATS) {
        throw new BadRequestException(
          `Puedes fijar hasta ${MAX_PINNED_CHATS} chats.`,
        );
      }
      await t.query(
        `UPDATE chat_members SET "pinnedAt" = now() WHERE "chatId" = $1 AND "memberId" = $2`,
        [chatId, me.id],
      );
    });
    return { pinned: true };
  }

  /** Archiva o saca del archivo. Un mensaje nuevo de otro lo saca solo (ver send). */
  async setArchived(me: Member, chatId: string, on: boolean) {
    await this.soyMiembro(chatId, me.id);
    await this.db.query(
      `UPDATE chat_members SET "archivedAt" = ${on ? `COALESCE("archivedAt", now())` : "NULL"}
        WHERE "chatId" = $1 AND "memberId" = $2`,
      [chatId, me.id],
    );
    return { archived: on };
  }

  /* ───────────── Mensajes ───────────── */

  /**
   * Guarda un mensaje con un sobre cifrado por cada dispositivo destino. Si
   * falta algún dispositivo (alguien entró desde un teléfono nuevo) o sobra
   * alguno, responde 409 con la lista para que el teléfono cifre de nuevo.
   * Repetir el envío con el mismo id no duplica nada.
   */
  async send(
    me: Member,
    myDeviceId: string,
    chatId: string,
    id: string,
    envelopes: EnvelopeInput[],
  ) {
    const yo = await this.soyMiembro(chatId, me.id);
    // En un canal solo publican sus administradores (los demás leen).
    if (yo.kind === "CHANNEL" && yo.role !== "ADMIN") {
      throw new ForbiddenException(
        "En este canal solo publican sus administradores.",
      );
    }
    // Un bloqueo corta también el chat directo que ya existía: antes solo se
    // revisaba al abrirlo, y quien fue bloqueado seguía escribiendo (con push
    // y todo). Se revisa antes de guardar nada.
    if (yo.kind === "DIRECT") {
      // Los mensajes privados son de la etapa 4: si la Junta los vuelve a
      // cerrar, los chats directos que ya existían tampoco reciben más.
      await this.area?.exigir("mensajesPrivados");
      const otro = await this.otroDelDirecto(chatId, me.id);
      if (otro && (await this.hayBloqueo(me.id, otro)))
        throw new ForbiddenException("No puedes escribirle a esa persona.");
    }
    const [ya] = await filas<{ createdAt: Date }>(
      this.db,
      `SELECT "createdAt" FROM chat_messages WHERE id = $1 AND "senderId" = $2`,
      [id, me.id],
    );
    if (ya) return { id, createdAt: ya.createdAt, duplicate: true };

    const miembros = await filas<{
      memberId: string;
      muted: boolean;
      mutedUntil: Date | null;
    }>(
      this.db,
      `SELECT "memberId", muted, "mutedUntil" FROM chat_members WHERE "chatId" = $1`,
      [chatId],
    );
    const esperados = (
      await this.dispositivosActivos(miembros.map((m) => m.memberId))
    ).filter((d) => d.id !== myDeviceId);
    const dados = new Set(envelopes.map((e) => e.deviceId));
    // Dos sobres para el mismo teléfono chocarían con la llave del sobre y
    // se confundirían con un mensaje repetido: se rechazan antes.
    if (dados.size !== envelopes.length) {
      throw new BadRequestException("Hay sobres repetidos para un teléfono.");
    }
    const faltan = esperados.filter((d) => !dados.has(d.id));
    const idsEsperados = new Set(esperados.map((d) => d.id));
    const sobran = [...dados].filter((d) => !idsEsperados.has(d));
    if (faltan.length || sobran.length) {
      throw new ConflictException({
        code: "DEVICES_MISMATCH",
        message: "Cambió la lista de teléfonos del chat.",
        missing: faltan,
        extra: sobran,
      });
    }
    if (envelopes.some((e) => e.ciphertext.length > MAX_SOBRE)) {
      throw new BadRequestException("El mensaje es demasiado grande.");
    }

    const destinatarios = miembros
      .map((m) => m.memberId)
      .filter((m) => m !== me.id);
    let creado: Date;
    try {
      creado = await this.db.transaction(async (t) => {
        const [m] = await filasEn<{ createdAt: Date }>(
          t,
          `INSERT INTO chat_messages (id, "chatId", "senderId", "senderDeviceId") VALUES ($1, $2, $3, $4)
           RETURNING "createdAt"`,
          [id, chatId, me.id, myDeviceId],
        );
        for (const e of envelopes) {
          await t.query(
            `INSERT INTO chat_envelopes ("messageId", "deviceId", ciphertext) VALUES ($1, $2, $3)`,
            [id, e.deviceId, e.ciphertext],
          );
        }
        for (const r of destinatarios) {
          await t.query(
            `INSERT INTO chat_receipts ("messageId", "memberId") VALUES ($1, $2)`,
            [id, r],
          );
        }
        await t.query(`UPDATE chats SET "lastMessageAt" = $2 WHERE id = $1`, [
          chatId,
          m.createdAt,
        ]);
        // Como en WhatsApp: un mensaje nuevo saca el chat del archivo de
        // quienes lo reciben (a quien escribe no le cambia nada).
        await t.query(
          `UPDATE chat_members SET "archivedAt" = NULL
            WHERE "chatId" = $1 AND "memberId" <> $2 AND "archivedAt" IS NOT NULL`,
          [chatId, me.id],
        );
        return m.createdAt;
      });
    } catch (e) {
      if (!esDuplicado(e)) throw e;
      // Dos envíos del mismo mensaje a la vez: el otro ya lo guardó.
      const [otro] = await filas<{ createdAt: Date }>(
        this.db,
        `SELECT "createdAt" FROM chat_messages WHERE id = $1 AND "senderId" = $2`,
        [id, me.id],
      );
      if (otro) return { id, createdAt: otro.createdAt, duplicate: true };
      throw new ConflictException(
        "Ese identificador de mensaje ya está en uso.",
      );
    }

    // Entrega inmediata a quien esté conectado; push a quien no, salvo que
    // haya silenciado este chat (el mensaje le llega igual, sin sonar).
    const ahora = new Date();
    const silenciados = new Set(
      miembros
        .filter((m) => isMutedNow(m.muted, m.mutedUntil, ahora))
        .map((m) => m.memberId),
    );
    const porDispositivo = new Map(esperados.map((d) => [d.id, d.memberId]));
    const sinConexion = new Set<string>();
    for (const e of envelopes) {
      const evento: ChatEvent = {
        type: "envelope",
        data: {
          messageId: id,
          chatId,
          senderId: me.id,
          senderDeviceId: myDeviceId,
          createdAt: creado,
          ciphertext: e.ciphertext,
        },
      };
      if (this.hub.conectado(e.deviceId)) {
        this.hub.aDispositivo(e.deviceId, evento);
      } else {
        const dueno = porDispositivo.get(e.deviceId);
        if (dueno && dueno !== me.id && !silenciados.has(dueno))
          sinConexion.add(dueno);
      }
    }
    if (sinConexion.size) {
      const [c] = await filas<{ kind: string; title: string | null }>(
        this.db,
        `SELECT kind, title FROM chats WHERE id = $1`,
        [chatId],
      );
      this.notifications.notify(
        { memberIds: [...sinConexion] },
        {
          category: c?.kind === "DIRECT" ? "MESSAGES" : "GROUPS",
          title: c?.kind === "DIRECT" ? me.displayName : (c?.title ?? "Grupo"),
          body:
            c?.kind === "DIRECT"
              ? "Nuevo mensaje"
              : `${me.displayName}: nuevo mensaje`,
          data: { route: "chat", id: chatId },
          inbox: false,
        },
      );
    }
    return { id, createdAt: creado, duplicate: false };
  }

  /** Sobres pendientes de este dispositivo. */
  inbox(deviceId: string) {
    return filas<Record<string, unknown>>(
      this.db,
      `SELECT e."messageId", m."chatId", m."senderId", m."senderDeviceId", m."createdAt", e.ciphertext
         FROM chat_envelopes e JOIN chat_messages m ON m.id = e."messageId"
        WHERE e."deviceId" = $1 AND e."deliveredAt" IS NULL
        ORDER BY m."createdAt" ASC LIMIT 300`,
      [deviceId],
    );
  }

  /** El teléfono confirma que recibió: se borra el contenido cifrado y se avisa "entregado". */
  async ack(me: Member, deviceId: string, messageIds: string[]) {
    if (messageIds.length === 0) return;
    await this.db.query(
      `UPDATE chat_envelopes SET "deliveredAt" = now(), ciphertext = NULL
        WHERE "deviceId" = $1 AND "messageId" = ANY($2::uuid[]) AND "deliveredAt" IS NULL`,
      [deviceId, messageIds],
    );
    const nuevos = await filas<{
      messageId: string;
      chatId: string;
      senderId: string;
    }>(
      this.db,
      `UPDATE chat_receipts r SET "deliveredAt" = now()
         FROM chat_messages m
        WHERE m.id = r."messageId" AND r."memberId" = $1 AND r."messageId" = ANY($2::uuid[]) AND r."deliveredAt" IS NULL
        RETURNING r."messageId", m."chatId", m."senderId"`,
      [me.id, messageIds],
    );
    for (const n of nuevos)
      await this.emitirEstado(n.senderId, n.chatId, n.messageId);
  }

  /** "Leí hasta aquí": todos los mensajes de otros hasta ese, en ese chat. */
  async read(me: Member, chatId: string, upTo: string) {
    const yo = await this.soyMiembro(chatId, me.id);
    // Con un bloqueo en un chat directo, la otra persona tampoco se entera
    // de que leí (no se le emite el estado en vivo).
    let callar = false;
    if (yo.kind === "DIRECT") {
      const otro = await this.otroDelDirecto(chatId, me.id);
      callar = !!otro && (await this.hayBloqueo(me.id, otro));
    }
    const leidos = await filas<{ messageId: string; senderId: string }>(
      this.db,
      `UPDATE chat_receipts r SET "readAt" = now(), "deliveredAt" = COALESCE(r."deliveredAt", now())
         FROM chat_messages m
        WHERE m.id = r."messageId" AND m."chatId" = $1 AND r."memberId" = $2 AND r."readAt" IS NULL
          AND m."createdAt" <= (SELECT "createdAt" FROM chat_messages WHERE id = $3)
        RETURNING r."messageId", m."senderId"`,
      [chatId, me.id, upTo],
    );
    if (!callar)
      for (const l of leidos)
        await this.emitirEstado(l.senderId, chatId, l.messageId);
    return { read: leidos.length };
  }

  /**
   * Estado agregado de un mensaje para su autor: entregado cuando llegó a
   * todos; leído cuando todos lo leyeron. Quien apagó sus confirmaciones de
   * lectura cuenta solo como "entregado", y quien las apagó tampoco ve las
   * de los demás.
   */
  async statusOf(senderId: string, messageIds: string[]) {
    if (messageIds.length === 0) return [];
    const [autor] = await filas<{ privacy: unknown }>(
      this.db,
      `SELECT privacy FROM members WHERE id = $1`,
      [senderId],
    );
    const autorVeLecturas = effectivePrivacy(autor?.privacy).readReceipts;
    const rows = await filas<{
      messageId: string;
      deliveredAt: Date | null;
      readAt: Date | null;
      privacy: unknown;
      memberId: string;
    }>(
      this.db,
      `SELECT r."messageId", r."deliveredAt", r."readAt", m.privacy, r."memberId"
         FROM chat_receipts r JOIN chat_messages cm ON cm.id = r."messageId"
         JOIN members m ON m.id = r."memberId"
        WHERE r."messageId" = ANY($1::uuid[]) AND cm."senderId" = $2`,
      [messageIds, senderId],
    );
    const porMensaje = new Map<string, typeof rows>();
    for (const r of rows) {
      if (!porMensaje.has(r.messageId)) porMensaje.set(r.messageId, []);
      porMensaje.get(r.messageId)!.push(r);
    }
    return messageIds.map((id) => {
      const rs = porMensaje.get(id) ?? [];
      const entregado = rs.length > 0 && rs.every((r) => r.deliveredAt);
      const leido =
        autorVeLecturas &&
        rs.length > 0 &&
        rs.every((r) => r.readAt && effectivePrivacy(r.privacy).readReceipts);
      const lectores = autorVeLecturas
        ? rs
            .filter((r) => r.readAt && effectivePrivacy(r.privacy).readReceipts)
            .map((r) => r.memberId)
        : [];
      return {
        messageId: id,
        status: leido ? "read" : entregado ? "delivered" : "sent",
        readBy: lectores,
      };
    });
  }

  private async emitirEstado(
    senderId: string,
    chatId: string,
    messageId: string,
  ) {
    const [s] = await this.statusOf(senderId, [messageId]);
    this.hub.aMiembro(senderId, { type: "receipt", data: { chatId, ...s } });
  }

  /** Estados de mis mensajes de los últimos días (para ponerse al día al reconectar). */
  async myStatuses(me: Member, since: Date) {
    const ids = await filas<{ id: string; chatId: string }>(
      this.db,
      `SELECT id, "chatId" FROM chat_messages WHERE "senderId" = $1 AND "createdAt" > $2 ORDER BY "createdAt" DESC LIMIT 500`,
      [me.id, since],
    );
    const st = await this.statusOf(
      me.id,
      ids.map((i) => i.id),
    );
    const chat = new Map(ids.map((i) => [i.id, i.chatId]));
    return st.map((s) => ({ ...s, chatId: chat.get(s.messageId) }));
  }

  stream(memberId: string, deviceId: string) {
    void this.db
      .query(`UPDATE member_devices SET "lastSeenAt" = now() WHERE id = $1`, [
        deviceId,
      ])
      .catch(() => undefined);
    return this.hub.conectar(memberId, deviceId);
  }

  /* ───────────── Archivos cifrados y respaldo ───────────── */

  /** Lo que la persona ya subió en las últimas 24 horas. */
  private async usoDelDia(memberId: string) {
    const [u] = await filas<{ bytes: string | number; n: number }>(
      this.db,
      `SELECT COALESCE(sum(bytes), 0) AS bytes, count(*)::int AS n
         FROM chat_media WHERE "memberId" = $1 AND "createdAt" > now() - interval '1 day'`,
      [memberId],
    );
    return { bytes: Number(u?.bytes ?? 0), n: u?.n ?? 0 };
  }

  /**
   * Cuota diaria de archivos (se revisa antes de recibir el archivo y otra
   * vez con su tamaño real).
   */
  async revisarCuota(memberId: string, bytesNuevos = 0) {
    const uso = await this.usoDelDia(memberId);
    if (
      uso.n >= MAX_ARCHIVOS_DIA_CHAT ||
      uso.bytes + bytesNuevos > CUOTA_DIARIA_CHAT
    ) {
      throw new HttpException(
        {
          statusCode: HttpStatus.TOO_MANY_REQUESTS,
          message: "Llegaste al límite de archivos de hoy. Intenta mañana.",
        },
        HttpStatus.TOO_MANY_REQUESTS,
      );
    }
  }

  /**
   * Sube un archivo YA CIFRADO en el teléfono. Antes cualquier miembro podía
   * subir lo que fuera (fotos y videos a la vista, páginas) sin límite ni
   * registro, como alojamiento gratis a nombre de la asociación. Ahora: solo
   * lo que parece cifrado, con tope por archivo y por día, guardado como
   * archivo crudo privado y anotado a nombre de quien lo subió (para la
   * cuota, para borrarlo con su cuenta y para limpiarlo cuando envejece).
   */
  async uploadEncrypted(memberId: string, buffer: Buffer, chatId?: string) {
    if (buffer.length < MIN_ARCHIVO_CHAT) {
      throw new BadRequestException("El archivo no es válido.");
    }
    if (buffer.length > MAX_ARCHIVO_CHAT) {
      throw new BadRequestException("El archivo puede pesar hasta 25 MB.");
    }
    if (pareceArchivoSinCifrar(buffer)) {
      throw new BadRequestException(
        "El archivo debe ir cifrado desde la app. Actualízala e intenta de nuevo.",
      );
    }
    if (chatId) {
      const yo = await this.soyMiembro(chatId, memberId);
      if (yo.kind === "CHANNEL" && yo.role !== "ADMIN") {
        throw new ForbiddenException(
          "En este canal solo publican sus administradores.",
        );
      }
    }
    await this.revisarCuota(memberId, buffer.length);
    const id = randomUUID();
    const subido = await this.cloudinary.uploadPrivateDocument(
      buffer,
      publicIdDeArchivo(id),
    );
    try {
      await this.db.query(
        `INSERT INTO chat_media (id, "memberId", "publicId", bytes) VALUES ($1, $2, $3, $4)`,
        [id, memberId, subido.publicId, buffer.length],
      );
    } catch (e) {
      // Sin registro no se podría borrar nunca: mejor no dejarlo en la nube.
      await this.cloudinary.deletePrivateDocument(subido.publicId);
      throw e;
    }
    return { url: urlFirmadaDelChat(subido.publicId) };
  }

  /** Borra de la nube los archivos del chat que pasaron su retención. */
  async limpiarArchivosViejos() {
    const viejos = await filas<{ id: string; publicId: string }>(
      this.db,
      `SELECT id, "publicId" FROM chat_media
        WHERE "createdAt" < now() - make_interval(days => $1)
        ORDER BY "createdAt" LIMIT 200`,
      [DIAS_RETENCION_CHAT],
    );
    if (viejos.length === 0) return 0;
    for (const v of viejos)
      await this.cloudinary.deletePrivateDocument(v.publicId);
    await this.db.query(`DELETE FROM chat_media WHERE id = ANY($1::uuid[])`, [
      viejos.map((v) => v.id),
    ]);
    this.logger.log(`Archivos del chat vencidos borrados: ${viejos.length}`);
    return viejos.length;
  }

  async putBackup(memberId: string, blob: string) {
    await this.db.query(
      `INSERT INTO chat_backups ("memberId", blob, "updatedAt") VALUES ($1, $2, now())
       ON CONFLICT ("memberId") DO UPDATE SET blob = EXCLUDED.blob, version = chat_backups.version + 1, "updatedAt" = now()`,
      [memberId, blob],
    );
  }

  async getBackup(memberId: string) {
    const [b] = await filas<{ blob: string; updatedAt: Date; version: number }>(
      this.db,
      `SELECT blob, "updatedAt", version FROM chat_backups WHERE "memberId" = $1`,
      [memberId],
    );
    if (!b) throw new NotFoundException("No tienes respaldo guardado.");
    return b;
  }

  /**
   * Entrega el respaldo (la contraseña ya se revisó) y le avisa a la dueña:
   * si no fue ella, sabe que alguien más tiene su contraseña.
   */
  async downloadBackup(member: Member, deviceName = "") {
    const b = await this.getBackup(member.id);
    const nombre = deviceName.trim() || "un teléfono";
    this.notifications.notify(
      { memberIds: [member.id] },
      {
        category: "ACCOUNT",
        title: "Se descargó tu copia del chat",
        body: `Se recuperó tu copia del chat en ${nombre}. Si no fuiste tú, cambia tu contraseña y cierra las demás sesiones.`,
        data: { route: "sessions" },
        urgent: false,
      },
    );
    return b;
  }
}
