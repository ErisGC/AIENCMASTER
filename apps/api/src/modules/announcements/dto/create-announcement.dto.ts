import { IsNotEmpty, IsOptional, IsString, MaxLength } from "class-validator";

export class CreateAnnouncementDto {
  @IsString()
  @IsNotEmpty()
  @MaxLength(200)
  title!: string;

  @IsString()
  @IsNotEmpty()
  @MaxLength(10000)
  description!: string;

  @IsString()
  @IsNotEmpty()
  @MaxLength(120)
  author!: string;

  /**
   * Cargo de quien firma. Opcional en el servidor para no romper las
   * versiones de la app ya instaladas; la web y la app nueva lo piden.
   */
  @IsOptional()
  @IsString()
  @MaxLength(120)
  authorPosition?: string | null;
}
