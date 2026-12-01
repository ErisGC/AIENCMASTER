import { IsNotEmpty, IsString, MaxLength } from "class-validator";
import { ContrasenaFuerte } from "./contrasena-fuerte";

export class BootstrapRootDto {
  @IsString()
  @IsNotEmpty()
  @MaxLength(256)
  secret!: string;

  @IsString()
  @IsNotEmpty()
  @MaxLength(50)
  username!: string;

  @ContrasenaFuerte()
  password!: string;

  @IsString()
  @IsNotEmpty()
  @MaxLength(100)
  displayName!: string;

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
