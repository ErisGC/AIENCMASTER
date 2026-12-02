import { HttpException, HttpStatus, Injectable, Logger } from "@nestjs/common";
import type { FastifyReply } from "fastify";

type RateLimitDimension = {
  label: string;
  value: string | null | undefined;
  maxAttempts: number;
};

export type RateLimitPolicy = {
  scope: string;
  windowSeconds: number;
  blockSeconds: number;
  message: string;
  dimensions: RateLimitDimension[];
};

type RateLimitState = {
  attempts: number;
  windowStartedAt: number;
  blockedUntil: number;
  lastSeenAt: number;
};

/**
 * Tope de entradas en memoria. Cada clave nace de una petición que ya pasó
 * por el límite por IP, así que llegar aquí exige miles de IPs; aun así, el
 * mapa no puede crecer sin fin.
 */
const MAX_ENTRADAS = 50_000;

@Injectable()
export class AdminRateLimitService {
  private readonly logger = new Logger(AdminRateLimitService.name);
  private readonly state = new Map<string, RateLimitState>();
  private readonly retentionMs = 24 * 60 * 60 * 1000;
  private lastPruneAt = 0;

  /**
   * Cuenta un intento en cada dimensión y bloquea la que pase su tope.
   * Equivale a assertNotBlocked + registerAttempt.
   */
  consume(policy: RateLimitPolicy, reply?: FastifyReply) {
    this.assertNotBlocked(policy, reply);
    this.registerAttempt(policy, reply);
  }

  /** Rechaza (429) si alguna dimensión de la política está bloqueada. */
  assertNotBlocked(policy: RateLimitPolicy, reply?: FastifyReply) {
    const now = Date.now();
    this.prune(now);

    const dimensions = this.validDimensions(policy);
    if (dimensions.length === 0) {
      this.logger.warn(
        `Rate limit policy ${policy.scope} was evaluated without identifiers.`,
      );
      return;
    }

    let retryAfterSeconds = 0;
    for (const dimension of dimensions) {
      const key = this.buildKey(
        policy.scope,
        dimension.label,
        dimension.value!,
      );
      const current = this.readState(key, now);
      if (current.blockedUntil > now) {
        retryAfterSeconds = Math.max(
          retryAfterSeconds,
          Math.ceil((current.blockedUntil - now) / 1000),
        );
      }
    }

    if (retryAfterSeconds > 0) {
      this.throwRateLimit(policy.message, retryAfterSeconds, reply);
    }
  }

  /**
   * Suma un intento en cada dimensión. Si alguna pasa su tope queda
   * bloqueada y se responde 429.
   */
  registerAttempt(policy: RateLimitPolicy, reply?: FastifyReply) {
    const now = Date.now();
    let retryAfterSeconds = 0;

    for (const dimension of this.validDimensions(policy)) {
      const key = this.buildKey(
        policy.scope,
        dimension.label,
        dimension.value!,
      );
      const current = this.readState(key, now);

      if (now - current.windowStartedAt >= policy.windowSeconds * 1000) {
        current.attempts = 0;
        current.windowStartedAt = now;
      }

      current.attempts += 1;
      current.lastSeenAt = now;

      if (current.attempts > dimension.maxAttempts) {
        current.blockedUntil = now + policy.blockSeconds * 1000;
        retryAfterSeconds = Math.max(
          retryAfterSeconds,
          Math.ceil((current.blockedUntil - now) / 1000),
        );
      }

      this.write(key, current);
    }

    if (retryAfterSeconds > 0) {
      this.throwRateLimit(policy.message, retryAfterSeconds, reply);
    }
  }

  /**
   * Contador que nunca bloquea: suma uno y devuelve cuántos van en la
   * ventana. Sirve para frenar con demoras progresivas o para avisar, sin
   * dejar a nadie afuera por algo que puede provocar un tercero.
   */
  hit(scope: string, key: string, windowSeconds: number) {
    const now = Date.now();
    this.prune(now);
    const fullKey = this.buildKey(scope, "count", key);
    const current = this.readState(fullKey, now);
    if (now - current.windowStartedAt >= windowSeconds * 1000) {
      current.attempts = 0;
      current.windowStartedAt = now;
    }
    current.attempts += 1;
    current.lastSeenAt = now;
    this.write(fullKey, current);
    return current.attempts;
  }

  /** Lee el contador de hit() sin sumar. */
  peek(scope: string, key: string, windowSeconds: number) {
    const now = Date.now();
    const existing = this.state.get(this.buildKey(scope, "count", key));
    if (!existing) return 0;
    if (now - existing.windowStartedAt >= windowSeconds * 1000) return 0;
    return existing.attempts;
  }

  reset(
    scope: string,
    dimensions: Array<Pick<RateLimitDimension, "label" | "value">>,
  ) {
    for (const dimension of dimensions) {
      if (
        typeof dimension.value !== "string" ||
        dimension.value.trim().length === 0
      ) {
        continue;
      }

      this.state.delete(
        this.buildKey(scope, dimension.label, dimension.value.trim()),
      );
    }
  }

  private validDimensions(policy: RateLimitPolicy) {
    return policy.dimensions.filter(
      (dimension) =>
        typeof dimension.value === "string" &&
        dimension.value.trim().length > 0,
    );
  }

  private buildKey(scope: string, label: string, value: string) {
    return `${scope}:${label}:${value.trim().toLowerCase()}`;
  }

  private write(key: string, current: RateLimitState) {
    if (!this.state.has(key) && this.state.size >= MAX_ENTRADAS) {
      this.evict();
    }
    this.state.set(key, current);
  }

  /** Suelta las entradas más antiguas que no estén bloqueadas. */
  private evict() {
    const now = Date.now();
    const objetivo = Math.floor(MAX_ENTRADAS * 0.9);
    for (const [key, current] of this.state) {
      if (this.state.size <= objetivo) return;
      if (current.blockedUntil <= now) this.state.delete(key);
    }
    for (const key of this.state.keys()) {
      if (this.state.size <= objetivo) return;
      this.state.delete(key);
    }
  }

  private readState(key: string, now: number): RateLimitState {
    const existing = this.state.get(key);

    if (!existing) {
      return {
        attempts: 0,
        windowStartedAt: now,
        blockedUntil: 0,
        lastSeenAt: now,
      };
    }

    if (
      existing.blockedUntil <= now &&
      now - existing.windowStartedAt >= this.retentionMs
    ) {
      return {
        attempts: 0,
        windowStartedAt: now,
        blockedUntil: 0,
        lastSeenAt: now,
      };
    }

    return existing;
  }

  private prune(now: number) {
    // Recorrer el mapa entero en cada petición sale caro cuando está lleno;
    // con una pasada cada medio minuto basta (las entradas viven 24 h).
    if (now - this.lastPruneAt < 30_000) return;
    this.lastPruneAt = now;
    for (const [key, current] of this.state.entries()) {
      if (
        current.blockedUntil <= now &&
        now - current.lastSeenAt >= this.retentionMs
      ) {
        this.state.delete(key);
      }
    }
  }

  private throwRateLimit(
    message: string,
    retryAfterSeconds: number,
    reply?: FastifyReply,
  ): never {
    reply?.header("Retry-After", retryAfterSeconds.toString());
    throw new HttpException(message, HttpStatus.TOO_MANY_REQUESTS);
  }
}
