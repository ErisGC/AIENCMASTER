import '../../core/api/api_client.dart';
import '../../core/models/domain.dart';
import '../../core/services/data_services.dart';
import '../../core/state/locator.dart';

/// Lo que quedó escrito en el formulario de un evento.
///
/// Vive fuera del formulario a propósito: al tocar Guardar el formulario se
/// cierra enseguida y es el cronograma quien muestra el evento como pendiente
/// y habla con el servidor. Si el servidor lo rechaza, este borrador vuelve a
/// abrir el formulario tal como estaba, para no perder nada de lo escrito.
class EventoBorrador {
  EventoBorrador({
    required this.original,
    required this.title,
    required this.description,
    required this.location,
    required this.type,
    required this.customTypeName,
    required this.scope,
    required this.churchId,
    required this.startsAt,
    required this.endsAt,
    required this.repeat,
    required this.until,
    required this.directors,
  });

  /// El evento que se edita, o null si es nuevo.
  final ChurchEvent? original;
  final String title;
  final String? description;
  final String? location;
  final EventType type;
  final String? customTypeName;
  final EventScope scope;
  final String? churchId;
  final DateTime startsAt;
  final DateTime endsAt;

  /// 'WEEKLY' | 'MONTHLY_BY_WEEKDAY' | null (solo al crear).
  final String? repeat;
  final DateTime? until;
  final List<EventDirectorRef> directors;

  bool get esNuevo => original == null;

  Map<String, dynamic>? get repeatRule =>
      esNuevo ? EventService.repeatRule(repeat, until) : null;

  /// ¿Cambia algo de lo que el servidor revisa para los cruces? Al editar, el
  /// servidor solo los busca si cambian la fecha, la hora, el alcance o la
  /// iglesia; si solo cambió el nombre o el lugar, no hace falta revisar.
  bool get cambiaCuando {
    final o = original;
    if (o == null) return true;
    return !startsAt.isAtSameMomentAs(o.startsAt) ||
        !endsAt.isAtSameMomentAs(o.endsAt) ||
        scope != o.scope ||
        churchId != o.churchId;
  }

  /// Cómo se verá mientras el servidor lo confirma. No se puede editar ni
  /// eliminar hasta entonces.
  ChurchEvent provisional({required String id, String? churchName}) {
    final o = original;
    return ChurchEvent(
      id: id,
      title: title,
      description: description,
      type: type,
      customTypeName: type == EventType.OTRO ? customTypeName : null,
      scope: scope,
      churchId: churchId,
      churchName: churchName ?? (churchId == o?.churchId ? o?.churchName : null),
      startsAt: startsAt,
      endsAt: endsAt,
      location: location,
      directors: List.unmodifiable(directors),
      seriesId: o?.seriesId,
      seriesRule: o != null ? o.seriesRule : repeat,
      seriesLabel: switch (o != null ? o.seriesRule : repeat) {
        final String regla => fraseRepeticion(regla, startsAt),
        null => null,
      },
      createdByDisplayName:
          o?.createdByDisplayName ?? (Locator.authState.account?.displayName ?? ''),
      editable: false,
    );
  }

  /// Envía el evento nuevo. Con [reconocer], se guarda aunque se cruce.
  Future<CreatedEvents> crear({required bool reconocer}) async {
    try {
      return await Locator.events.create(
        title: title,
        description: description,
        type: type,
        customTypeName: customTypeName,
        scope: scope,
        churchId: churchId,
        startsAt: startsAt,
        endsAt: endsAt,
        location: location,
        directorIds: [for (final d in directors) d.id],
        repeat: repeatRule,
        acknowledgeConflicts: reconocer,
      );
    } on EventConflictException catch (e) {
      throw CruceAlGuardar(e.conflicts);
    }
  }

  /// Envía los cambios del evento existente.
  Future<ChurchEvent> actualizar({required bool reconocer}) async {
    try {
      return await Locator.events.update(
        original!.id,
        title: title,
        description: description,
        type: type,
        customTypeName: customTypeName,
        scope: scope,
        churchId: churchId,
        startsAt: startsAt,
        endsAt: endsAt,
        location: location,
        directorIds: [for (final d in directors) d.id],
        acknowledgeConflicts: reconocer,
      );
    } on EventConflictException catch (e) {
      throw CruceAlGuardar(e.conflicts);
    }
  }
}

/// El formulario se cerró con esto: el borrador y si la persona ya vio los
/// cruces y decidió guardar de todos modos.
class EventoGuardado {
  const EventoGuardado(this.borrador, {required this.reconocerCruces});

  final EventoBorrador borrador;
  final bool reconocerCruces;
}

/// El servidor encontró un cruce al guardar que no estaba cuando se revisó
/// (otro administrador programó algo en ese rato). Es un [ApiException] para
/// que el aviso de abajo lo explique en palabras llanas.
class CruceAlGuardar extends ApiException {
  CruceAlGuardar(this.cruces) : super(409, 'Se cruza con otros eventos.');

  final List<ConflictsForDate> cruces;
}

const _nombresDia = [
  'lunes',
  'martes',
  'miércoles',
  'jueves',
  'viernes',
  'sábado',
  'domingo',
];

/// "todos los jueves" a partir de una fecha.
String fraseSemanal(DateTime fecha) {
  final nombre = _nombresDia[fecha.weekday - 1];
  return 'todos los ${nombre.endsWith('o') ? '${nombre}s' : nombre}';
}

/// "el primer jueves de cada mes" a partir de una fecha.
String fraseMensual(DateTime fecha) {
  final total = DateTime(fecha.year, fecha.month + 1, 0).day;
  final ordinal = (fecha.day - 1) ~/ 7;
  final ultimo = fecha.day + 7 > total;
  const pos = ['primer', 'segundo', 'tercer', 'cuarto', 'quinto'];
  final p = ultimo ? 'último' : pos[ordinal];
  return 'el $p ${_nombresDia[fecha.weekday - 1]} de cada mes';
}

/// La frase de una regla de repetición, como la escribe el servidor.
String? fraseRepeticion(String regla, DateTime fecha) => switch (regla) {
  'WEEKLY' => fraseSemanal(fecha),
  'MONTHLY_BY_WEEKDAY' => fraseMensual(fecha),
  _ => null,
};

/// Memoria de la sesión para que las hojas del formulario abran al instante.
///
/// Los encargados salen de la página pública de cada iglesia (no pasan por la
/// memoria cifrada del teléfono), así que se recuerdan solo mientras la app
/// esté abierta. Los tipos quitados se recuerdan para que una lista guardada
/// antes de quitarlos no los muestre de nuevo por un instante.
class MemoriaEventos {
  MemoriaEventos._();

  static final Map<String, List<EventDirectorRef>> encargados = {};
  static final Set<String> tiposQuitados = {};

  /// Para pruebas.
  static void limpiar() {
    encargados.clear();
    tiposQuitados.clear();
  }
}
