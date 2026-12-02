import {
  Check,
  Column,
  CreateDateColumn,
  Entity,
  Index,
  JoinColumn,
  ManyToOne,
  PrimaryGeneratedColumn,
  UpdateDateColumn,
} from "typeorm";

import { AdminAccount } from "./admin-account.entity";
import { AdminDeviceScope } from "./enums/admin-device-scope.enum";
import { AdminDeviceStatus } from "./enums/admin-device-status.enum";

@Entity("admin_devices")
@Index("IDX_admin_devices_single_root_device", ["roleScope"], {
  unique: true,
  where: `"roleScope" = 'ROOT_DEVICE'`,
})
@Check(
  "CHK_admin_devices_approved_requires_binding",
  `"status" <> 'APPROVED' OR ("adminAccountId" IS NOT NULL AND "approvedAt" IS NOT NULL)`,
)
@Check(
  "CHK_admin_devices_revoked_requires_timestamp",
  `"status" <> 'REVOKED' OR "revokedAt" IS NOT NULL`,
)
@Check(
  "CHK_admin_devices_root_device_requires_binding",
  `"roleScope" <> 'ROOT_DEVICE' OR ("adminAccountId" IS NOT NULL AND "approvedAt" IS NOT NULL)`,
)
@Check(
  "CHK_admin_devices_root_device_must_be_approved",
  `"roleScope" <> 'ROOT_DEVICE' OR "status" = 'APPROVED'`,
)
export class AdminDevice {
  @PrimaryGeneratedColumn("uuid")
  id!: string;

  @Column({ type: "text", nullable: true })
  adminAccountId!: string | null;

  @ManyToOne(() => AdminAccount, (account) => account.devices, {
    nullable: true,
    onDelete: "SET NULL",
  })
  @JoinColumn({ name: "adminAccountId" })
  adminAccount!: AdminAccount | null;

  @Column({ type: "text", unique: true })
  deviceId!: string;

  @Column({ type: "text", nullable: true })
  trustedTokenHash!: string | null;

  /**
   * SHA-256 de la llave del dispositivo (cookie HttpOnly que sobrevive al
   * cierre de sesión). Un navegador aprobado solo vuelve a entrar con la
   * contraseña si presenta esta llave: el deviceId solo es una etiqueta y
   * cualquier script de la página puede leerlo. Null en dispositivos
   * anteriores a la llave, que la reciben en su siguiente ingreso.
   */
  @Column({ type: "text", nullable: true })
  deviceKeyHash!: string | null;

  @Column({ type: "text" })
  deviceName!: string;

  @Column({ type: "text", default: "" })
  platform!: string;

  @Column({ type: "text", default: "" })
  browser!: string;

  @Column({ type: "text", default: "" })
  userAgent!: string;

  @Column({ type: "text", nullable: true })
  ipLastSeen!: string | null;

  @Column({
    type: "enum",
    enum: AdminDeviceScope,
    default: AdminDeviceScope.APPROVED_DEVICE,
  })
  roleScope!: AdminDeviceScope;

  @Column({
    type: "enum",
    enum: AdminDeviceStatus,
    default: AdminDeviceStatus.PENDING,
  })
  status!: AdminDeviceStatus;

  @Column({ type: "text", nullable: true })
  approvedByDeviceId!: string | null;

  @ManyToOne(() => AdminDevice, {
    nullable: true,
    onDelete: "SET NULL",
  })
  @JoinColumn({ name: "approvedByDeviceId" })
  approvedByDevice!: AdminDevice | null;

  @Column({ type: "timestamptz", nullable: true })
  approvedAt!: Date | null;

  @Column({ type: "timestamptz", nullable: true })
  revokedAt!: Date | null;

  @Column({ type: "timestamptz", nullable: true })
  lastSeenAt!: Date | null;

  /**
   * "APP" para la app del teléfono (la llave que aprueba los ingresos web) y
   * "WEB" para navegadores. Se fija una sola vez, cuando el dispositivo se
   * registra por primera vez (según el origen de esa petición), y nunca sube
   * de WEB a APP en un ingreso posterior: el origen es una cabecera que
   * cualquiera puede enviar, y ser APP es un privilegio.
   */
  @Column({ type: "text", default: "WEB" })
  clientKind!: "WEB" | "APP";

  /** Cómo se aprobó: "APP" (desde la app de la cuenta) o "PANEL". */
  @Column({ type: "text", nullable: true })
  approvedVia!: string | null;

  /**
   * Ventana privada o equipo compartido: cerrar la ventana cuenta como cerrar
   * la sesión (ver windowClosedAt).
   */
  @Column({ type: "boolean", default: false })
  ephemeral!: boolean;

  /** Última vez que el navegador avisó que se cerró la ventana del panel. */
  @Column({ type: "timestamptz", nullable: true })
  windowClosedAt!: Date | null;

  @Column({ type: "timestamptz", nullable: true })
  signedOutAt!: Date | null;

  /** Pausada desde la app: no puede usarse hasta que se reactive. */
  @Column({ type: "timestamptz", nullable: true })
  pausedAt!: Date | null;

  /** Nombre que le pone la persona desde la app para reconocerla. */
  @Column({ type: "text", nullable: true })
  customName!: string | null;

  @CreateDateColumn({ type: "timestamptz" })
  createdAt!: Date;

  @UpdateDateColumn({ type: "timestamptz" })
  updatedAt!: Date;
}
