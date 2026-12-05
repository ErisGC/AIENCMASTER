import { MigrationInterface, QueryRunner } from "typeorm";

/**
 * Iglesias de la región que faltaban en el sistema (5 de diciembre de 2026).
 *
 * Emaús, de Atánquez, sigue con la AIENC y entra activa. Las demás están en
 * pleito y entran inactivas. Los nombres son provisionales mientras llegan
 * los del registro del Ministerio del Interior; se corrigen desde el panel.
 *
 * Solo agrega las que no existan ya con ese nombre, en este orden (Emaús
 * primero, para que sea la que aparece junto a las otras dos en el inicio).
 * `down` no las borra: si hiciera falta, se quitan desde el panel.
 */
const IGLESIAS: ReadonlyArray<
  readonly [nombre: string, ciudad: string, activa: boolean]
> = [
  ["IGLESIA EMAUS DE ATANQUEZ", "Atánquez", true],
  ["IGLESIA GENESIS DE VALLEDUPAR", "Valledupar", false],
  ["IGLESIA BELEN DE VALLEDUPAR", "Valledupar", false],
  ["IGLESIA DE EL COPEY", "El Copey", false],
  ["IGLESIA DE FONSECA", "Fonseca", false],
  ["IGLESIA DE SAN JUAN DEL CESAR", "San Juan del Cesar", false],
  ["IGLESIA DE RIOHACHA", "Riohacha", false],
  ["PRIMERA IGLESIA DE SANTA MARTA", "Santa Marta", false],
  ["SEGUNDA IGLESIA DE SANTA MARTA", "Santa Marta", false],
  ["IGLESIA DE BARRANQUILLA", "Barranquilla", false],
];

export class IglesiasDeLaRegion1794600000000 implements MigrationInterface {
  name = "IglesiasDeLaRegion1794600000000";

  public async up(queryRunner: QueryRunner): Promise<void> {
    for (const [nombre, ciudad, activa] of IGLESIAS) {
      // clock_timestamp() avanza en cada fila, así el orden de creación es
      // el de la lista aunque todo vaya en la misma transacción.
      await queryRunner.query(
        `INSERT INTO "churches" ("name", "city", "isActive", "createdAt", "updatedAt")
         SELECT $1::text, $2::text, $3::boolean, clock_timestamp(), clock_timestamp()
          WHERE NOT EXISTS (
            SELECT 1 FROM "churches" WHERE upper(btrim("name")) = $1::text
          )`,
        [nombre, ciudad, activa],
      );
    }
  }

  public async down(): Promise<void> {
    // Alta de datos: no se deshace sola (podrían tener directivos o anuncios).
  }
}
