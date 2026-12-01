import { ContrasenaFuerte } from "./contrasena-fuerte";

export class ResetAdminPasswordDto {
  @ContrasenaFuerte()
  password!: string;
}
