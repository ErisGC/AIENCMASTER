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

  /// Lo que se manda al editar: solo los campos que la persona cambió
  /// respecto de [original]. El servidor deja como está lo que no llega, así
  /// que si otro administrador cambió el lugar mientras aquí se movía la
  /// hora (o el formulario se llenó con datos viejos), su cambio no se pisa.
  ///
  /// Los campos que el servidor valida juntos van juntos: inicio y fin;
  /// alcance e iglesia; y con un cambio de iglesia también el tipo propio y
  /// los encargados, que dependen de ella.
  Map<String, dynamic> cambiosParaGuardar({required bool reconocer}) {
    final o = original!;
    String? limpio(String? s) {
      final t = s?.trim();
      return t == null || t.isEmpty ? null : t;
    }

    final cambiaDonde = scope != o.scope || churchId != o.churchId;
    final cambiaHora =
        !startsAt.isAtSameMomentAs(o.startsAt) ||
        !endsAt.isAtSameMomentAs(o.endsAt);
    final cambiaTipo =
        type != o.type ||
        (type == EventType.OTRO &&
            (customTypeName != o.customTypeName || cambiaDonde));
    final ids = [for (final d in directors) d.id];
    final antes = {for (final d in o.directors) d.id};
    final cambianEncargados =
        cambiaDonde ||
        ids.length != antes.length ||
        !ids.every(antes.contains);
    return {
      if (title != o.title) 'title': title,
      if (description != limpio(o.description)) 'description': description,
      if (location != limpio(o.location)) 'location': location,
      if (cambiaTipo) ...{
        'type': type.name,
        'customTypeName': type == EventType.OTRO ? customTypeName : null,
      },
      if (cambiaDonde) ...{'scope': scope.name, 'churchId': churchId},
      if (cambiaHora) ...{
        'startsAt': startsAt.toUtc().toIso8601String(),
        'endsAt': endsAt.toUtc().toIso8601String(),
      },
      if (cambianEncargados) 'directorIds': ids,
      'acknowledgeConflicts': reconocer,
    };
  }

  /// Envía los cambios del evento existente.
  ///
  /// Va directo al cliente y no por `EventService.update`, que siempre manda
  /// todos los campos (ver [cambiosParaGuardar]).
  Future<ChurchEvent> actualizar({required bool reconocer}) async {
    try {
      final data = await ApiClient.I.patchJson<Map<String, dynamic>>(
        '/admin/events/${original!.id}',
        body: cambiosParaGuardar(reconocer: reconocer),
      );
      return ChurchEvent.fromJson(data['event'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      // Un 409 con la lista de cruces: otro evento ocupó ese horario
      // después de la revisión.
      final raw = e.raw;
      if (e.statusCode == 409 && raw is Map && raw['conflicts'] is List) {
        throw CruceAlGuardar(ConflictsForDate.listFrom(raw['conflicts']));
      }
      rethrow;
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
