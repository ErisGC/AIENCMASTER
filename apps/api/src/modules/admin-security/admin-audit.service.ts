import { Injectable, Logger } from "@nestjs/common";
import { InjectRepository } from "@nestjs/typeorm";
import { Repository } from "typeorm";

import { AdminActionLog } from "./admin-action-log.entity";

export type AuditLogInput = {
  actorAdminAccountId?: string | null;
  actorDeviceId?: string | null;
  actionType: string;
  targetType: string;
  targetId?: string | null;
  description: string;
  ip?: string | null;
  userAgent?: string | null;
  metadata?: Record<string, unknown> | null;
};

/*
 * Topes de tamaño de cada fila. Varios campos vienen de cabeceras que manda
 * el cliente (User-Agent, Referer, Origin, la URL con su query): sin tope,
 * cada petición podía guardar hasta ~16 KB y llenar la base.
 */
type Topes = {
  description: number;
  userAgent: number;
  ip: number;
  targetId: number;
  tipo: number;
  textoMetadata: number;
  metadataTotal: number;
};

/** Registro normal (acciones de administradores autenticados). */
const TOPES_NORMALES: Topes = {
  description: 1000,
  userAgent: 512,
  ip: 64,
  targetId: 200,
  tipo: 100,
  textoMetadata: 2000,
  metadataTotal: 16 * 1024,
};

/** Registro de ruido no autenticado: más estricto. */
const TOPES_DE_RUIDO: Topes = {
  description: 300,
  userAgent: 300,
  ip: 64,
  targetId: 200,
  tipo: 100,
  textoMetadata: 300,
  metadataTotal: 2048,
};

/**
 * Grupos de presupuesto para el registro agrupado. Cada grupo tiene su propio
 * cupo por ventana, para que inundar uno (por ejemplo, peticiones con un
 * origen falso) no deje sin registro a otro (intentos sobre una cuenta real).
 */
export type GrupoDeRuido = "anonimo" | "cuenta";

const CUPO_POR_VENTANA: Record<GrupoDeRuido, number> = {
  anonimo: 100,
  cuenta: 300,
};

const VENTANA_POR_DEFECTO_MS = 10 * 60 * 1000;
const MAX_CLAVES = 10_000;

type EstadoClave = {
  inicio: number;
  suprimidos: number;
  ventanaMs: number;
  grupo: GrupoDeRuido;
};
type EstadoGrupo = { inicio: number; escritas: number; suprimidas: number };

function recortar(valor: string, max: number) {
  return valor.length > max ? `${valor.slice(0, max)}…` : valor;
}

@Injectable()
export class AdminAuditService {
  private readonly logger = new Logger(AdminAuditService.name);
  private readonly claves = new Map<string, EstadoClave>();
  private readonly grupos = new Map<GrupoDeRuido, EstadoGrupo>();

  constructor(
    @InjectRepository(AdminActionLog)
    private readonly auditRepo: Repository<AdminActionLog>,
  ) {}

  async log(
    input: AuditLogInput,
    repository: Repository<AdminActionLog> = this.auditRepo,
  ) {
    return this.guardar(input, TOPES_NORMALES, repository);
  }

  /**
   * Registro agrupado para eventos que cualquiera puede provocar sin cuenta
   * (orígenes rechazados, bloqueos por exceso de intentos, usuarios que no
   * existen). Escribe la primera fila de cada `clave` por ventana y solo
   * cuenta las demás; la siguiente fila de esa clave lleva cuántas se
   * omitieron. Además cada grupo tiene un cupo de filas por ventana: pasado
   * el cupo no se escribe nada y, al abrirse la ventana siguiente, queda una
   * sola fila AUDIT_NOISE_SUPPRESSED con el total omitido.
   */
  async logThrottled(
    clave: string,
    input: AuditLogInput,
    opciones: { ventanaMs?: number; grupo?: GrupoDeRuido } = {},
  ) {
    const ventanaMs = opciones.ventanaMs ?? VENTANA_POR_DEFECTO_MS;
    const grupo = opciones.grupo ?? "anonimo";
    const ahora = Date.now();

    const estado = this.claves.get(clave);
    if (estado && ahora - estado.inicio < estado.ventanaMs) {
      estado.suprimidos += 1;
      return null;
    }
    // Se lee la clave antes de podar para no perder la cuenta de omitidas
    // de su ventana anterior.
    this.claves.delete(clave);
    this.podar(ahora);

    const presupuesto = await this.presupuestoDelGrupo(grupo, ahora);
    const omitidasAntes = estado?.suprimidos ?? 0;
    // Volver a insertar deja la clave al final del Map, que así queda
    // ordenado por antigüedad (lo aprovecha podar()).
    this.claves.set(clave, { inicio: ahora, suprimidos: 0, ventanaMs, grupo });

    if (presupuesto.escritas >= CUPO_POR_VENTANA[grupo]) {
      presupuesto.suprimidas += 1 + omitidasAntes;
      return null;
    }
    presupuesto.escritas += 1;

    const metadata =
      omitidasAntes > 0
        ? {
            ...(input.metadata ?? {}),
            suppressedInPreviousWindow: omitidasAntes,
          }
        : input.metadata;
    return this.guardar({ ...input, metadata }, TOPES_DE_RUIDO, this.auditRepo);
  }

  private async presupuestoDelGrupo(grupo: GrupoDeRuido, ahora: number) {
    let estado = this.grupos.get(grupo);
    if (!estado || ahora - estado.inicio >= VENTANA_POR_DEFECTO_MS) {
      const omitidas = estado?.suprimidas ?? 0;
      estado = { inicio: ahora, escritas: 0, suprimidas: 0 };
      this.grupos.set(grupo, estado);
      if (omitidas > 0) {
        estado.escritas += 1;
        await this.guardar(
          {
            actionType: "AUDIT_NOISE_SUPPRESSED",
            targetType: "ADMIN_AUDIT",
            description: `Se omitieron ${omitidas} registros repetidos (${grupo}) en la ventana anterior`,
            metadata: { grupo, omitidas },
          },
          TOPES_DE_RUIDO,
          this.auditRepo,
        );
      }
    }
    return estado;
  }

  /**
   * Suelta las claves vencidas. Lo que una clave dejó de escribir no se
   * pierde: pasa al total de su grupo, que se registra como
   * AUDIT_NOISE_SUPPRESSED al abrirse la ventana siguiente.
   */
  private podar(ahora: number) {
    const soltar = (clave: string, estado: EstadoClave) => {
      this.claves.delete(clave);
      if (estado.suprimidos > 0) {
        const grupo = this.grupos.get(estado.grupo);
        if (grupo) grupo.suprimidas += estado.suprimidos;
      }
    };

    if (this.claves.size < MAX_CLAVES) {
      for (const [clave, estado] of this.claves) {
        // Map conserva el orden de inserción: basta revisar las primeras.
        if (ahora - estado.inicio < estado.ventanaMs) break;
        soltar(clave, estado);
      }
      return;
    }
    for (const [clave, estado] of this.claves) {
      if (ahora - estado.inicio >= estado.ventanaMs) soltar(clave, estado);
    }
    // Aún lleno (muchas claves vivas): se sueltan las más antiguas.
    while (this.claves.size >= MAX_CLAVES) {
      const primera = this.claves.entries().next();
      if (primera.done) break;
      soltar(primera.value[0], primera.value[1]);
    }
  }

  private limitarMetadata(
    metadata: Record<string, unknown> | null | undefined,
    topes: Topes,
  ): Record<string, unknown> | null {
    if (!metadata) return null;
    const limpio: Record<string, unknown> = {};
    for (const [clave, valor] of Object.entries(metadata)) {
      if (typeof valor === "string") {
        limpio[clave] = recortar(valor, topes.textoMetadata);
      } else if (Array.isArray(valor)) {
        limpio[clave] = (valor as unknown[])
          .slice(0, 100)
          .map((v): unknown =>
            typeof v === "string" ? recortar(v, topes.textoMetadata) : v,
          );
      } else {
        limpio[clave] = valor;
      }
    }
    let json: string;
    try {
      json = JSON.stringify(limpio);
    } catch {
      return { truncated: true };
    }
    if (json.length > topes.metadataTotal) {
      return {
        truncated: true,
        preview: json.slice(0, Math.min(1000, topes.metadataTotal / 2)),
      };
    }
    return limpio;
  }

  private async guardar(
    input: AuditLogInput,
    topes: Topes,
    repository: Repository<AdminActionLog>,
  ) {
    try {
      const entry = repository.create({
        actorAdminAccountId: input.actorAdminAccountId ?? null,
        actorDeviceId: input.actorDeviceId ?? null,
        actionType: recortar(input.actionType, topes.tipo),
        targetType: recortar(input.targetType, topes.tipo),
        targetId:
          input.targetId === null || input.targetId === undefined
            ? null
            : recortar(String(input.targetId), topes.targetId),
        description: recortar(input.description ?? "", topes.description),
        ip:
          input.ip === null || input.ip === undefined
            ? null
            : recortar(String(input.ip), topes.ip),
        userAgent: recortar(input.userAgent ?? "", topes.userAgent),
        metadata: this.limitarMetadata(input.metadata, topes),
      });

      return await repository.save(entry);
    } catch (error) {
      this.logger.error(
        `Audit log write failed for ${input.actionType}`,
        error instanceof Error ? error.stack : String(error),
      );

      // Dentro de una transacción el fallo SÍ se propaga.
      //
      // Si el registro falla estando en una transacción, Postgres la deja
      // abortada: cualquier orden posterior se rechaza y el COMMIT se
      // convierte en ROLLBACK sin devolver error. Tragarse el fallo hacía que
      // el llamante siguiera como si todo hubiera ido bien — en el arranque
      // del administrador principal llegaba a emitir cookies de sesión válidas
      // para una cuenta que la base de datos nunca guardó.
      //
      // Fuera de transacción se mantiene el comportamiento de siempre: un
      // fallo al registrar no tumba la operación del usuario.
      if (repository !== this.auditRepo) throw error;

      return null;
    }
  }
}
