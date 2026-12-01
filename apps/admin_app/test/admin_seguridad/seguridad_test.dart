// Pestaña de seguridad, auditoría, permisos de una cuenta e invitaciones:
// lo guardado se ve al instante, lo que cambia permisos espera al servidor
// sin bloquear la pantalla y lo que se puede deshacer se ve enseguida.
import 'package:admin_app/core/api/api_client.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/core/widgets/gem_widgets.dart';
import 'package:admin_app/features/security/account_permissions_screen.dart';
import 'package:admin_app/features/security/invitations_screen.dart';
import 'package:admin_app/features/security/security_screen.dart';
import 'package:admin_app/features/security/servidor_admin.dart';
import 'package:admin_app/features/settings/admin_settings_screen.dart';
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

  group('Pestaña de seguridad', () {
    testWidgets('las tarjetas se ven enseguida y, la segunda vez, también las cuentas', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      admin.al('GET', '/admin/security/accounts', (_) => [cuentaJson('a1', 'Pastor Luis')],
          demora: const Duration(seconds: 2));
      admin.al('GET', '/admin/support/inbox/unread', (_) => {'unread': 3});

      await t.pumpWidget(envolver(const Scaffold(body: SecurityScreen())));
      await t.pump();
      // Nada de rueda en el centro: las tarjetas no dependen del servidor.
      expect(find.text('Invitaciones'), findsOneWidget);
      expect(find.text('Ajustes de la app'), findsOneWidget);
      expect(find.byType(Esqueleto), findsOneWidget, reason: 'las cuentas, en silueta');
      await avanzar(t, const Duration(milliseconds: 2100));
      expect(find.text('Pastor Luis'), findsOneWidget);
      expect(find.text('3'), findsOneWidget, reason: 'contador de soporte');

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(envolver(const Scaffold(body: SecurityScreen())));
      await t.pump();
      await t.pump();
      expect(find.text('Pastor Luis'), findsOneWidget, reason: 'desde la memoria del teléfono');
      expect(find.byType(Esqueleto), findsNothing);
      expect(indicadorGirando(), isTrue, reason: 'la esquina gira mientras se actualiza');
      await avanzar(t, const Duration(milliseconds: 2100));
      await cerrar(t);
    });

    testWidgets('si el refresco falla sin red, la lista se queda con el aviso', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      admin.al('GET', '/admin/security/accounts', (_) => [cuentaJson('a1', 'Pastor Luis')]);
      await t.pumpWidget(envolver(const Scaffold(body: SecurityScreen())));
      await avanzar(t, const Duration(milliseconds: 200));
      expect(find.text('Pastor Luis'), findsOneWidget);

      admin.sinRed = true;
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(envolver(const Scaffold(body: SecurityScreen())));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Pastor Luis'), findsOneWidget);
      expect(find.byType(AvisoSinConexion), findsOneWidget);
      await cerrar(t);
    });

    testWidgets('"Ajustes de la app" abre los ajustes', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      await t.pumpWidget(envolver(const Scaffold(body: SecurityScreen())));
      await t.pump();
      await t.tap(find.text('Ajustes de la app'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(find.byType(AdminSettingsScreen), findsOneWidget);
      await cerrar(t);
    });

    testWidgets('el historial de auditoría abre al instante la segunda vez', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      admin.al('GET', '/admin/security/accounts', (_) => <Object>[]);
      admin.al('GET', '/admin/security/audit-logs', (_) => [
            {
              'id': 'l1',
              'actionType': 'ADMIN_LOGIN_SUCCESS',
              'description': 'Entró al panel',
              'createdAt': hace(),
              'actorAdminAccount': {'displayName': 'Pastor Luis'},
            },
          ], demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const Scaffold(body: SecurityScreen())));
      await t.pump();
      await t.tap(find.text('Historial de auditoría'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(find.byType(Esqueleto), findsOneWidget, reason: 'silueta, no rueda');
      await avanzar(t, const Duration(milliseconds: 1700));
      expect(find.text('Entró al panel'), findsOneWidget);

      t.state<NavigatorState>(find.byType(Navigator)).pop();
      await avanzar(t, const Duration(milliseconds: 500));
      await t.tap(find.text('Historial de auditoría'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Entró al panel'), findsOneWidget);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(seconds: 2));
      await cerrar(t);
    });
  });

  testWidgets('el historial de una cuenta: silueta la primera vez, memoria la segunda', (t) async {
    pantallaAlta(t);
    await entrarNueva();
    admin.al('GET', '/admin/security/accounts', (_) => [cuentaJson('a1', 'Pastor Luis')]);
    admin.al('GET', '/admin/security/accounts/a1/history', (_) => {
          'account': cuentaJson('a1', 'Pastor Luis'),
          'actions': [
            {'id': 'x1', 'actionType': 'ADMIN_LOGIN_SUCCESS', 'description': 'Entró desde el teléfono', 'createdAt': hace()},
          ],
        }, demora: const Duration(seconds: 1));
    await t.pumpWidget(envolver(const Scaffold(body: SecurityScreen())));
    await avanzar(t, const Duration(milliseconds: 200));

    Future<void> abrirHistorial() async {
      await t.tap(find.text('Pastor Luis'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Ver historial'));
      await avanzar(t, const Duration(milliseconds: 400));
    }

    await abrirHistorial();
    expect(find.byType(Esqueleto), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 800));
    expect(find.text('Entró desde el teléfono'), findsOneWidget);
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await avanzar(t, const Duration(milliseconds: 500));

    await abrirHistorial();
    expect(find.text('Entró desde el teléfono'), findsOneWidget);
    expect(indicadorGirando(), isTrue);
    await avanzar(t, const Duration(seconds: 1));
    await cerrar(t);
  });

  group('Motivo que da el servidor', () {
    ApiException rechazo(Object? mensaje) =>
        ApiException(409, 'Ya existe o el estado actual no lo permite.', raw: {'message': mensaje});

    test('se muestra si viene en español', () {
      expect(motivoServidor(rechazo('Ese usuario ya existe.')), 'Ese usuario ya existe.');
      expect(motivoServidor(rechazo('Rechazado')), 'Rechazado');
    });

    test('se ignora si viene en inglés o como lista de validaciones', () {
      expect(motivoServidor(rechazo('Invalid request origin')), 'Ya existe o el estado actual no lo permite.');
      expect(motivoServidor(rechazo(['username must be a string'])), 'Ya existe o el estado actual no lo permite.');
    });

    test('conMotivo deja pasar los errores de red tal cual (para el reintento seguro)', () async {
      final red = DioException(requestOptions: RequestOptions(path: '/x'), type: DioExceptionType.connectionError);
      await expectLater(conMotivo<void>(() async => throw red), throwsA(same(red)));
      await expectLater(
        conMotivo<void>(() async => throw rechazo('Esa iglesia ya está asignada.')),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', 'Esa iglesia ya está asignada.')),
      );
    });
  });

  group('Permisos de una cuenta', () {
    late List<String> globales;
    late List<Map<String, dynamic>> asignadas;

    void servidor({Duration demora = const Duration(milliseconds: 10)}) {
      globales = [];
      asignadas = [
        {'id': 'as1', 'churchId': 'c1', 'churchName': 'Betania', 'permissions': ['SUBMIT_REPORTS']},
      ];
      admin.al('GET', '/admin/security/accounts/a1/history', (_) => {
            'account': cuentaJson('a1', 'Pastor Luis', globales: globales, iglesias: asignadas),
            'actions': <Object>[],
          }, demora: demora);
      admin.al('GET', '/admin/security/permissions/catalog', (_) => catalogoJson(), demora: demora);
      admin.al('GET', '/admin/churches', (_) => [iglesiaJson('c1', 'Betania'), iglesiaJson('c2', 'Getsemaní')],
          demora: demora);
    }

    testWidgets('la segunda vez abre al instante desde la memoria', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor(demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const AccountPermissionsScreen(accountId: 'a1')));
      await t.pump();
      expect(find.byType(Esqueleto), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.text('Betania'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(envolver(const AccountPermissionsScreen(accountId: 'a1')));
      await t.pump();
      await t.pump();
      expect(find.text('Betania'), findsOneWidget);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 1100));
      await cerrar(t);
    });

    testWidgets('guardar permisos globales espera al servidor con la rueda en el botón', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('PATCH', '/admin/security/accounts/a1/permissions', (p) {
        globales = [for (final g in (p.data as Map)['globalPermissions'] as List) g as String];
        return {'ok': true};
      }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const AccountPermissionsScreen(accountId: 'a1')));
      await avanzar(t, const Duration(milliseconds: 200));

      await t.tap(find.text('Gestionar iglesias'));
      await t.pump();
      expect(find.text('Cambios sin guardar'), findsOneWidget);
      await t.tap(find.text('Guardar permisos globales'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Guardar permisos globales'), findsNothing, reason: 'el botón muestra la rueda');
      expect(indicadorGirando(), isTrue);
      expect(find.text('Permisos globales actualizados.'), findsNothing,
          reason: 'no se da por guardado antes de que el servidor responda');

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Permisos globales actualizados.'), findsOneWidget);
      expect(find.text('Cambios sin guardar'), findsNothing);
      expect(admin.de('PATCH', '/admin/security/accounts/a1/permissions'), hasLength(1));
      await cerrar(t);
    });

    testWidgets('si el servidor rechaza, se explica, el borrador queda y no se repite solo', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.falla('PATCH', '/admin/security/accounts/a1/permissions',
          mensaje: 'No puedes quitarte ese permiso.', demora: const Duration(milliseconds: 500));
      await t.pumpWidget(envolver(const AccountPermissionsScreen(accountId: 'a1')));
      await avanzar(t, const Duration(milliseconds: 200));
      await t.tap(find.text('Gestionar iglesias'));
      await t.pump();
      await t.tap(find.text('Guardar permisos globales'));
      await avanzar(t, const Duration(milliseconds: 800));
      expect(find.text('No se pudieron guardar los permisos globales. No puedes quitarte ese permiso.'),
          findsOneWidget);
      expect(find.text('Cambios sin guardar'), findsOneWidget);
      expect(admin.de('PATCH', '/admin/security/accounts/a1/permissions'), hasLength(1));
      await cerrar(t);
    });

    testWidgets('quitar una iglesia queda en "Quitando…" hasta que el servidor confirma', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('POST', '/admin/security/accounts/a1/churches/c1/remove', (_) {
        asignadas = [];
        return {'ok': true};
      }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const AccountPermissionsScreen(accountId: 'a1')));
      await avanzar(t, const Duration(milliseconds: 200));

      await t.tap(find.text('Quitar').first);
      await t.pump();
      await t.tap(find.text('Quitar').last);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Quitando…'), findsOneWidget);
      expect(find.text('Betania'), findsOneWidget, reason: 'sigue hasta que el servidor lo confirme');
      expect(find.byType(Esqueleto), findsNothing, reason: 'nada de recargar la pantalla entera');

      await avanzar(t, const Duration(milliseconds: 2500));
      expect(find.text('Betania'), findsNothing);
      expect(find.text('Quitando…'), findsNothing);
      await cerrar(t);
    });

    testWidgets('el "Reintentar" de los permisos globales sirve aunque ya se haya salido', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('PATCH', '/admin/security/accounts/a1/permissions', (p) {
        globales = [for (final g in (p.data as Map)['globalPermissions'] as List) g as String];
        return {'ok': true};
      }, demora: const Duration(milliseconds: 300));
      admin.falla('PATCH', '/admin/security/accounts/a1/permissions',
          status: 500, mensaje: 'Error interno', veces: 1, demora: const Duration(seconds: 1));
      await t.pumpWidget(envolverConRaiz(const AccountPermissionsScreen(accountId: 'a1')));
      await abrirPantalla(t);
      await t.tap(find.text('Gestionar iglesias'));
      await t.pump();
      await t.tap(find.text('Guardar permisos globales'));
      await avanzar(t, const Duration(milliseconds: 200));
      // La pantalla sigue usable mientras tanto: se sale antes de la respuesta.
      await cerrarPantalla(t);
      expect(find.byType(AccountPermissionsScreen), findsNothing);
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.textContaining('No se pudieron guardar los permisos globales'), findsOneWidget);

      await t.tap(find.text('Reintentar'));
      await avanzar(t, const Duration(milliseconds: 100));
      expect(admin.de('PATCH', '/admin/security/accounts/a1/permissions'), hasLength(2),
          reason: 'antes el botón no hacía nada con la pantalla cerrada');
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Permisos globales actualizados.'), findsOneWidget);
      expect(globales, ['MANAGE_CHURCHES'], reason: 'se manda lo mismo que se había marcado');
      await cerrar(t);
    });

    testWidgets('"Revisar" de una asignación fallida abre el formulario aunque ya se haya salido', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('POST', '/admin/security/accounts/a1/churches', (p) {
        asignadas = [
          ...asignadas,
          {'id': 'as2', 'churchId': 'c2', 'churchName': 'Getsemaní', 'permissions': (p.data as Map)['permissions']},
        ];
        return {'ok': true};
      }, demora: const Duration(milliseconds: 300));
      admin.falla('POST', '/admin/security/accounts/a1/churches',
          status: 409, mensaje: 'Esa cuenta está inactiva.', veces: 1, demora: const Duration(seconds: 1));
      await t.pumpWidget(envolverConRaiz(const AccountPermissionsScreen(accountId: 'a1')));
      await abrirPantalla(t);

      await t.tap(find.text('Asignar otra'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.byType(DropdownButton<String>));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Getsemaní — Valledupar').last);
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.widgetWithText(GemPrimaryButton, 'Asignar iglesia'));
      await avanzar(t, const Duration(milliseconds: 100));
      expect(find.text('Asignando…'), findsOneWidget);
      await cerrarPantalla(t);
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.text('No se pudo asignar la iglesia. Esa cuenta está inactiva.'), findsOneWidget);

      await t.tap(find.text('Revisar'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(find.text('Esa cuenta está inactiva.'), findsOneWidget, reason: 'el motivo, en el formulario');
      expect(find.text('Getsemaní — Valledupar'), findsOneWidget, reason: 'lo elegido sigue elegido');
      await t.tap(find.widgetWithText(GemPrimaryButton, 'Asignar iglesia'));
      await avanzar(t, const Duration(milliseconds: 600));
      expect(admin.de('POST', '/admin/security/accounts/a1/churches'), hasLength(2));
      expect(find.text('Se asignó Getsemaní.'), findsOneWidget);
      await cerrar(t);
    });

    testWidgets('asignar una iglesia rechazada: la tarjeta se va y "Revisar" vuelve al formulario', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.falla('POST', '/admin/security/accounts/a1/churches',
          status: 409, mensaje: 'Esa iglesia ya está asignada.', demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const AccountPermissionsScreen(accountId: 'a1')));
      await avanzar(t, const Duration(milliseconds: 200));

      await t.tap(find.text('Asignar otra'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.byType(DropdownButton<String>));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Getsemaní — Valledupar').last);
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.widgetWithText(GemPrimaryButton, 'Asignar iglesia'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Getsemaní'), findsOneWidget, reason: 'la tarjeta aparece enseguida');
      expect(find.text('Asignando…'), findsOneWidget);

      await avanzar(t, const Duration(milliseconds: 900));
      expect(find.text('Getsemaní'), findsNothing);
      expect(find.text('No se pudo asignar la iglesia. Esa iglesia ya está asignada.'), findsOneWidget);
      await t.tap(find.text('Revisar'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(find.text('Asignar iglesia'), findsWidgets);
      expect(find.text('Esa iglesia ya está asignada.'), findsOneWidget, reason: 'el motivo, en el formulario');
      expect(find.text('Getsemaní — Valledupar'), findsOneWidget, reason: 'lo elegido sigue elegido');
      await cerrar(t);
    });
  });

  group('Invitaciones', () {
    late List<Map<String, dynamic>> invitaciones;

    Map<String, dynamic> invitacion(String id, String usuario, {String status = 'PENDING'}) => {
          'id': id,
          'username': usuario,
          'displayName': 'Persona $usuario',
          'targetRole': 'ADMIN',
          'assignedChurchId': 'c1',
          'assignedChurchName': 'Betania',
          'status': status,
          'expiresAt': enDias(7),
          'acceptedAt': null,
          'createdAt': hace(60),
        };

    void servidor({Duration demora = const Duration(milliseconds: 10)}) {
      invitaciones = [invitacion('i1', 'ana')];
      admin.al('GET', '/admin/security/invitations', (_) => invitaciones, demora: demora);
      admin.al('GET', '/admin/churches', (_) => [iglesiaJson('c1', 'Betania')]);
      admin.al('GET', '/admin/security/permissions/catalog', (_) => catalogoJson());
    }

    testWidgets('la segunda vez la lista sale de la memoria y se actualiza por detrás', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor(demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const InvitationsScreen()));
      await t.pump();
      expect(find.byType(Esqueleto), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.text('@ana'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(envolver(const InvitationsScreen()));
      await t.pump();
      await t.pump();
      expect(find.text('@ana'), findsOneWidget);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 1100));
      await cerrar(t);
    });

    Finder botonRevocar() => find.widgetWithText(OutlinedButton, 'Revocar');

    testWidgets('revocar espera al servidor con "Revocando…" y solo entonces se ve revocada', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('DELETE', '/admin/security/invitations/i1', (_) {
        invitaciones = [invitacion('i1', 'ana', status: 'REVOKED')];
        return null;
      }, demora: const Duration(seconds: 2), status: 204);
      await t.pumpWidget(envolver(const InvitationsScreen()));
      await avanzar(t, const Duration(milliseconds: 200));

      await t.tap(botonRevocar());
      await t.pump();
      await t.tap(find.text('Revocar').last);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Revocando…'), findsOneWidget);
      expect(find.text('Revocada'), findsNothing,
          reason: 'cortar un acceso no se muestra hecho antes de que el servidor lo confirme');
      expect(find.text('Pendiente'), findsOneWidget);
      expect(botonRevocar(), findsNothing, reason: 'no se puede tocar dos veces');
      expect(opacidadDe(t, find.text('@ana')), lessThan(1), reason: 'tenue mientras se confirma');
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Revocada'), findsOneWidget);
      expect(find.text('Revocando…'), findsNothing);
      expect(find.text('Invitación de @ana revocada. El enlace ya no sirve.'), findsOneWidget);
      expect(opacidadDe(t, find.text('@ana')), 1);
      expect(admin.de('DELETE', '/admin/security/invitations/i1'), hasLength(1));
      await cerrar(t);
    });

    testWidgets('si revocar falla, sigue pendiente con su botón y se avisa', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.falla('DELETE', '/admin/security/invitations/i1',
          status: 409, mensaje: 'Esa invitación ya fue aceptada.', demora: const Duration(milliseconds: 500));
      await t.pumpWidget(envolver(const InvitationsScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await t.tap(botonRevocar());
      await t.pump();
      await t.tap(find.text('Revocar').last);
      await avanzar(t, const Duration(milliseconds: 100));
      expect(find.text('Revocando…'), findsOneWidget);
      expect(find.text('Revocada'), findsNothing);
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.text('Revocando…'), findsNothing);
      expect(find.text('Pendiente'), findsOneWidget);
      expect(botonRevocar(), findsOneWidget);
      expect(find.text('No se pudo revocar la invitación de @ana. Esa invitación ya fue aceptada.'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(admin.de('DELETE', '/admin/security/invitations/i1'), hasLength(1), reason: 'no se repite sola');
      await cerrar(t);
    });

    testWidgets('el "Reintentar" de revocar sirve aunque ya se haya salido', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('DELETE', '/admin/security/invitations/i1', (_) {
        invitaciones = [invitacion('i1', 'ana', status: 'REVOKED')];
        return null;
      }, demora: const Duration(milliseconds: 300), status: 204);
      admin.falla('DELETE', '/admin/security/invitations/i1',
          status: 500, mensaje: 'Error interno', veces: 1, demora: const Duration(seconds: 1));
      await t.pumpWidget(envolverConRaiz(const InvitationsScreen()));
      await abrirPantalla(t);
      await t.tap(botonRevocar());
      await t.pump();
      await t.tap(find.text('Revocar').last);
      await avanzar(t, const Duration(milliseconds: 200));
      expect(find.text('Revocando…'), findsOneWidget);
      await cerrarPantalla(t);
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.textContaining('No se pudo revocar la invitación de @ana'), findsOneWidget);

      await t.tap(find.text('Reintentar'));
      await avanzar(t, const Duration(milliseconds: 100));
      expect(admin.de('DELETE', '/admin/security/invitations/i1'), hasLength(2));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Invitación de @ana revocada. El enlace ya no sirve.'), findsOneWidget);
      await cerrar(t);
    });

    Future<void> llenarFormulario(WidgetTester t) async {
      await t.tap(find.text('Nueva'));
      await avanzar(t, const Duration(milliseconds: 500));
      await t.enterText(find.widgetWithText(TextField, 'Usuario'), 'juan.perez');
      await t.enterText(find.widgetWithText(TextField, 'Nombre visible'), 'Juan Pérez');
      await t.tap(find.byType(DropdownButton<String>));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Betania — Valledupar').last);
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Generar invitación'));
      await t.pump();
    }

    testWidgets('crear: el formulario se cierra al instante y el enlace sale al llegar', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.al('POST', '/admin/security/invitations', (_) {
        invitaciones = [invitacion('i9', 'juan.perez'), ...invitaciones];
        return {
          'id': 'i9',
          'token': 'tok-secreto-123',
          'username': 'juan.perez',
          'displayName': 'Juan Pérez',
          'targetRole': 'ADMIN',
          'assignedChurchId': 'c1',
          'expiresAt': enDias(7),
        };
      }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const InvitationsScreen()));
      await avanzar(t, const Duration(milliseconds: 200));

      await llenarFormulario(t);
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Generar invitación'), findsNothing, reason: 'el formulario ya se cerró');
      expect(find.text('Generando enlace…'), findsOneWidget);
      expect(find.text('Juan Pérez'), findsOneWidget);
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Invitación creada para @juan.perez'), findsOneWidget);
      expect(find.textContaining('tok-secreto-123'), findsOneWidget);
      expect(find.text('Generando enlace…'), findsNothing);
      expect(admin.de('POST', '/admin/security/invitations'), hasLength(1));

      await t.tap(find.text('Copiar enlace'));
      await t.pump();
      await t.tap(find.text('Cerrar'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('@juan.perez'), findsOneWidget);
      await cerrar(t);
    });

    testWidgets('crear rechazado: "Revisar" vuelve a abrir el formulario con lo escrito', (t) async {
      pantallaAlta(t);
      await entrarNueva();
      servidor();
      admin.falla('POST', '/admin/security/invitations',
          status: 409, mensaje: 'Ese usuario ya existe.', demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const InvitationsScreen()));
      await avanzar(t, const Duration(milliseconds: 200));

      await llenarFormulario(t);
      await avanzar(t, const Duration(milliseconds: 1200));
      expect(find.text('Generando enlace…'), findsNothing);
      expect(find.text('No se pudo crear la invitación para @juan.perez. Ese usuario ya existe.'), findsOneWidget);
      expect(admin.de('POST', '/admin/security/invitations'), hasLength(1), reason: 'no se repite solo');

      await t.tap(find.text('Revisar'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(find.text('juan.perez'), findsOneWidget, reason: 'lo escrito sigue ahí');
      expect(find.text('Juan Pérez'), findsOneWidget);
      expect(find.text('Ese usuario ya existe.'), findsOneWidget);
      await cerrar(t);
    });
  });
}
