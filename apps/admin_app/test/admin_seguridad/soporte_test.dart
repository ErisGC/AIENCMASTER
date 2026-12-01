// Soporte: la bandeja abre desde la memoria, los mensajes propios salen al
// instante con un reloj que pasa a chulito (sin usar la esquina), el que no
// se envió se reintenta con un toque y bloquear se ve enseguida.
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/features/support/support_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';
import 'datos.dart';

void main() {
  final admin = ServidorFalso();

  setUpAll(() => prepararApp(admin: admin));
  setUp(() {
    admin.limpiar();
    Sincronia.I.reiniciar();
  });

  late List<Map<String, dynamic>> mensajes;
  late String estado;
  late bool leida;

  Map<String, dynamic> conversacion({String id = 'v1', int sinLeer = 0}) => {
        'id': id,
        'subject': '',
        'authorKind': 'ADMIN',
        'authorName': 'Pastor Luis',
        'status': estado,
        'lastMessageAt': hace(10),
        'unread': sinLeer,
        'preview': 'No me carga el informe',
        'previewMine': false,
      };

  String cuerpoDe(RequestOptions p) =>
      (p.data as FormData).fields.firstWhere((f) => f.key == 'body').value;

  void servidor({Duration demoraBandeja = const Duration(milliseconds: 10)}) {
    estado = 'OPEN';
    leida = false;
    mensajes = [
      {
        'id': 'm1',
        'senderKind': 'AUTHOR',
        'body': 'No me carga el informe',
        'attachments': <Object>[],
        'createdAt': hace(10),
      },
    ];
    admin.al('GET', '/admin/support/inbox', (_) => [conversacion(sinLeer: leida ? 0 : 2)],
        demora: demoraBandeja);
    admin.al('GET', '/admin/support/inbox/v1', (_) {
      leida = true;
      return {'conversation': conversacion(), 'messages': mensajes};
    });
    admin.al('POST', '/admin/support/inbox/v1/messages', (p) {
      final m = {
        'id': 'm${mensajes.length + 1}',
        'senderKind': 'ROOT',
        'body': cuerpoDe(p),
        'attachments': <Object>[],
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      };
      mensajes = [...mensajes, m];
      return m;
    }, demora: const Duration(seconds: 2));
  }

  Future<void> abrirConversacion(WidgetTester t) async {
    await t.pumpWidget(envolver(const SupportScreen()));
    await avanzar(t, const Duration(milliseconds: 200));
    await t.tap(find.text('Pastor Luis'));
    await avanzar(t, const Duration(milliseconds: 500));
  }

  Finder puntoSinLeer() =>
      find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Sin leer');

  testWidgets('la bandeja abre desde la memoria la segunda vez', (t) async {
    pantallaAlta(t);
    await entrarNueva();
    servidor(demoraBandeja: const Duration(seconds: 1));
    await t.pumpWidget(envolver(const SupportScreen()));
    await t.pump();
    expect(find.byType(Esqueleto), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 1100));
    expect(find.text('Pastor Luis'), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(envolver(const SupportScreen()));
    await t.pump();
    await t.pump();
    expect(find.text('Pastor Luis'), findsOneWidget);
    expect(indicadorGirando(), isTrue);
    await avanzar(t, const Duration(milliseconds: 1100));
    await cerrar(t);
  });

  testWidgets('la conversación abre desde la memoria la segunda vez', (t) async {
    pantallaAlta(t);
    await entrarNueva();
    servidor();
    await abrirConversacion(t);
    expect(find.text('No me carga el informe'), findsWidgets);
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await avanzar(t, const Duration(milliseconds: 500));
    await dejarTerminar(t);

    admin.al('GET', '/admin/support/inbox/v1', (_) => {'conversation': conversacion(), 'messages': mensajes},
        demora: const Duration(seconds: 2));
    await t.tap(find.text('Pastor Luis'));
    await t.pump();
    await t.pump();
    await avanzar(t, const Duration(milliseconds: 350));
    expect(find.byType(Esqueleto), findsNothing);
    expect(find.text('No me carga el informe'), findsWidgets, reason: 'los mensajes, al instante');
    expect(indicadorGirando(), isTrue, reason: 'la esquina gira mientras llega lo nuevo');
    await avanzar(t, const Duration(seconds: 2));
    await cerrar(t);
  });

  testWidgets('al abrir una conversación su punto de sin leer se apaga enseguida', (t) async {
    pantallaAlta(t);
    await entrarNueva();
    servidor();
    await t.pumpWidget(envolver(const SupportScreen()));
    await avanzar(t, const Duration(milliseconds: 200));
    expect(puntoSinLeer(), findsOneWidget);

    // La bandeja tarda en refrescarse al volver: el punto ya no debe verse.
    admin.al('GET', '/admin/support/inbox', (_) => [conversacion(sinLeer: leida ? 0 : 2)],
        demora: const Duration(seconds: 2));
    await t.tap(find.text('Pastor Luis'));
    await avanzar(t, const Duration(milliseconds: 500));
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await avanzar(t, const Duration(milliseconds: 400));
    expect(puntoSinLeer(), findsNothing);
    await avanzar(t, const Duration(seconds: 2));
    await cerrar(t);
  });

  testWidgets('un mensaje sale al instante con reloj y pasa a chulito sin girar la esquina', (t) async {
    pantallaAlta(t);
    await entrarNueva();
    servidor();
    await abrirConversacion(t);
    expect(find.text('No me carga el informe'), findsWidgets);

    await t.enterText(find.byType(TextField), 'Ya lo reviso');
    await t.tap(find.byTooltip('Enviar'));
    await t.pump();
    expect(find.text('Ya lo reviso'), findsOneWidget, reason: 'la burbuja aparece enseguida');
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty,
        reason: 'el campo queda libre para seguir escribiendo');
    expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 500));
    expect(indicadorGirando(), isFalse, reason: 'los mensajes usan su reloj, no la esquina');

    await avanzar(t, const Duration(seconds: 2));
    expect(find.byIcon(Icons.schedule_rounded), findsNothing);
    expect(find.byIcon(Icons.done_rounded), findsOneWidget);
    expect(find.text('Ya lo reviso'), findsOneWidget, reason: 'sin duplicarse al llegar del servidor');
    expect(admin.de('POST', '/admin/support/inbox/v1/messages'), hasLength(1));
    await cerrar(t);
  });

  testWidgets('el mensaje que no se envió queda marcado y se reintenta con un toque', (t) async {
    pantallaAlta(t);
    await entrarNueva();
    servidor();
    admin.falla('POST', '/admin/support/inbox/v1/messages',
        mensaje: 'El mensaje es muy largo.', veces: 1, demora: const Duration(milliseconds: 300));
    await abrirConversacion(t);

    await t.enterText(find.byType(TextField), 'Gracias por avisar');
    await t.tap(find.byTooltip('Enviar'));
    await avanzar(t, const Duration(milliseconds: 500));
    expect(find.text('No se envió. Toca para reintentar'), findsOneWidget);
    expect(find.text('Gracias por avisar'), findsOneWidget, reason: 'lo escrito no se pierde');
    expect(admin.de('POST', '/admin/support/inbox/v1/messages'), hasLength(1),
        reason: 'un rechazo del servidor no se repite solo');

    await t.tap(find.text('Gracias por avisar'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('El mensaje es muy largo.'), findsOneWidget, reason: 'el motivo');
    await t.tap(find.text('Reintentar'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
    await avanzar(t, const Duration(seconds: 2));
    expect(find.text('No se envió. Toca para reintentar'), findsNothing);
    expect(find.byIcon(Icons.done_rounded), findsOneWidget);
    await cerrar(t);
  });

  testWidgets('bloquear se ve enseguida y, si falla, vuelve con el aviso', (t) async {
    pantallaAlta(t);
    await entrarNueva();
    servidor();
    admin.falla('PATCH', '/admin/support/inbox/v1/status',
        status: 403, mensaje: 'Solo la cuenta principal puede bloquear.', demora: const Duration(seconds: 1));
    await abrirConversacion(t);

    await t.tap(find.byTooltip('Opciones'));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.tap(find.text('Bloquear a esta persona'));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.tap(find.text('Bloquear'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('Esta conversación está bloqueada.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(indicadorGirando(), isTrue);

    await avanzar(t, const Duration(milliseconds: 900));
    expect(find.text('Esta conversación está bloqueada.'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('No se pudo bloquear la conversación. Solo la cuenta principal puede bloquear.'),
        findsOneWidget);
    await cerrar(t);
  });

  testWidgets('una lectura que empezó antes de bloquear no devuelve el compositor', (t) async {
    pantallaAlta(t);
    await entrarNueva();
    servidor();
    admin.al('PATCH', '/admin/support/inbox/v1/status', (p) {
      estado = (p.data as Map)['status'] as String;
      return conversacion();
    }, demora: const Duration(milliseconds: 300));
    await abrirConversacion(t);
    expect(find.byType(TextField), findsOneWidget);

    // El próximo sondeo es lento y trae lo que el servidor leyó antes del
    // bloqueo: la petición pequeña del bloqueo vuelve primero.
    admin.al('GET', '/admin/support/inbox/v1', (_) => {
          'conversation': {...conversacion(), 'status': 'OPEN'},
          'messages': mensajes,
        }, demora: const Duration(seconds: 2), veces: 1);
    final antes = admin.de('GET', '/admin/support/inbox/v1').length;
    for (var i = 0; i < 80 && admin.de('GET', '/admin/support/inbox/v1').length == antes; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(admin.de('GET', '/admin/support/inbox/v1').length, antes + 1, reason: 'el sondeo empezó');

    await t.tap(find.byTooltip('Opciones'));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.tap(find.text('Bloquear a esta persona'));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.tap(find.text('Bloquear'));
    await avanzar(t, const Duration(milliseconds: 500));
    expect(estado, 'BLOCKED', reason: 'el servidor ya confirmó');

    await avanzar(t, const Duration(seconds: 1));
    expect(admin.de('GET', '/admin/support/inbox/v1').length, antes + 1, reason: 'la lectura vieja ya llegó');
    expect(find.text('Esta conversación está bloqueada.'), findsOneWidget,
        reason: 'la lectura vieja no pisa el bloqueo confirmado');
    expect(find.byType(TextField), findsNothing);

    // El sondeo siguiente sí empezó después y manda.
    await avanzar(t, const Duration(seconds: 5));
    expect(admin.de('GET', '/admin/support/inbox/v1').length, greaterThan(antes + 1));
    expect(find.text('Esta conversación está bloqueada.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await cerrar(t);
  });

  testWidgets('desbloquear: la opción existe y se confirma con el servidor', (t) async {
    pantallaAlta(t);
    await entrarNueva();
    servidor();
    estado = 'BLOCKED';
    admin.al('PATCH', '/admin/support/inbox/v1/status', (p) {
      estado = (p.data as Map)['status'] as String;
      return conversacion();
    }, demora: const Duration(seconds: 1));
    await abrirConversacion(t);
    expect(find.text('Esta conversación está bloqueada.'), findsOneWidget);

    await t.tap(find.byTooltip('Opciones'));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.tap(find.text('Desbloquear'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.byType(TextField), findsOneWidget, reason: 'sin esperar al servidor');
    await avanzar(t, const Duration(seconds: 1));
    expect(find.byType(TextField), findsOneWidget);
    expect(estado, 'OPEN');
    await cerrar(t);
  });

  testWidgets('el primer mensaje de un administrador crea la conversación sin hacerlo esperar', (t) async {
    pantallaAlta(t);
    await entrarNueva(role: 'ADMIN', principal: false);
    var propios = <Map<String, dynamic>>[];
    admin.al('GET', '/admin/support/conversations', (_) => <Object>[]);
    admin.al('POST', '/admin/support/conversations', (p) {
      propios = [
        {
          'id': 'n1',
          'senderKind': 'AUTHOR',
          'body': cuerpoDe(p),
          'attachments': <Object>[],
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        },
      ];
      return {
        'id': 'v2',
        'subject': '',
        'authorKind': 'ADMIN',
        'authorName': 'Cuenta de Prueba',
        'status': 'OPEN',
      };
    }, demora: const Duration(seconds: 2));
    admin.al('GET', '/admin/support/conversations/v2', (_) => {
          'conversation': {'id': 'v2', 'authorName': 'Cuenta de Prueba', 'status': 'OPEN'},
          'messages': propios,
        });
    await t.pumpWidget(envolver(const SupportScreen()));
    await avanzar(t, const Duration(milliseconds: 200));
    expect(find.textContaining('Escríbele al administrador principal'), findsOneWidget);

    await t.enterText(find.byType(TextField), 'Falla el mapa de iglesias');
    await t.tap(find.byTooltip('Enviar'));
    await t.pump();
    expect(find.text('Falla el mapa de iglesias'), findsOneWidget);
    expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);

    await avanzar(t, const Duration(milliseconds: 2300));
    expect(find.text('Falla el mapa de iglesias'), findsOneWidget);
    expect(find.byIcon(Icons.done_rounded), findsOneWidget);
    expect(admin.de('POST', '/admin/support/conversations'), hasLength(1));
    expect(admin.de('GET', '/admin/support/conversations/v2'), isNotEmpty);
    await cerrar(t);
  });
}
