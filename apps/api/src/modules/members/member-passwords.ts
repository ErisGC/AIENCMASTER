import { ServiceUnavailableException } from "@nestjs/common";
import * as bcrypt from "bcryptjs";

/**
 * bcryptjs es JavaScript puro: cada comparación con costo 12 ocupa el hilo
 * principal casi un segundo (en tajadas de 100 ms). Veinte a la vez dejaban
 * la API entera sin responder. Aquí pasan de a pocas: las demás esperan en
 * fila, y si la fila se llena se responde 503 en vez de congelar todo.
 */
export class Turnos {
  private activos = 0;
  private readonly cola: Array<() => void> = [];

  constructor(
    private readonly max: number,
    private readonly maxCola: number,
  ) {}

  get enUso() {
    return this.activos;
  }

  get esperando() {
    return this.cola.length;
  }

  async ejecutar<T>(fn: () => Promise<T>): Promise<T> {
    if (this.activos < this.max) {
      this.activos++;
    } else {
      if (this.cola.length >= this.maxCola) {
        throw new ServiceUnavailableException(
          "Hay muchas personas entrando a la vez. Intenta de nuevo en un momento.",
        );
      }
      // El turno lo pasa directamente quien termina (ver finally).
      await new Promise<void>((listo) => this.cola.push(listo));
    }
    try {
      return await fn();
    } finally {
      const siguiente = this.cola.shift();
      if (siguiente) siguiente();
      else this.activos--;
    }
  }
}

export const COSTO_BCRYPT = 12;

/** Dos a la vez: el resto de la API sigue respondiendo entre tajada y tajada. */
export const turnosDeClaves = new Turnos(2, 40);

export function cifrarClave(clave: string): Promise<string> {
  return turnosDeClaves.ejecutar(() => bcrypt.hash(clave, COSTO_BCRYPT));
}

export function compararClave(clave: string, hash: string): Promise<boolean> {
  return turnosDeClaves.ejecutar(() => bcrypt.compare(clave, hash));
}
