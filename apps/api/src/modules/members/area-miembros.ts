import {
  BadRequestException,
  CanActivate,
  ExecutionContext,
  ForbiddenException,
  Injectable,
  SetMetadata,
} from "@nestjs/common";
import { Reflector } from "@nestjs/core";
import { InjectRepository } from "@nestjs/typeorm";
import { Repository } from "typeorm";

import { MemberAreaSettings } from "./members.entities";
import {
  ETAPA_DE,
  type EtapaArea,
  esEtapa,
  type FuncionArea,
  funcionesDeEtapa,
  NOMBRE_ETAPA,
} from "./members.rules";

/** Cuánto se guarda en memoria la etapa vigente antes de volver a leerla. */
const VIGENCIA_CACHE_MS = 15_000;

export interface EstadoArea {
  etapa: EtapaArea;
  nombre: string;
  funciones: ReturnType<typeof funcionesDeEtapa>;
}

/**
 * La etapa vigente del área de miembros. Se lee a menudo (cada petición de
 * las funciones por etapas), así que se guarda unos segundos en memoria; al
 * cambiarla aquí mismo se refresca de una vez.
 */
@Injectable()
export class AreaMiembrosService {
  private cache: { etapa: EtapaArea; hasta: number } | null = null;

  constructor(
    @InjectRepository(MemberAreaSettings)
    private readonly ajustes: Repository<MemberAreaSettings>,
  ) {}

  async etapa(): Promise<EtapaArea> {
    const ahora = Date.now();
    if (this.cache && this.cache.hasta > ahora) return this.cache.etapa;
    const fila = await this.ajustes.findOne({ where: { id: 1 } });
    // Sin fila (base nueva sin migrar) se queda en lo más cerrado.
    const etapa = fila && esEtapa(fila.stage) ? fila.stage : 1;
    this.cache = { etapa, hasta: ahora + VIGENCIA_CACHE_MS };
    return etapa;
  }

  async estado(): Promise<EstadoArea> {
    const etapa = await this.etapa();
    return { etapa, nombre: NOMBRE_ETAPA[etapa], funciones: funcionesDeEtapa(etapa) };
  }

  /** Lo que ve el panel: la etapa, la decisión que la respalda y el catálogo. */
  async paraElPanel() {
    const fila = await this.ajustes.findOne({ where: { id: 1 } });
    const etapa = fila && esEtapa(fila.stage) ? fila.stage : 1;
    return {
      etapa,
      nota: fila?.note ?? "",
      cambiadaEn: fila?.changedAt ?? null,
      funciones: funcionesDeEtapa(etapa),
      etapas: ([1, 2, 3, 4] as EtapaArea[]).map((n) => ({
        etapa: n,
        nombre: NOMBRE_ETAPA[n],
        funciones: (Object.keys(ETAPA_DE) as FuncionArea[]).filter(
          (f) => ETAPA_DE[f] === n,
        ),
      })),
    };
  }

  async cambiar(etapa: number, nota: string, adminAccountId: string) {
    if (!esEtapa(etapa)) throw new BadRequestException("La etapa va de 1 a 4.");
    const texto = nota.trim();
    if (texto.length < 5) {
      throw new BadRequestException(
        "Anota la decisión de la Junta que respalda el cambio (por ejemplo, el acta y la fecha).",
      );
    }
    await this.ajustes.save(
      this.ajustes.create({
        id: 1,
        stage: etapa,
        note: texto.slice(0, 500),
        changedAt: new Date(),
        changedByAdminAccountId: adminAccountId,
      }),
    );
    this.cache = { etapa, hasta: Date.now() + VIGENCIA_CACHE_MS };
    return this.paraElPanel();
  }

  /** Error de una función que la Junta todavía no abrió. */
  static cerrada(funcion: FuncionArea) {
    return new ForbiddenException({
      code: "MEMBER_AREA_STAGE_LOCKED",
      message: "Esta función todavía no está habilitada en el área de miembros.",
      funcion,
      etapa: ETAPA_DE[funcion],
    });
  }

  async exigir(funcion: FuncionArea) {
    if ((await this.etapa()) < ETAPA_DE[funcion]) {
      throw AreaMiembrosService.cerrada(funcion);
    }
  }
}

const FUNCION = "member:areaFuncion";

/**
 * Marca una ruta (o un controlador entero) con la función del área que usa.
 * La guardia responde 403 MEMBER_AREA_STAGE_LOCKED mientras la etapa vigente
 * no la incluya.
 */
export const RequiereFuncion = (funcion: FuncionArea) =>
  SetMetadata(FUNCION, funcion);

@Injectable()
export class EtapaGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly area: AreaMiembrosService,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const funcion = this.reflector.getAllAndOverride<FuncionArea | undefined>(
      FUNCION,
      [context.getHandler(), context.getClass()],
    );
    if (funcion) await this.area.exigir(funcion);
    return true;
  }
}
