import { applyDecorators } from "@nestjs/common";
import { IsString, Matches, MaxLength, MinLength } from "class-validator";

/**
 * Regla para las contraseñas NUEVAS (crear cuenta, aceptar invitación,
 * cuenta principal, restablecer): al menos 10 caracteres, con letras y
 * números. El ingreso sigue aceptando las contraseñas de antes (mínimo 8)
 * para no dejar a nadie por fuera.
 */
export const CONTRASENA_MIN = 10;

export function ContrasenaFuerte() {
  return applyDecorators(
    IsString(),
    MinLength(CONTRASENA_MIN, {
      message: `La contraseña debe tener al menos ${CONTRASENA_MIN} caracteres.`,
    }),
    MaxLength(128, {
      message: "La contraseña no puede pasar de 128 caracteres.",
    }),
    Matches(/\p{L}/u, { message: "La contraseña debe tener letras." }),
    Matches(/\d/, { message: "La contraseña debe tener al menos un número." }),
  );
}
