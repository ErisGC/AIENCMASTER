import { MigrationInterface, QueryRunner } from "typeorm";

/**
 * Índices para el registro de auditoría. El panel pide las últimas 200 filas
 * (con o sin filtro por tipo) y las estadísticas filtran por tipo y fecha; sin
 * índice, cada consulta recorría la tabla entera, que además es la que crece
 * con el tráfico no autenticado.
 */
export class AuditLogIndexes1798000000002 implements MigrationInterface {
  name = "AuditLogIndexes1798000000002";

  public async up(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(
      `CREATE INDEX IF NOT EXISTS "IDX_admin_action_logs_created" ON "admin_action_logs" ("createdAt")`,
    );
    await queryRunner.query(
      `CREATE INDEX IF NOT EXISTS "IDX_admin_action_logs_type_created" ON "admin_action_logs" ("actionType", "createdAt")`,
    );
  }

  public async down(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(
      `DROP INDEX IF EXISTS "IDX_admin_action_logs_type_created"`,
    );
    await queryRunner.query(
      `DROP INDEX IF EXISTS "IDX_admin_action_logs_created"`,
    );
  }
}
