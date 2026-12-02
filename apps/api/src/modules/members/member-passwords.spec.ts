import { ServiceUnavailableException } from "@nestjs/common";

import { compararClave, Turnos, turnosDeClaves } from "./member-passwords";

describe("bcrypt en fila", () => {
  it("nunca corren más de dos a la vez y la fila llena responde 503", async () => {
    const t = new Turnos(2, 3);
    let corriendo = 0;
    let maximo = 0;
    const sueltas: Array<() => void> = [];
    const trabajo = () =>
      t.ejecutar(async () => {
        corriendo++;
        maximo = Math.max(maximo, corriendo);
        await new Promise<void>((r) => sueltas.push(r));
        corriendo--;
        return "listo";
      });

    const enCurso = [trabajo(), trabajo(), trabajo(), trabajo(), trabajo()];
    await Promise.resolve();
    expect(t.enUso).toBe(2);
    expect(t.esperando).toBe(3);
    // La sexta ya no cabe: 503 en vez de congelar la API.
    await expect(trabajo()).rejects.toBeInstanceOf(ServiceUnavailableException);

    // Al terminar cada una entra la siguiente de la fila.
    while (sueltas.length || t.enUso) {
      const s = sueltas.shift();
      if (s) s();
      await new Promise((r) => setImmediate(r));
    }
    await expect(Promise.all(enCurso)).resolves.toEqual(Array(5).fill("listo"));
    expect(maximo).toBe(2);
    expect(t.enUso).toBe(0);
    expect(t.esperando).toBe(0);
  });

  it("un error no deja el turno ocupado", async () => {
    const t = new Turnos(1, 1);
    await expect(
      t.ejecutar(() => Promise.reject(new Error("falló"))),
    ).rejects.toThrow("falló");
    await expect(t.ejecutar(() => Promise.resolve(1))).resolves.toBe(1);
    expect(t.enUso).toBe(0);
  });

  it("las comparaciones de los hermanos pasan por la fila", async () => {
    const espia = jest.spyOn(turnosDeClaves, "ejecutar");
    // Hash de costo 4 (la comparación usa el costo que trae el hash).
    const hash = "$2b$04$8Lr1kUKl4CtjNq4qkCq3leJ9Fm5O7sqA1cnmIqb2N4o7KX1oR2T1S";
    await compararClave("x", hash);
    expect(espia).toHaveBeenCalledTimes(1);
    espia.mockRestore();
  });
});
