// Sesiones y dispositivos y la hoja "¿Eres tú?": lo guardado se ve al
// instante (sin los ingresos por aprobar), cambiar el nombre es inmediato y
// lo que toca la seguridad espera al servidor diciendo qué pasa.
import 'package:admin_app/core/models/domain.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/features/security/approval_sheet.dart';
import 'package:admin_app/features/security/linked_devices_screen.dart';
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

  Map<String, dynamic> dispositivo(
    String id,
    String nombre, {
    bool actual = false,
    String estado = 'OPEN',
  }) => {
    'id': id,
    'name': nombre,
    'deviceName': nombre,
    'customName': null,
    'clientKind': actual ? 'APP' : 'WEB',
    'platform': actual ? 'Android' : 'Windows',
    'browser': actual ? 'AIENC Admin app' : 'Chrome',
    'ip': '10.0.0.1',
    'state': estado,
    'current': actual,
    'principal': actual,
    'ephemeral': false,
    'lastSeenAt': hace(2),
  };

  final pendiente = {
    'id': 'p1',
    'deviceName': 'Firefox en Linux',
    'platform': 'Linux',
    'browser': 'Firefox',
    'ip': '10.0.0.9',
    'requestedAt': hace(1),
    'codeOptions': ['12', '47', '83'],
  };

  late String nombreWeb;
  late String estadoWeb;

  void servidor({Duration demora = const Duration(milliseconds: 10), bool conPendiente = false}) {
    nombreWeb = 'Chrome en Windows';
    estadoWeb = 'OPEN';
    admin.al('GET', '/admin/me/devices', (_) => {
          'devices': [
            dispositivo('d1', 'Este teléfono', actual: true, estado: 'IN_USE'),
            dispositivo('d2', nombreWeb, estado: estadoWeb),
          ],
          'pending': [if (conPendiente) pendiente],
        }, demora: demora);
    admin.al('GET', '/admin/security/access-requests', (_) => <Object>[]);
  }

  Map<String, dynamic> resumen() => {
        'devices': [
          dispositivo('d1', 'Este teléfono', actual: true, estado: 'IN_USE'),
          dispositivo('d2', nombreWeb, estado: estadoWeb),
        ],
        'pending': <Object>[],
      };

  group('Sesiones y dispositivos', () {
    testWidgets('la segunda vez las sesiones salen de la memoria, sin los ingresos por aprobar', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor(demora: const Duration(seconds: 1), conPendiente: true);
      await t.pumpWidget(envolver(const LinkedDevicesScreen()));
      await t.pump();
      expect(find.byType(Esqueleto), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.text('Chrome en Windows'), findsOneWidget);
      expect(find.text('Firefox en Linux'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      servidor(demora: const Duration(seconds: 2), conPendiente: true);
      await t.pumpWidget(envolver(const LinkedDevicesScreen()));
      await t.pump();
      await t.pump();
      expect(find.text('Chrome en Windows'), findsOneWidget, reason: 'desde la memoria');
      expect(find.text('Firefox en Linux'), findsNothing,
          reason: 'los números de un ingreso por aprobar no se guardan en el teléfono');
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 2100));
      expect(find.text('Firefox en Linux'), findsOneWidget);
      await cerrar(t);
    });

    Future<void> abrirMenu(WidgetTester t, String opcion) async {
      await t.tap(find.byTooltip('Opciones'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text(opcion).last);
      await avanzar(t, const Duration(milliseconds: 400));
    }

    testWidgets('cambiar el nombre se ve enseguida y se confirma', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('PATCH', '/admin/me/devices/d2', (p) {
        nombreWeb = (p.data as Map)['name'] as String;
        return resumen();
      }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const LinkedDevicesScreen()));
      await avanzar(t, const Duration(milliseconds: 200));

      await abrirMenu(t, 'Cambiar nombre');
      await t.enterText(find.byType(TextField), 'Computador de la oficina');
      await t.tap(find.text('Guardar'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Computador de la oficina'), findsOneWidget, reason: 'sin esperar al servidor');
      expect(opacidadDe(t, find.text('Computador de la oficina')), lessThan(1));
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Computador de la oficina'), findsOneWidget);
      expect(opacidadDe(t, find.text('Computador de la oficina')), 1);
      await cerrar(t);
    });

    testWidgets('el sondeo cada cinco segundos no deshace un nombre que se está guardando', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('PATCH', '/admin/me/devices/d2', (p) {
        nombreWeb = (p.data as Map)['name'] as String;
        return resumen();
      }, demora: const Duration(seconds: 7));
      await t.pumpWidget(envolver(const LinkedDevicesScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await abrirMenu(t, 'Cambiar nombre');
      await t.enterText(find.byType(TextField), 'Portátil de la secretaria');
      await t.tap(find.text('Guardar'));
      final antes = admin.de('GET', '/admin/me/devices').length;
      await avanzar(t, const Duration(milliseconds: 5600));
      expect(admin.de('GET', '/admin/me/devices').length, greaterThan(antes), reason: 'el sondeo sí corrió');
      expect(find.text('Portátil de la secretaria'), findsOneWidget);
      expect(find.text('Chrome en Windows'), findsNothing);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Portátil de la secretaria'), findsOneWidget);
      await cerrar(t);
    });

    testWidgets('si el nombre no se guarda, vuelve el anterior con el aviso', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.falla('PATCH', '/admin/me/devices/d2', mensaje: 'Ese nombre es muy largo.',
          demora: const Duration(milliseconds: 500));
      await t.pumpWidget(envolver(const LinkedDevicesScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await abrirMenu(t, 'Cambiar nombre');
      await t.enterText(find.byType(TextField), 'Otro nombre');
      await t.tap(find.text('Guardar'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Otro nombre'), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Otro nombre'), findsNothing);
      expect(find.text('Chrome en Windows'), findsOneWidget);
      expect(find.text('No se pudo cambiar el nombre. Ese nombre es muy largo.'), findsOneWidget);
      await cerrar(t);
    });

    testWidgets('dejar el nombre vacío vuelve al nombre propio del equipo', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      String? propio = 'Oficina';
      Map<String, dynamic> todo() => {
            'devices': [
              dispositivo('d1', 'Este teléfono', actual: true, estado: 'IN_USE'),
              {
                ...dispositivo('d2', 'Chrome en Windows'),
                'name': propio ?? 'Chrome en Windows',
                'customName': propio,
              },
            ],
            'pending': <Object>[],
          };
      admin.al('GET', '/admin/me/devices', (_) => todo());
      admin.al('GET', '/admin/security/access-requests', (_) => <Object>[]);
      admin.al('PATCH', '/admin/me/devices/d2', (p) {
        final n = ((p.data as Map)['name'] as String).trim();
        propio = n.isEmpty ? null : n;
        return todo();
      }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const LinkedDevicesScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      expect(find.text('Oficina'), findsOneWidget);

      await abrirMenu(t, 'Cambiar nombre');
      await t.enterText(find.byType(TextField), '');
      await t.tap(find.text('Guardar'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Chrome en Windows'), findsOneWidget, reason: 'el nombre del equipo, sin esperar');
      expect(find.text('Oficina'), findsNothing);
      final pedidos = admin.de('PATCH', '/admin/me/devices/d2');
      expect(pedidos, hasLength(1), reason: 'antes no se mandaba nada');
      expect((pedidos.single.data as Map)['name'], '');

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Chrome en Windows'), findsOneWidget);
      expect(propio, isNull);
      await cerrar(t);
    });

    testWidgets('dejar el nombre vacío sin uno propio no manda nada', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      await t.pumpWidget(envolver(const LinkedDevicesScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await abrirMenu(t, 'Cambiar nombre');
      await t.enterText(find.byType(TextField), '   ');
      await t.tap(find.text('Guardar'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Chrome en Windows'), findsOneWidget);
      expect(admin.de('PATCH', '/admin/me/devices/d2'), isEmpty);
      await cerrar(t);
    });

    testWidgets('el "Reintentar" de cerrar sesión sirve aunque ya se haya salido', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('POST', '/admin/me/devices/d2/sign-out', (_) {
        estadoWeb = 'SIGNED_OUT';
        return resumen();
      }, demora: const Duration(milliseconds: 300));
      admin.falla('POST', '/admin/me/devices/d2/sign-out',
          status: 500, mensaje: 'Error interno', veces: 1, demora: const Duration(seconds: 1));
      await t.pumpWidget(envolverConRaiz(const LinkedDevicesScreen()));
      await abrirPantalla(t);

      await abrirMenu(t, 'Cerrar sesión');
      await t.tap(find.widgetWithText(TextButton, 'Cerrar sesión'));
      await avanzar(t, const Duration(milliseconds: 200));
      expect(find.text('Cerrando sesión…'), findsOneWidget);
      await cerrarPantalla(t);
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.textContaining('No se pudo cerrar la sesión'), findsOneWidget);

      await t.tap(find.text('Reintentar'));
      await avanzar(t, const Duration(milliseconds: 100));
      expect(admin.de('POST', '/admin/me/devices/d2/sign-out'), hasLength(2),
          reason: 'antes la marca de "en curso" quedaba puesta y el botón no hacía nada');
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Sesión cerrada.'), findsOneWidget);
      expect(estadoWeb, 'SIGNED_OUT');
      await cerrar(t);
    });

    testWidgets('el "Reintentar" de rechazar otro acceso sirve aunque ya se haya salido', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('GET', '/admin/security/access-requests', (_) => [
            {
              'id': 'r1',
              'deviceName': 'Edge en Windows',
              'platform': 'Windows',
              'browser': 'Edge',
              'requestedAt': hace(1),
              'adminAccount': {'id': 'otra', 'displayName': 'Pastor Luis', 'username': 'luis'},
            },
          ]);
      admin.al('POST', '/admin/security/access-requests/r1/reject', (_) => {'ok': true},
          demora: const Duration(milliseconds: 300));
      addTearDown(() => admin.demora = const Duration(milliseconds: 10));
      await t.pumpWidget(envolverConRaiz(const LinkedDevicesScreen()));
      await abrirPantalla(t);

      await t.tap(find.text('Rechazar'));
      await avanzar(t, const Duration(milliseconds: 400));
      // La red se cae justo al confirmar: solo así se ofrece reintentar.
      admin
        ..sinRed = true
        ..demora = const Duration(seconds: 1);
      await t.tap(find.text('Rechazar').last);
      await avanzar(t, const Duration(milliseconds: 200));
      expect(find.text('Rechazando…'), findsOneWidget);
      await cerrarPantalla(t);
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.textContaining('No se pudo rechazar el acceso'), findsOneWidget);

      admin
        ..sinRed = false
        ..demora = const Duration(milliseconds: 10);
      await t.tap(find.text('Reintentar'));
      await avanzar(t, const Duration(milliseconds: 100));
      expect(find.text('¿Rechazar este acceso?'), findsNothing, reason: 'ya se había confirmado');
      expect(admin.de('POST', '/admin/security/access-requests/r1/reject'), hasLength(2));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Acceso rechazado.'), findsOneWidget);
      await cerrar(t);
    });

    testWidgets('cerrar una sesión espera al servidor y dice qué está pasando', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('POST', '/admin/me/devices/d2/sign-out', (_) {
        estadoWeb = 'SIGNED_OUT';
        return resumen();
      }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const LinkedDevicesScreen()));
      await avanzar(t, const Duration(milliseconds: 200));

      await abrirMenu(t, 'Cerrar sesión');
      await t.tap(find.widgetWithText(TextButton, 'Cerrar sesión'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Cerrando sesión…'), findsOneWidget);
      expect(find.text('Sesión cerrada'), findsNothing, reason: 'no se muestra antes de que el servidor lo confirme');
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Cerrando sesión…'), findsNothing);
      expect(find.text('Sesión cerrada'), findsOneWidget);
      expect(find.text('Sesión cerrada.'), findsOneWidget, reason: 'el aviso de confirmación');
      expect(admin.de('POST', '/admin/me/devices/d2/sign-out'), hasLength(1));
      await cerrar(t);
    });

    testWidgets('aprobar el acceso de otra cuenta espera, no se puede tocar dos veces y se va al confirmarse', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      var pendientes = [
        {
          'id': 'r1',
          'deviceName': 'Edge en Windows',
          'platform': 'Windows',
          'browser': 'Edge',
          'ip': '10.0.0.7',
          'requestedAt': hace(1),
          'adminAccount': {'id': 'otra', 'displayName': 'Pastor Luis', 'username': 'luis'},
          'approvalChannel': 'PANEL',
        },
      ];
      admin.al('GET', '/admin/security/access-requests', (_) => pendientes);
      admin.al('POST', '/admin/security/access-requests/r1/approve', (_) {
        pendientes = [];
        return {'ok': true};
      }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const LinkedDevicesScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      expect(find.text('Pastor Luis (@luis)'), findsOneWidget);

      await t.tap(find.text('Aprobar'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Aprobando…'), findsOneWidget);
      expect(find.text('Aprobar'), findsNothing, reason: 'sin botones mientras se aprueba');
      expect(find.text('Acceso aprobado.'), findsNothing);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Pastor Luis (@luis)'), findsNothing);
      expect(find.text('Acceso aprobado.'), findsOneWidget);
      expect(admin.de('POST', '/admin/security/access-requests/r1/approve'), hasLength(1));
      await cerrar(t);
    });

    testWidgets('si la aprobación ya no aplica, vuelven los botones con el motivo y sin reintentar', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('GET', '/admin/security/access-requests', (_) => [
            {
              'id': 'r1',
              'deviceName': 'Edge en Windows',
              'platform': 'Windows',
              'browser': 'Edge',
              'requestedAt': hace(1),
              'adminAccount': {'id': 'otra', 'displayName': 'Pastor Luis', 'username': 'luis'},
            },
          ]);
      admin.falla('POST', '/admin/security/access-requests/r1/approve',
          status: 409, mensaje: 'Esa solicitud ya no está pendiente.', demora: const Duration(milliseconds: 500));
      await t.pumpWidget(envolver(const LinkedDevicesScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await t.tap(find.text('Aprobar'));
      await avanzar(t, const Duration(milliseconds: 800));
      expect(find.text('Aprobar'), findsOneWidget);
      expect(find.text('No se pudo aprobar el acceso. Esa solicitud ya no está pendiente.'), findsOneWidget);
      expect(find.text('Reintentar'), findsNothing);
      await cerrar(t);
    });
  });

  group('Hoja "¿Eres tú?"', () {
    final solicitud = LinkedRequest.fromJson(pendiente);

    testWidgets('el número tocado gira mientras el servidor verifica y se cierra al confirmarse', (t) async {
      await entrarNueva();
      admin.al('GET', '/admin/me/devices', (_) => {'devices': <Object>[], 'pending': [pendiente]});
      admin.al('POST', '/admin/me/devices/requests/p1/approve', (_) => resumen(),
          demora: const Duration(seconds: 2));
      ApprovalOutcome? resultado;
      await t.pumpWidget(envolver(Builder(
        builder: (c) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async => resultado = await showApprovalSheet(c, solicitud),
              child: const Text('abrir'),
            ),
          ),
        ),
      )));
      await t.tap(find.text('abrir'));
      await avanzar(t, const Duration(milliseconds: 500));

      await t.tap(find.text('47'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Confirmando el ingreso…'), findsOneWidget);
      expect(find.text('No fui yo'), findsOneWidget, reason: 'los botones no desaparecen');
      expect(indicadorGirando(), isTrue);
      expect(resultado, isNull, reason: 'no se da por aprobado antes de tiempo');

      await avanzar(t, const Duration(milliseconds: 2400));
      expect(resultado, ApprovalOutcome.approved);
      expect(find.text('¿Eres tú?'), findsNothing);
      expect(admin.de('POST', '/admin/me/devices/requests/p1/approve'), hasLength(1));
      await cerrar(t);
    });

    testWidgets('un número equivocado se explica en la hoja y solo deja cerrar', (t) async {
      await entrarNueva();
      admin.al('GET', '/admin/me/devices', (_) => {'devices': <Object>[], 'pending': [pendiente]});
      admin.falla('POST', '/admin/me/devices/requests/p1/approve',
          mensaje: 'Ese no es el número que muestra la pantalla.', demora: const Duration(milliseconds: 500));
      ApprovalOutcome? resultado;
      await t.pumpWidget(envolver(Builder(
        builder: (c) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async => resultado = await showApprovalSheet(c, solicitud),
              child: const Text('abrir'),
            ),
          ),
        ),
      )));
      await t.tap(find.text('abrir'));
      await avanzar(t, const Duration(milliseconds: 500));
      await t.tap(find.text('12'));
      await avanzar(t, const Duration(milliseconds: 800));
      expect(find.text('Ese no es el número que muestra la pantalla.'), findsOneWidget);
      expect(find.text('Cerrar'), findsOneWidget);
      expect(admin.de('POST', '/admin/me/devices/requests/p1/approve'), hasLength(1));
      await t.tap(find.text('Cerrar'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(resultado, ApprovalOutcome.dismissed);
      await cerrar(t);
    });
  });
}
