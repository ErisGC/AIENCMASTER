// Cronograma del modo administración: el mes sale al instante de la memoria,
// lo que se programa, cambia o elimina se ve enseguida (tenue mientras el
// servidor confirma) y, si el servidor lo rechaza, vuelve a como estaba.
import 'package:admin_app/core/models/domain.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/features/events/event_edit_screen.dart';
import 'package:admin_app/features/events/evento_borrador.dart';
import 'package:admin_app/features/events/events_screen.dart';
import 'package:admin_app/features/events/preferencias_eventos.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';

final admin = ServidorFalso();

/// Mañana a las 7 de la noche: siempre cae en "Próximos eventos".
DateTime get manana {
  final h = DateTime.now();
  return DateTime(h.year, h.month, h.day + 1, 19);
}

Map<String, dynamic> evento(
  String id,
  String titulo,
  DateTime inicio, {
  String? seriesId,
  String? seriesRule,
  bool editable = true,
}) => {
  'id': id,
  'title': titulo,
  'description': null,
  'type': 'CULTO',
  'scope': 'LOCAL',
  'churchId': 'c1',
  'churchName': 'Betania',
  'startsAt': inicio.toUtc().toIso8601String(),
  'endsAt': inicio.add(const Duration(hours: 2)).toUtc().toIso8601String(),
  'location': null,
  'directors': const [],
  'seriesId': seriesId,
  'seriesRule': seriesRule,
  'seriesLabel': seriesRule == null ? null : 'todos los jueves',
  'createdByDisplayName': 'Cuenta de Prueba',
  'editable': editable,
};

/// Eventos que "tiene" el servidor falso: lo creado se agrega y lo
/// eliminado se quita, para que el refresco que sigue a cada cambio vea lo
/// mismo que vería con el servidor real.
List<Map<String, dynamic>> enServidor = [];

/// Lo que toda prueba del cronograma necesita del servidor.
void programarBase({
  List<Map<String, dynamic>> eventos = const [],
  Duration demoraLista = const Duration(milliseconds: 200),
}) {
  enServidor = [...eventos];
  admin.al('GET', '/admin/events', (_) => enServidor, demora: demoraLista);
  admin.al('GET', '/admin/events/alerts', (_) => {'count': 0, 'items': []});
  admin.al('GET', '/admin/churches', (_) => [
    {'id': 'c1', 'name': 'Betania', 'city': 'Valledupar'},
  ]);
  admin.al('GET', '/admin/events/types', (_) => const []);
  admin.al('POST', '/admin/events/check', (_) => const [], demora: const Duration(milliseconds: 150));
}

/// Como el servidor real: solo los eventos de la ventana pedida (el mes
/// visible ± 7 días), para probar lo que pasa con fechas de otros meses.
void servirPorVentana({Duration demora = const Duration(milliseconds: 200)}) {
  admin.al('GET', '/admin/events', (p) {
    final q = p.queryParameters;
    final desde = DateTime.parse(q['from'] as String);
    final hasta = DateTime.parse(q['to'] as String).add(const Duration(days: 1));
    return [
      for (final e in enServidor)
        if (!DateTime.parse(e['startsAt'] as String).toLocal().isBefore(desde) &&
            DateTime.parse(e['startsAt'] as String).toLocal().isBefore(hasta))
          e,
    ];
  }, demora: demora);
}

/// El 20 del mes siguiente: fuera de la ventana del mes actual.
DateTime get otroMes {
  final h = DateTime.now();
  return DateTime(h.year, h.month + 1, 20, 19);
}

/// Rutas de los DELETE de eventos, en orden.
List<String> borradosDeEventos() =>
    [for (final o in admin.de('DELETE', RegExp(r'/admin/events/.*'))) o.path];

Widget pantalla() => envolver(const Scaffold(body: EventsScreen()));

/// Pantalla de teléfono, alta para que el calendario y la agenda quepan
/// sin desplazar.
void telefono(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 3600);
  t.view.devicePixelRatio = 2.625;
  addTearDown(t.view.reset);
}

/// Abre la pantalla y deja que cargue lo primero.
Future<void> abrir(WidgetTester t) async {
  telefono(t);
  await t.pumpWidget(pantalla());
  await avanzar(t, const Duration(milliseconds: 600));
}

/// Abre el formulario de un evento nuevo y escribe el nombre.
Future<void> nuevoEvento(WidgetTester t, String titulo) async {
  await t.tap(find.text('Nuevo evento'));
  await avanzar(t, const Duration(milliseconds: 500));
  expect(find.byType(EventEditScreen), findsOneWidget);
  await t.enterText(find.widgetWithText(TextField, 'Nombre del evento'), titulo);
  await t.pump();
}

Future<void> tocarVisible(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await t.pump();
}

/// La marca (tenue o plegada) de la tarjeta de un evento.
MarcaPendiente marcaDe(WidgetTester t, String id) => t.widget<MarcaPendiente>(
  find.descendant(
    of: find.byKey(ValueKey('evento-$id')),
    matching: find.byType(MarcaPendiente),
  ),
);

Map<String, dynamic> cuerpo(RequestOptions o) => Map<String, dynamic>.from(o.data as Map);

Map<String, dynamic> respuestaCreado(RequestOptions p, String id) {
  final b = cuerpo(p);
  final creado = {
    ...evento(id, b['title'] as String, DateTime.parse(b['startsAt'] as String).toLocal()),
    'endsAt': b['endsAt'],
  };
  enServidor = [...enServidor, creado];
  return {
    'events': [creado],
    'seriesId': null,
  };
}

/// Una prueba con la memoria del teléfono vacía. Se vacía dentro del reloj
/// falso de la propia prueba: lo que la memoria deja pendiente queda atado a
/// ese reloj, y si viniera de otro (el de la prueba anterior o el real) las
/// lecturas se quedarían esperando para siempre.
void prueba(String descripcion, WidgetTesterCallback cuerpo) {
  testWidgets(descripcion, (t) async {
    await CacheLocal.admin.vaciar();
    await cuerpo(t);
  });
}

void main() {
  // La sesión se abre una sola vez, fuera de las pruebas con reloj falso: si
  // se abriera dentro de una, lo que deja pendiente quedaría atado a su reloj
  // y la prueba siguiente se quedaría esperándolo.
  setUpAll(() async {
    await prepararApp(admin: admin);
    await entrarComoAdmin();
  });
  setUp(() async {
    admin.limpiar();
    Sincronia.I.reiniciar();
    MemoriaEventos.limpiar();
    PreferenciasEventos.I = PreferenciasEventos();
  });

  prueba('la segunda vez el mes sale de la memoria y la esquina gira mientras llega lo nuevo', (t) async {
    programarBase(
      eventos: [evento('e1', 'Culto de oración', manana)],
      demoraLista: const Duration(seconds: 1),
    );
    telefono(t);
    await t.pumpWidget(pantalla());
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.byType(Esqueleto), findsOneWidget, reason: 'la primera vez, la silueta');
    expect(find.text('Culto de oración'), findsNothing);
    expect(
      find.descendant(of: find.byType(EventsScreen), matching: find.byType(CircularProgressIndicator)),
      findsNothing,
      reason: 'sin rueda en el centro',
    );
    await avanzar(t, const Duration(milliseconds: 800));
    expect(find.text('Culto de oración'), findsOneWidget);
    expect(find.byType(Esqueleto), findsNothing);
    await dejarTerminar(t);

    // Se cierra y se vuelve a abrir: ya no espera al servidor.
    await t.pumpWidget(const SizedBox());
    admin.al('GET', '/admin/events', (_) => [
      evento('e1', 'Culto de oración', manana),
      evento('e2', 'Vigilia', manana.add(const Duration(hours: 3))),
    ], demora: const Duration(seconds: 2));
    await t.pumpWidget(pantalla());
    await t.pump();
    await t.pump();
    expect(find.text('Culto de oración'), findsOneWidget, reason: 'lo guardado se ve al instante');
    expect(find.byType(Esqueleto), findsNothing);
    expect(indicadorGirando(), isTrue, reason: 'la esquina avisa que se está actualizando');
    await avanzar(t, const Duration(milliseconds: 2100));
    expect(find.text('Vigilia'), findsOneWidget);
    await dejarTerminar(t);
    expect(Sincronia.I.fase, FaseSincronia.quieta);
  });

  prueba('un evento nuevo aparece enseguida como pendiente y se confirma', (t) async {
    programarBase();
    admin.al(
      'POST',
      '/admin/events',
      (p) => respuestaCreado(p, 'n1'),
      demora: const Duration(seconds: 2),
    );
    await abrir(t);
    await nuevoEvento(t, 'Vigilia de oración');
    // La revisión de cruces corre sola un momento después de abrir.
    await avanzar(t, const Duration(milliseconds: 900));
    expect(find.text('No se cruza con otros eventos.'), findsOneWidget);

    await tocarVisible(t, find.text('Programar'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.byType(EventEditScreen), findsNothing, reason: 'se cierra sin esperar al servidor');
    expect(find.text('Vigilia de oración'), findsOneWidget);
    expect(find.text('Guardando…'), findsOneWidget);
    expect(indicadorGirando(), isTrue);
    final enviado = admin.de('POST', '/admin/events');
    expect(enviado, hasLength(1));
    expect(cuerpo(enviado.single)['acknowledgeConflicts'], isFalse);
    expect(admin.de('POST', '/admin/events/check'), hasLength(1), reason: 'la revisión automática bastó');

    await avanzar(t, const Duration(seconds: 2));
    expect(find.text('Guardando…'), findsNothing);
    expect(find.text('Vigilia de oración'), findsOneWidget);
    expect(marcaDe(t, 'n1').pendiente, isFalse);
    await dejarTerminar(t);
  });

  prueba('si el servidor rechaza el evento nuevo, desaparece y "Revisar" devuelve lo escrito', (t) async {
    programarBase();
    admin.falla('POST', '/admin/events', status: 400, demora: const Duration(seconds: 1));
    await abrir(t);
    await nuevoEvento(t, 'Ensayo del coro');
    await t.enterText(find.widgetWithText(TextField, 'Lugar (opcional)'), 'Salón de jóvenes');
    await avanzar(t, const Duration(milliseconds: 900));
    final listasAntes = admin.de('GET', '/admin/events').length;

    await tocarVisible(t, find.text('Programar'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Ensayo del coro'), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 800));
    expect(find.text('Ensayo del coro'), findsNothing, reason: 'se quita lo provisional');
    expect(find.text('No se pudo programar "Ensayo del coro". Datos inválidos.'), findsOneWidget);
    expect(Sincronia.I.fase, FaseSincronia.fallo);
    await avanzar(t, const Duration(milliseconds: 400));
    expect(
      admin.de('GET', '/admin/events').length,
      greaterThan(listasAntes),
      reason: 'tras un fallo al crear se mira la lista por si sí quedó',
    );

    await t.tap(find.text('Revisar'));
    await avanzar(t, const Duration(milliseconds: 500));
    expect(find.byType(EventEditScreen), findsOneWidget);
    expect(find.text('Ensayo del coro'), findsOneWidget, reason: 'vuelve el nombre escrito');
    expect(find.text('Salón de jóvenes'), findsOneWidget, reason: 'y el lugar');
    await dejarTerminar(t);
  });

  prueba('un cruce que aparece al guardar reabre el formulario con los cruces y deja guardar igual', (t) async {
    programarBase();
    admin.al(
      'POST',
      '/admin/events',
      (p) => respuestaCreado(p, 'n2'),
      demora: const Duration(milliseconds: 500),
    );
    admin.al(
      'POST',
      '/admin/events',
      (p) {
        final b = cuerpo(p);
        return {
          'statusCode': 409,
          'message': 'El evento se cruza con otros ya programados.',
          'conflicts': [
            {
              'startsAt': b['startsAt'],
              'endsAt': b['endsAt'],
              'conflicts': [
                {
                  'eventId': 'x9',
                  'title': 'Asamblea general',
                  'scope': 'GLOBAL',
                  'churchName': null,
                  'startsAt': b['startsAt'],
                  'endsAt': b['endsAt'],
                  'kind': 'SE_CRUZA',
                },
              ],
            },
          ],
        };
      },
      status: 409,
      veces: 1,
      demora: const Duration(seconds: 1),
    );
    await abrir(t);
    await nuevoEvento(t, 'Culto de damas');
    await avanzar(t, const Duration(milliseconds: 900));
    await tocarVisible(t, find.text('Programar'));
    await avanzar(t, const Duration(milliseconds: 1500));
    expect(find.text('Culto de damas'), findsNothing);
    expect(find.text('No se pudo programar "Culto de damas". Se cruza con otros eventos.'), findsOneWidget);

    await t.tap(find.text('Revisar'));
    await avanzar(t, const Duration(milliseconds: 600));
    expect(find.byType(EventEditScreen), findsOneWidget);
    expect(find.text('Se cruza con otros eventos'), findsOneWidget, reason: 'el diálogo de cruces sale al abrir');
    expect(find.textContaining('Asamblea general'), findsOneWidget);

    await t.tap(find.text('Guardar de todos modos'));
    await avanzar(t, const Duration(milliseconds: 500));
    expect(find.byType(EventEditScreen), findsNothing);
    expect(find.text('Culto de damas'), findsOneWidget);
    final envios = admin.de('POST', '/admin/events');
    expect(envios, hasLength(2));
    expect(cuerpo(envios.last)['acknowledgeConflicts'], isTrue);
    await avanzar(t, const Duration(milliseconds: 600));
    expect(find.text('Guardando…'), findsNothing);
    await dejarTerminar(t);
  });

  prueba('con cruces conocidos, Guardar pregunta antes de cerrar y guarda reconociéndolos', (t) async {
    programarBase();
    admin.al('POST', '/admin/events/check', (p) {
      final b = cuerpo(p);
      return [
        {
          'startsAt': b['startsAt'],
          'endsAt': b['endsAt'],
          'conflicts': [
            {
              'eventId': 'x1',
              'title': 'Culto unido',
              'scope': 'GLOBAL',
              'churchName': null,
              'startsAt': b['startsAt'],
              'endsAt': b['endsAt'],
              'kind': 'SE_CRUZA',
            },
          ],
        },
      ];
    });
    admin.al('POST', '/admin/events', (p) => respuestaCreado(p, 'n3'), demora: const Duration(seconds: 1));
    await abrir(t);
    await nuevoEvento(t, 'Reunión de líderes');
    await avanzar(t, const Duration(milliseconds: 900));
    expect(find.text('Se cruza con otro evento.'), findsOneWidget);

    await tocarVisible(t, find.text('Programar'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('Se cruza con otros eventos'), findsOneWidget, reason: 'el diálogo sale sin otra espera');
    expect(admin.de('POST', '/admin/events/check'), hasLength(1));
    await t.tap(find.text('Cambiar fecha'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.byType(EventEditScreen), findsOneWidget, reason: 'cambiar fecha deja el formulario abierto');
    expect(admin.de('POST', '/admin/events'), isEmpty);

    await tocarVisible(t, find.text('Programar'));
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Guardar de todos modos'));
    await avanzar(t, const Duration(milliseconds: 500));
    expect(find.byType(EventEditScreen), findsNothing);
    expect(find.text('Reunión de líderes'), findsOneWidget);
    expect(cuerpo(admin.de('POST', '/admin/events').single)['acknowledgeConflicts'], isTrue);
    await avanzar(t, const Duration(seconds: 1));
    await dejarTerminar(t);
  });

  prueba('si la revisión no ha llegado, Guardar la espera con el botón ocupado y luego cierra', (t) async {
    programarBase();
    admin.al('POST', '/admin/events/check', (_) => const [], demora: const Duration(seconds: 1));
    admin.al('POST', '/admin/events', (p) => respuestaCreado(p, 'n4'), demora: const Duration(milliseconds: 500));
    await abrir(t);
    await nuevoEvento(t, 'Estudio bíblico');
    // Se toca Guardar antes de que la revisión automática empiece.
    await tocarVisible(t, find.text('Programar'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.byType(EventEditScreen), findsOneWidget, reason: 'los cruces se esperan');
    expect(find.text('Revisando cruces…'), findsOneWidget);
    expect(indicadorGirando(), isTrue);
    expect(admin.de('POST', '/admin/events'), isEmpty);

    await avanzar(t, const Duration(milliseconds: 1200));
    expect(find.byType(EventEditScreen), findsNothing);
    expect(find.text('Estudio bíblico'), findsOneWidget);
    expect(admin.de('POST', '/admin/events/check'), hasLength(1), reason: 'una sola revisión');
    await avanzar(t, const Duration(milliseconds: 600));
    await dejarTerminar(t);
  });

  prueba('editar se ve al instante; si el servidor no acepta, vuelve exactamente a como estaba', (t) async {
    programarBase(eventos: [
      evento('e1', 'Culto de oración', manana),
      evento('e2', 'Reunión de líderes', manana.add(const Duration(days: 1))),
    ]);
    admin.al(
      'PATCH',
      '/admin/events/e1',
      (_) {
        final nuevo = evento('e1', 'Culto de alabanza', manana);
        enServidor = [for (final e in enServidor) e['id'] == 'e1' ? nuevo : e];
        return {'event': nuevo};
      },
      demora: const Duration(seconds: 2),
    );
    await abrir(t);
    await t.tap(find.text('Editar').first);
    await avanzar(t, const Duration(milliseconds: 500));
    await t.enterText(find.widgetWithText(TextField, 'Nombre del evento'), 'Culto de alabanza');
    await tocarVisible(t, find.text('Guardar cambios'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.byType(EventEditScreen), findsNothing);
    expect(admin.de('POST', '/admin/events/check'), isEmpty, reason: 'sin cambio de fecha no hay cruces que revisar');
    expect(find.text('Culto de alabanza'), findsOneWidget);
    expect(find.text('Culto de oración'), findsNothing);
    expect(marcaDe(t, 'e1').pendiente, isTrue);
    await avanzar(t, const Duration(seconds: 2));
    expect(marcaDe(t, 'e1').pendiente, isFalse);
    expect(find.text('Culto de alabanza'), findsOneWidget);
    await dejarTerminar(t);

    // Ahora el servidor dice que no.
    admin.falla('PATCH', '/admin/events/e1', status: 403, demora: const Duration(seconds: 1));
    await t.tap(find.text('Ver próximos'));
    await t.pump();
    await t.tap(find.text('Editar').first);
    await avanzar(t, const Duration(milliseconds: 500));
    await t.enterText(find.widgetWithText(TextField, 'Nombre del evento'), 'Otro nombre');
    await tocarVisible(t, find.text('Guardar cambios'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Otro nombre'), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 800));
    expect(find.text('Otro nombre'), findsNothing);
    expect(find.text('Culto de alabanza'), findsOneWidget, reason: 'vuelve lo de antes');
    expect(
      find.text('No se pudieron guardar los cambios de "Otro nombre". No tienes permisos para esta acción.'),
      findsOneWidget,
    );
    await dejarTerminar(t);
  });

  prueba('eliminar pliega la tarjeta al instante y, si falla, vuelve a su lugar', (t) async {
    programarBase(eventos: [
      evento('e1', 'Culto de oración', manana),
      evento('e2', 'Reunión de líderes', manana.add(const Duration(hours: 3))),
    ]);
    admin.al('DELETE', '/admin/events/e1', (_) {
      enServidor = [for (final e in enServidor) if (e['id'] != 'e1') e];
      return {'count': 1};
    }, demora: const Duration(seconds: 2));
    // El primer intento falla; el segundo pasa.
    admin.falla('DELETE', '/admin/events/e1', status: 500, demora: const Duration(seconds: 1), veces: 1);
    await abrir(t);

    Future<void> eliminarPrimero() async {
      await t.tap(find.text('Eliminar').first);
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Eliminar')));
      await t.pump();
    }

    await eliminarPrimero();
    expect(marcaDe(t, 'e1').borrando, isTrue);
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('Culto de oración'), findsNothing);
    expect(find.text('Reunión de líderes'), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 900));
    expect(find.text('Culto de oración'), findsOneWidget, reason: 'el fallo la devuelve');
    expect(marcaDe(t, 'e1').borrando, isFalse);
    // En el mismo orden de antes.
    expect(
      t.getTopLeft(find.text('Culto de oración')).dy,
      lessThan(t.getTopLeft(find.text('Reunión de líderes')).dy),
    );
    expect(find.textContaining('No se pudo eliminar "Culto de oración".'), findsOneWidget);
    await dejarTerminar(t);

    await eliminarPrimero();
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('Culto de oración'), findsNothing);
    await avanzar(t, const Duration(seconds: 2));
    expect(find.text('Culto de oración'), findsNothing);
    expect(find.byKey(const ValueKey('evento-e1')), findsNothing, reason: 'confirmado, sale de la lista');
    await dejarTerminar(t);
    expect(admin.de('DELETE', '/admin/events/e1'), hasLength(2));
  });

  prueba('eliminar toda la serie pliega todas sus fechas y las devuelve si falla', (t) async {
    programarBase(eventos: [
      evento('s1', 'Ensayo', manana, seriesId: 'S', seriesRule: 'WEEKLY'),
      evento('s2', 'Ensayo semanal', manana.add(const Duration(days: 2)), seriesId: 'S', seriesRule: 'WEEKLY'),
      evento('e2', 'Reunión de líderes', manana.add(const Duration(hours: 3))),
    ]);
    final rutaSerie = RegExp(r'/admin/events/s1(\?series=true)?');
    admin.falla('DELETE', rutaSerie, status: 500, demora: const Duration(seconds: 1));
    await abrir(t);
    await t.tap(find.text('Eliminar').first);
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('Toda la serie'), findsOneWidget);
    await t.tap(find.text('Toda la serie'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(marcaDe(t, 's1').borrando, isTrue);
    expect(marcaDe(t, 's2').borrando, isTrue);
    expect(find.text('Ensayo semanal'), findsNothing);
    expect(find.text('Reunión de líderes'), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 900));
    expect(find.text('Ensayo'), findsOneWidget);
    expect(find.text('Ensayo semanal'), findsOneWidget);
    expect(find.textContaining('No se pudo eliminar la serie "Ensayo".'), findsOneWidget);
    expect(admin.de('DELETE', rutaSerie).single.uri.toString(), contains('series=true'));
    await dejarTerminar(t);
  });

  prueba('si la fecha tocada ya no existe, la serie se elimina desde otra de sus fechas', (t) async {
    programarBase(eventos: [
      evento('s1', 'Ensayo', manana, seriesId: 'S', seriesRule: 'WEEKLY'),
      evento('s2', 'Ensayo semanal', manana.add(const Duration(days: 2)), seriesId: 'S', seriesRule: 'WEEKLY'),
      evento('s3', 'Ensayo de cierre', manana.add(const Duration(days: 4)), seriesId: 'S', seriesRule: 'WEEKLY'),
      evento('e2', 'Reunión de líderes', manana.add(const Duration(hours: 3))),
    ]);
    await abrir(t);
    // Otro administrador quitó solo s1; lo que se ve es de antes.
    enServidor = [for (final e in enServidor) if (e['id'] != 's1') e];
    admin.falla('DELETE', '/admin/events/s1?series=true', status: 404, mensaje: 'Evento no encontrado');
    admin.al('DELETE', '/admin/events/s2?series=true', (_) {
      enServidor = [for (final e in enServidor) if (e['seriesId'] != 'S') e];
      return {'deleted': true, 'id': 's2', 'seriesId': 'S', 'count': 2};
    }, demora: const Duration(milliseconds: 500));

    await t.tap(find.text('Eliminar').first);
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Toda la serie'));
    await avanzar(t, const Duration(milliseconds: 200));
    expect(marcaDe(t, 's2').borrando, isTrue);
    expect(marcaDe(t, 's3').borrando, isTrue);
    await avanzar(t, const Duration(milliseconds: 600));
    expect(borradosDeEventos(), ['/admin/events/s1?series=true', '/admin/events/s2?series=true']);
    expect(enServidor.where((e) => e['seriesId'] == 'S'), isEmpty, reason: 'la serie sí quedó eliminada');
    expect(find.text('Se eliminaron 2 fechas de "Ensayo".'), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Ensayo semanal'), findsNothing);
    expect(find.text('Ensayo de cierre'), findsNothing);
    expect(find.text('Reunión de líderes'), findsOneWidget);
    await dejarTerminar(t);
  });

  prueba('si ninguna fecha de la serie seguía, lo dice y no esconde las fechas de otros meses', (t) async {
    programarBase(eventos: [
      evento('s1', 'Ensayo', manana, seriesId: 'S', seriesRule: 'WEEKLY'),
      evento('s2', 'Ensayo semanal', manana.add(const Duration(days: 2)), seriesId: 'S', seriesRule: 'WEEKLY'),
      evento('s9', 'Ensayo del otro mes', otroMes, seriesId: 'S', seriesRule: 'WEEKLY'),
    ]);
    servirPorVentana();
    await abrir(t);
    expect(find.text('Ensayo semanal'), findsOneWidget);
    expect(find.text('Ensayo del otro mes'), findsNothing);
    // Otro administrador quitó, una por una, las dos fechas de este mes. Los
    // DELETE no programados responden 404, como el servidor real.
    enServidor = [for (final e in enServidor) if (e['id'] == 's9') e];

    await t.tap(find.text('Eliminar').first);
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Toda la serie'));
    await avanzar(t, const Duration(milliseconds: 600));
    expect(borradosDeEventos(), ['/admin/events/s1?series=true', '/admin/events/s2?series=true']);
    expect(find.text('Esas fechas de "Ensayo" ya se habían eliminado.'), findsOneWidget);
    expect(find.text('Ensayo'), findsNothing);
    expect(find.text('Ensayo semanal'), findsNothing);
    await dejarTerminar(t);

    await t.tap(find.byTooltip('Mes siguiente'));
    await avanzar(t, const Duration(milliseconds: 600));
    expect(
      find.text('Ensayo del otro mes'),
      findsOneWidget,
      reason: 'sigue en el servidor: la serie no se da por eliminada',
    );
    // Y una actualización explícita tampoco la esconde.
    await t.drag(find.byType(ListView).first, const Offset(0, 500));
    await avanzar(t, const Duration(seconds: 1));
    expect(find.text('Ensayo del otro mes'), findsOneWidget);
    await dejarTerminar(t);
  });

  prueba('tras eliminar una serie, lo guardado de otro mes no la muestra ni por un momento', (t) async {
    programarBase(eventos: [
      evento('s1', 'Ensayo', manana, seriesId: 'S', seriesRule: 'WEEKLY'),
      evento('s9', 'Ensayo del otro mes', otroMes, seriesId: 'S', seriesRule: 'WEEKLY'),
      evento('e9', 'Retiro de jóvenes', otroMes.add(const Duration(days: 1))),
    ]);
    servirPorVentana();
    await abrir(t);
    // Se mira el mes siguiente para que quede guardado en el teléfono.
    await t.tap(find.byTooltip('Mes siguiente'));
    await avanzar(t, const Duration(milliseconds: 600));
    expect(find.text('Ensayo del otro mes'), findsOneWidget);
    await t.tap(find.byTooltip('Mes anterior'));
    await avanzar(t, const Duration(milliseconds: 600));

    admin.al('DELETE', '/admin/events/s1?series=true', (_) {
      enServidor = [for (final e in enServidor) if (e['seriesId'] != 'S') e];
      return {'deleted': true, 'id': 's1', 'seriesId': 'S', 'count': 2};
    });
    await t.tap(find.text('Eliminar').first);
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Toda la serie'));
    await avanzar(t, const Duration(milliseconds: 600));
    expect(find.text('Se eliminaron 2 fechas de "Ensayo".'), findsOneWidget);
    await dejarTerminar(t);

    // El mes siguiente tarda en llegar: mientras, sale lo guardado, ya
    // corregido con lo que se sabe.
    servirPorVentana(demora: const Duration(seconds: 2));
    await t.tap(find.byTooltip('Mes siguiente'));
    await t.pump();
    await t.pump();
    expect(find.text('Retiro de jóvenes'), findsOneWidget, reason: 'lo guardado se ve al instante');
    expect(find.text('Ensayo del otro mes'), findsNothing);
    await avanzar(t, const Duration(milliseconds: 2100));
    expect(find.text('Retiro de jóvenes'), findsOneWidget);
    expect(find.text('Ensayo del otro mes'), findsNothing);
    await dejarTerminar(t);
  });

  prueba('una serie nueva se ve con su primera fecha y luego llegan todas', (t) async {
    programarBase();
    admin.al('POST', '/admin/events', (p) {
      final b = cuerpo(p);
      final inicio = DateTime.parse(b['startsAt'] as String).toLocal();
      final creados = [
        for (var i = 0; i < 3; i++)
          evento('r$i', b['title'] as String, inicio.add(Duration(days: 7 * i)), seriesId: 'R', seriesRule: 'WEEKLY'),
      ];
      enServidor = [...enServidor, ...creados];
      return {'events': creados, 'seriesId': 'R'};
    }, demora: const Duration(seconds: 1));
    await abrir(t);
    await nuevoEvento(t, 'Escuela dominical');
    await tocarVisible(t, find.text('No, es una sola vez'));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.tap(find.textContaining('Cada semana').last);
    await avanzar(t, const Duration(milliseconds: 1200));
    await tocarVisible(t, find.text('Programar'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Escuela dominical'), findsOneWidget, reason: 'la primera fecha, provisional');
    expect(find.textContaining('Se repite todos los'), findsOneWidget);
    final regla = cuerpo(admin.de('POST', '/admin/events').single)['repeat'] as Map;
    expect(regla['frequency'], 'WEEKLY');
    await avanzar(t, const Duration(seconds: 1));
    expect(find.text('Se programaron 3 fechas de "Escuela dominical".'), findsOneWidget);
    expect(find.text('Guardando…'), findsNothing);
    await t.tap(find.text('Ver próximos'));
    await t.pump();
    expect(find.text('Escuela dominical'), findsNWidgets(3));
    await dejarTerminar(t);
  });

  prueba('quitar un tipo propio es inmediato y vuelve a su lugar si el servidor no deja', (t) async {
    programarBase();
    admin.al('GET', '/admin/events/types', (_) => [
      {'id': 't1', 'name': 'Campamento', 'churchId': null, 'removable': true},
      {'id': 't2', 'name': 'Vigilia', 'churchId': null, 'removable': true},
    ]);
    admin.falla('DELETE', '/admin/events/types/t1', status: 403, demora: const Duration(seconds: 1));
    await abrir(t);
    await nuevoEvento(t, 'Retiro');
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Culto').first);
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Campamento'), findsOneWidget, reason: 'la hoja abre ya con los tipos');
    await t.tap(find.byTooltip('Quitar "Campamento" de la lista'));
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Quitar'));
    await t.pump();
    expect(find.text('Campamento'), findsNothing, reason: 'se quita sin esperar');
    expect(indicadorGirando(), isTrue);
    await avanzar(t, const Duration(milliseconds: 1100));
    expect(find.text('Campamento'), findsOneWidget, reason: 'el servidor no dejó: vuelve');
    final y1 = t.getTopLeft(find.text('Campamento')).dy;
    expect(y1, lessThan(t.getTopLeft(find.text('Vigilia')).dy), reason: 'en su mismo lugar');
    await dejarTerminar(t);
  });

  prueba('si la primera carga de tipos falla, abrir la hoja vuelve a pedirlos', (t) async {
    programarBase();
    admin.al('GET', '/admin/events/types', (_) => [
      {'id': 't2', 'name': 'Vigilia', 'churchId': null, 'removable': false},
    ]);
    // Programado después, tiene prioridad: solo la primera vez falla.
    admin.falla('GET', '/admin/events/types', status: 500, veces: 1);
    await abrir(t);
    await nuevoEvento(t, 'Retiro');
    await avanzar(t, const Duration(milliseconds: 300));
    final antes = admin.de('GET', '/admin/events/types').length;
    expect(antes, 1);

    await t.tap(find.text('Culto').first);
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Tipo de evento'), findsOneWidget);
    expect(admin.de('GET', '/admin/events/types'), hasLength(antes + 1), reason: 'se vuelve a preguntar');
    expect(find.text('Vigilia'), findsOneWidget, reason: 'y aparecen los tipos propios');

    // Con la respuesta ya en la mano, abrir otra vez no repite el pedido.
    await t.tap(find.text('Vigilia'));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.tap(find.text('Vigilia').first);
    await avanzar(t, const Duration(milliseconds: 400));
    expect(admin.de('GET', '/admin/events/types'), hasLength(antes + 1));
    await dejarTerminar(t);
  });

  prueba('editar lo guardado en el teléfono espera la versión del servidor y manda solo lo que cambió', (t) async {
    Map<String, dynamic> culto(String lugar) => {
      ...evento('e1', 'Culto de oración', manana),
      'location': lugar,
    };
    programarBase(eventos: [culto('Salón principal')]);
    await abrir(t);
    expect(find.text('Lugar: Salón principal'), findsOneWidget);
    await dejarTerminar(t);

    // Con la app cerrada, otro administrador cambió el lugar.
    await t.pumpWidget(const SizedBox());
    enServidor = [culto('Templo nuevo')];
    admin.al('GET', '/admin/events', (_) => enServidor, demora: const Duration(seconds: 2));
    admin.al('PATCH', '/admin/events/e1', (p) {
      final cambios = cuerpo(p);
      final actual = {
        ...enServidor.single,
        for (final k in const ['title', 'location', 'description'])
          if (cambios.containsKey(k)) k: cambios[k],
      };
      enServidor = [actual];
      return {'event': actual};
    }, demora: const Duration(milliseconds: 500));
    final listas = admin.de('GET', '/admin/events').length;
    await t.pumpWidget(pantalla());
    await t.pump();
    await t.pump();
    expect(find.text('Lugar: Salón principal'), findsOneWidget, reason: 'lo guardado se ve al instante');

    await t.tap(find.text('Editar'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.byType(EventEditScreen), findsNothing, reason: 'no abre el formulario con datos viejos');
    expect(find.text('Abriendo…'), findsOneWidget);
    expect(indicadorGirando(), isTrue);
    await avanzar(t, const Duration(milliseconds: 2000));
    expect(find.byType(EventEditScreen), findsOneWidget);
    expect(find.text('Templo nuevo'), findsOneWidget, reason: 'el formulario trae el lugar de ahora');
    expect(
      admin.de('GET', '/admin/events'),
      hasLength(listas + 1),
      reason: 'espera la carga de la pantalla, que ya iba en camino, sin pedir otra',
    );

    await t.enterText(find.widgetWithText(TextField, 'Nombre del evento'), 'Culto de alabanza');
    await tocarVisible(t, find.text('Guardar cambios'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.byType(EventEditScreen), findsNothing);
    final enviado = cuerpo(admin.de('PATCH', '/admin/events/e1').single);
    expect(enviado['title'], 'Culto de alabanza');
    for (final campo in const ['location', 'description', 'startsAt', 'endsAt', 'scope', 'churchId', 'type', 'directorIds']) {
      expect(enviado.containsKey(campo), isFalse, reason: '"$campo" no se tocó y no viaja');
    }
    expect(enviado['acknowledgeConflicts'], isFalse);
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('Culto de alabanza'), findsOneWidget);
    expect(find.text('Lugar: Templo nuevo'), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 2200));
    await dejarTerminar(t);

    // Sin conexión no se edita a partir de lo guardado: lo dice y no abre.
    await t.pumpWidget(const SizedBox());
    admin.sinRed = true;
    await t.pumpWidget(pantalla());
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Culto de alabanza'), findsOneWidget);
    await t.tap(find.text('Editar'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.byType(EventEditScreen), findsNothing);
    expect(
      find.text(
        'No se pudo traer la versión más reciente de "Culto de alabanza". '
        'Revisa la conexión e intenta de nuevo.',
      ),
      findsOneWidget,
    );
    expect(find.text('Editar'), findsOneWidget, reason: 'el botón vuelve a estar disponible');
    await dejarTerminar(t);
  });

  test('al editar solo viaja lo que cambió; lo que el servidor valida junto va junto', () {
    final o = ChurchEvent.fromJson({
      ...evento('e1', 'Culto', manana),
      'location': 'Templo',
      'description': 'Con santa cena',
    });
    EventoBorrador borrador({
      String titulo = 'Culto',
      String? lugar = 'Templo',
      DateTime? fin,
      String? churchId = 'c1',
    }) => EventoBorrador(
      original: o,
      title: titulo,
      description: 'Con santa cena',
      location: lugar,
      type: o.type,
      customTypeName: null,
      scope: o.scope,
      churchId: churchId,
      startsAt: o.startsAt,
      endsAt: fin ?? o.endsAt,
      repeat: null,
      until: null,
      directors: const [],
    );

    expect(borrador().cambiosParaGuardar(reconocer: false), {'acknowledgeConflicts': false});
    expect(borrador(lugar: null).cambiosParaGuardar(reconocer: false), {
      'location': null,
      'acknowledgeConflicts': false,
    });
    final hora = borrador(fin: o.endsAt.add(const Duration(minutes: 30))).cambiosParaGuardar(reconocer: true);
    expect(hora.keys, containsAll(['startsAt', 'endsAt']), reason: 'inicio y fin van juntos');
    expect(hora['acknowledgeConflicts'], isTrue);
    final iglesia = borrador(churchId: 'c2').cambiosParaGuardar(reconocer: false);
    expect(iglesia['scope'], 'LOCAL');
    expect(iglesia['churchId'], 'c2');
    expect(iglesia['directorIds'], isEmpty, reason: 'los encargados dependen de la iglesia');
    expect(iglesia.containsKey('title'), isFalse);
  });

  prueba('los encargados abren con su silueta la primera vez y al instante la segunda', (t) async {
    programarBase();
    admin.al('GET', '/churches/c1', (_) => {
      'directors': [
        {'id': 'd1', 'displayName': 'Ana Pérez', 'role': 'Pastora'},
      ],
    }, demora: const Duration(seconds: 1));
    await abrir(t);
    await nuevoEvento(t, 'Retiro');
    await tocarVisible(t, find.text('Elegir'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.byType(Esqueleto), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 800));
    expect(find.text('Ana Pérez'), findsOneWidget);
    await t.tap(find.text('Ana Pérez'));
    await t.pump();
    await t.tap(find.text('Listo'));
    await avanzar(t, const Duration(milliseconds: 400));
    await tocarVisible(t, find.text('Cambiar'));
    await avanzar(t, const Duration(milliseconds: 100));
    expect(find.byType(Esqueleto), findsNothing);
    expect(find.text('Ana Pérez'), findsWidgets);
    await t.tap(find.text('Listo'));
    await avanzar(t, const Duration(milliseconds: 1200));
    await dejarTerminar(t);
  });

  prueba('la hora habitual y el primer día de la semana salen de Ajustes', (t) async {
    final pref = PreferenciasEventos.I;
    await pref.cargar();
    await pref.setHoraInicio(const TimeOfDay(hour: 18, minute: 30));
    await pref.setDuracion(90);
    programarBase();
    admin.al('POST', '/admin/events', (p) => respuestaCreado(p, 'n5'), demora: const Duration(milliseconds: 300));
    await abrir(t);
    // Domingo primero, por defecto.
    expect(t.getTopLeft(find.text('D')).dx, lessThan(t.getTopLeft(find.text('S')).dx));
    await pref.setSemanaEnLunes(true);
    await t.pump();
    expect(t.getTopLeft(find.text('D')).dx, greaterThan(t.getTopLeft(find.text('S')).dx));

    await nuevoEvento(t, 'Culto de caballeros');
    await avanzar(t, const Duration(milliseconds: 900));
    await tocarVisible(t, find.text('Programar'));
    await avanzar(t, const Duration(milliseconds: 800));
    final b = cuerpo(admin.de('POST', '/admin/events').single);
    final inicio = DateTime.parse(b['startsAt'] as String).toLocal();
    final fin = DateTime.parse(b['endsAt'] as String).toLocal();
    expect((inicio.hour, inicio.minute), (18, 30));
    expect(fin.difference(inicio), const Duration(minutes: 90));
    await dejarTerminar(t);
  });

  prueba('el cronograma y el formulario caben en un teléfono angosto con letra grande', (t) async {
    t.view.physicalSize = const Size(1080, 9000);
    t.view.devicePixelRatio = 3.0;
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    programarBase(eventos: [
      evento('s1', 'Culto de jóvenes con un nombre bastante largo', manana, seriesId: 'S', seriesRule: 'WEEKLY'),
    ]);
    await t.pumpWidget(pantalla());
    await avanzar(t, const Duration(milliseconds: 600));
    expect(t.takeException(), isNull);
    await t.tap(find.text('Nuevo evento'));
    await avanzar(t, const Duration(milliseconds: 500));
    await tocarVisible(t, find.text('No, es una sola vez'));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.tap(find.textContaining('Cada mes').last);
    await avanzar(t, const Duration(milliseconds: 1200));
    expect(t.takeException(), isNull, reason: 'nada se sale de la pantalla');
    await dejarTerminar(t);
  });

  test('las frases de repetición coinciden con las del servidor', () {
    expect(fraseSemanal(DateTime(2026, 12, 3)), 'todos los jueves');
    expect(fraseSemanal(DateTime(2026, 12, 6)), 'todos los domingos');
    expect(fraseMensual(DateTime(2026, 12, 5)), 'el primer sábado de cada mes');
    expect(fraseMensual(DateTime(2026, 12, 31)), 'el último jueves de cada mes');
  });
}
