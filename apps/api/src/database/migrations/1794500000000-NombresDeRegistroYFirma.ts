import { MigrationInterface, QueryRunner } from "typeorm";

/**
 * Recomendaciones del sitio (3 de diciembre de 2026):
 *
 * - Los nombres de las iglesias y de sus directivos van como en el registro
 *   del Ministerio del Interior: mayúscula sostenida y sin tildes. Las dos
 *   iglesias publicadas toman su nombre exacto de registro; los demás nombres
 *   solo se pasan a mayúscula sin tildes (desde ahora la API los guarda así).
 * - Los anuncios generales firmados por el Secretario General llevan su
 *   nombre completo y su cargo: «Einer Josué Gutierrez Arias, Secretario
 *   General». Solo se tocan los que aún no tienen cargo.
 *
 * Son correcciones de datos: `down` no las deshace.
 */
export class NombresDeRegistroYFirma1794500000000 implements MigrationInterface {
  name = "NombresDeRegistroYFirma1794500000000";

  public async up(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(
      `UPDATE "churches" SET "name" = 'IGLESIA CRISTIANA EL SHADDAI DE VALLEDUPAR'
        WHERE upper(btrim("name")) = 'SHADDAI'`,
    );
    await queryRunner.query(
      `UPDATE "churches" SET "name" = 'IGLESIA CRISTIANA COLUMNA DE VERDAD VALLEDUPAR'
        WHERE upper(btrim("name")) = 'COLUMNA DE VERDAD'`,
    );

    const sinTildes = (columna: string) =>
      `upper(regexp_replace(btrim(translate(${columna}, 'áéíóúüàèìòùÁÉÍÓÚÜÀÈÌÒÙ', 'aeiouuaeiouAEIOUUAEIOU')), '\\s+', ' ', 'g'))`;
    await queryRunner.query(
      `UPDATE "churches" SET "name" = ${sinTildes('"name"')}
        WHERE "name" IS DISTINCT FROM ${sinTildes('"name"')}`,
    );
    await queryRunner.query(
      `UPDATE "church_directors" SET "displayName" = ${sinTildes('"displayName"')}
        WHERE "displayName" IS DISTINCT FROM ${sinTildes('"displayName"')}`,
    );

    await queryRunner.query(
      `UPDATE "announcements"
          SET "author" = 'Einer Josué Gutierrez Arias',
              "authorPosition" = 'Secretario General'
        WHERE lower(btrim("author")) IN ('einer gutiérrez', 'einer gutierrez')
          AND coalesce(btrim("authorPosition"), '') = ''`,
    );
  }

  public async down(): Promise<void> {
    // Corrección de datos: no hay vuelta atrás automática.
  }
}
