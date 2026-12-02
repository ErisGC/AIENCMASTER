import {
  IsNotEmpty,
  IsOptional,
  IsString,
  MaxLength,
  MinLength,
} from "class-validator";

import { ContrasenaFuerte } from "./contrasena-fuerte";

export class RecoverRootDeviceDto {
  @IsString()
  @IsNotEmpty()
  @MaxLength(256)
  secret!: string;

  @IsString()
  @IsNotEmpty()
  @MaxLength(50)
  username!: string;

  @IsString()
  @MinLength(8)
  @MaxLength(128)
  password!: string;

  /**
   * Contraseña nueva para la cuenta principal. Opcional para no romper la
   * página de recuperación ya publicada, pero recomendada: si alguien más
   * conocía la contraseña, recuperar el acceso sin cambiarla lo deja con la
   * puerta abierta. Aun sin ella, la recuperación cierra la sesión de todos
   * los demás dispositivos de la cuenta.
   */
  @IsOptional()
  @ContrasenaFuerte()
  newPassword?: string;

  @IsString()
  @IsNotEmpty()
  @MaxLength(255)
  deviceId!: string;

  @IsString()
  @IsNotEmpty()
  @MaxLength(100)
  deviceName!: string;

  @IsString()
  @MaxLength(50)
  platform!: string;

  @IsString()
  @MaxLength(100)
  browser!: string;
}
