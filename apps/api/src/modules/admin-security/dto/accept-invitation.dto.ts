import { IsNotEmpty, IsString, MaxLength, MinLength } from "class-validator";
import { ContrasenaFuerte } from "./contrasena-fuerte";

export class AcceptInvitationDto {
  @IsString()
  @IsNotEmpty()
  @MinLength(20)
  @MaxLength(200)
  token!: string;

  @ContrasenaFuerte()
  password!: string;
}
