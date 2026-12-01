import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/member/member_service.dart';
import 'package:admin_app/member/recordatorios.dart';
import 'package:admin_app/member/screens/ajustes_personas.dart';
import 'package:admin_app/member/screens/ajustes_seguridad.dart';
import 'package:admin_app/member/screens/iglesia.dart';
import 'package:admin_app/member/screens/notificaciones.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';
import 'datos.dart';

/// Recordatorios sin el sistema: se puede negar el permiso.
class _MotorFalso implements MotorRecordatorios {
  bool permiso = true;
  final programados = <int>{};

  /// El diálogo del permiso tarda lo que tarde la persona en responder.
  @override
  Future<bool> pedirPermiso() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    return permiso;
  }

  @override
  Future<void> programar(int id, String titulo, String cuerpo, DateTime cuando) async => programados.add(id);

  @override
  Future<void> cancelar(int id) async => programados.remove(id);
}

Map<String, dynamic> _notif(String id, {bool leida = false}) => {
      'id': id,
      'category': 'PRAYER',
      'title': 'Oran por ti $id',
      'body': 'Alguien ora por tu motivo.',
      'data': {'route': 'none'},
      'read': leida,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    };

Map<String, dynamic> _sesion(String id, String nombre, {bool actual = false}) => {
      'id': id,
      'deviceName': nombre,
      'platform': 'android',
      'createdAt': '2026-10-01T12:00:00.000Z',
      'lastUsedAt': DateTime.now().toUtc().toIso8601String(),
      'current': actual,
    };

/// Entra como el hermano de prueba con la memoria local vacía. Va dentro de
/// cada prueba: lo que se abre aquí vive en el reloj falso de esa prueba.
Future<void> entrar() async {
  await CacheLocal.hermano.olvidar();
  Locator.member.fijarParaPrueba(yoDePrueba());
  await CacheLocal.hermano.usarCuenta('h1');
}

void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();
  final motor = _MotorFalso();

  setUpAll(() async {
    await prepararApp(admin: admin, hermano: hermano);
    Recordatorios.usarMotor(motor);
  });
  setUp(() async {
    admin.limpiar();
    hermano.limpiar();
    Sincronia.I.reiniciar();
    motor
      ..permiso = true
      ..programados.clear();
  });

  /// Abre una pantalla, la deja cargar y la cierra (para llenar la memoria).
  Future<void> primeraVez(WidgetTester t, Widget pantalla) async {
    await t.pumpWidget(envolver(pantalla));
    await avanzar(t, const Duration(milliseconds: 300));
    await t.pumpWidget(const SizedBox());
    await dejarTerminar(t);
  }

  group('Notificaciones', () {
    testWidgets('la primera vez esqueleto; la segunda, lo guardado al instante mientras se actualiza', (t) async {
      await entrar();
      hermano.al('GET', '/m/me/notifications', (_) => {
            'items': [_notif('n1'), _notif('n2', leida: true)],
            'unread': 1,
          }, demora: const Duration(milliseconds: 200));
      await t.pumpWidget(envolver(const NotificationsScreen()));
      await t.pump(const Duration(milliseconds: 150));
      expect(find.byType(Esqueleto), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 200));
      await t.pumpWidget(const SizedBox());

      hermano.al('GET', '/m/me/notifications', (_) => {
            'items': [_notif('n3'), _notif('n1'), _notif('n2', leida: true)],
            'unread': 2,
          }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const NotificationsScreen()));
      await t.pump();
      await t.pump();
      expect(find.text('Oran por ti n1'), findsOneWidget, reason: 'lo guardado sale sin esperar');
      expect(find.byType(Esqueleto), findsNothing);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Oran por ti n3'), findsOneWidget);
      expect(Locator.member.unread, 2);
      await dejarTerminar(t);
    });

    testWidgets('Marcar leídas es instantáneo y, si el servidor falla, vuelven las no leídas', (t) async {
      await entrar();
      hermano.al('GET', '/m/me/notifications', (_) => {
            'items': [_notif('n1'), _notif('n2')],
            'unread': 2,
          });
      await t.pumpWidget(envolver(const NotificationsScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      expect(Locator.member.unread, 2);

      hermano.falla('POST', '/m/me/notifications/read', status: 500, mensaje: 'Falló', demora: const Duration(seconds: 2));
      await t.tap(find.text('Marcar leídas'));
      await t.pump();
      expect(Locator.member.unread, 0, reason: 'la campanita se apaga de una vez');
      expect(find.text('Marcar leídas'), findsNothing);

      await avanzar(t, const Duration(milliseconds: 2100));
      expect(Locator.member.unread, 2);
      expect(find.text('Marcar leídas'), findsOneWidget);
      expect(find.textContaining('No se marcaron como leídas'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('Marcar leídas confirmado queda guardado para la próxima vez', (t) async {
      await entrar();
      hermano.al('GET', '/m/me/notifications', (_) => {
            'items': [_notif('n1')],
            'unread': 1,
          });
      hermano.al('POST', '/m/me/notifications/read', (_) => null, demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const NotificationsScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await t.tap(find.text('Marcar leídas'));
      await avanzar(t, const Duration(milliseconds: 1100));
      final g = await CacheLocal.hermano.leer(CacheLocal.claveDe('/m/me/notifications'));
      expect(((g as Map)['items'] as List).every((e) => (e as Map)['read'] == true), isTrue);
      await dejarTerminar(t);
    });
  });

  group('Bloqueados y silenciados', () {
    testWidgets('desbloquear pliega a la persona al instante y no vuelve al reabrir', (t) async {
      await entrar();
      hermano.al('GET', '/m/blocks', (_) => [hermanoDePrueba('b1', 'Carlos Ruiz'), hermanoDePrueba('b2', 'Luisa Díaz')]);
      await primeraVez(t, const BlockedScreen());

      hermano.al('DELETE', '/m/members/b1/block', (_) => null, demora: const Duration(seconds: 2));
      hermano.al('GET', '/m/blocks', (_) => [hermanoDePrueba('b1', 'Carlos Ruiz'), hermanoDePrueba('b2', 'Luisa Díaz')],
          demora: const Duration(seconds: 3));
      await t.pumpWidget(envolver(const BlockedScreen()));
      await t.pump();
      await t.pump();
      expect(find.text('Carlos Ruiz'), findsOneWidget, reason: 'sale de la memoria');

      await t.tap(find.text('Desbloquear').first);
      await t.pump();
      final marca = t.widget<MarcaPendiente>(find.byKey(const ValueKey('b1')));
      expect(marca.borrando, isTrue, reason: 'se pliega de una vez');
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.byKey(const ValueKey('b1')), findsNothing);
      final g = await CacheLocal.hermano.leer(CacheLocal.claveDe('/m/blocks'));
      expect((g as List).map((e) => (e as Map)['id']), ['b2'], reason: 'la memoria ya no lo tiene');
      await avanzar(t, const Duration(seconds: 1));
      await dejarTerminar(t);
    });

    testWidgets('si desbloquear falla, vuelve a su sitio con un aviso', (t) async {
      await entrar();
      hermano.al('GET', '/m/blocks', (_) => [hermanoDePrueba('b1', 'Carlos Ruiz'), hermanoDePrueba('b2', 'Luisa Díaz')]);
      hermano.falla('DELETE', '/m/members/b1/block', status: 500, mensaje: 'Falló', demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const BlockedScreen()));
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.text('Desbloquear').first);
      await t.pump();
      expect(t.widget<MarcaPendiente>(find.byKey(const ValueKey('b1'))).borrando, isTrue);
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(t.widget<MarcaPendiente>(find.byKey(const ValueKey('b1'))).borrando, isFalse);
      final orden = t.widgetList<MarcaPendiente>(find.byType(MarcaPendiente)).map((m) => (m.key as ValueKey).value);
      expect(orden, ['b1', 'b2'], reason: 'en el mismo lugar');
      expect(find.textContaining('No se desbloqueó a Carlos Ruiz'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('quitar el silencio también es instantáneo', (t) async {
      await entrar();
      hermano.al('GET', '/m/mutes', (_) => [hermanoDePrueba('s1', 'Pedro Gómez')]);
      hermano.al('DELETE', '/m/members/s1/mute', (_) => {'muted': false}, demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const MutedScreen()));
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.text('Volver a ver'));
      await t.pump();
      expect(t.widget<MarcaPendiente>(find.byKey(const ValueKey('s1'))).borrando, isTrue);
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.text('No has silenciado a nadie'), findsOneWidget);
      await dejarTerminar(t);
    });
  });

  group('Sesiones abiertas', () {
    testWidgets('cerrar una espera al servidor mostrando que se está cerrando', (t) async {
      await entrar();
      hermano.al('GET', '/m/me/sessions', (_) => [
            _sesion('s0', 'Mi POCO', actual: true),
            _sesion('s1', 'Samsung de la casa'),
          ]);
      hermano.al('DELETE', '/m/me/sessions/s1', (_) => {'ok': true}, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const AjustesSeguridadScreen()));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Este teléfono'), findsOneWidget);

      await t.tap(find.text('Cerrar'));
      await t.pump();
      expect(find.text('Cerrando'), findsOneWidget, reason: 'se ve que está en curso');
      expect(find.text('Samsung de la casa'), findsOneWidget, reason: 'no se quita antes de que el servidor confirme');
      await t.pump(const Duration(milliseconds: 200));
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Samsung de la casa'), findsNothing);
      await dejarTerminar(t);
    });

    testWidgets('si cerrar falla, la sesión sigue en la lista y se avisa', (t) async {
      await entrar();
      hermano.al('GET', '/m/me/sessions', (_) => [
            _sesion('s0', 'Mi POCO', actual: true),
            _sesion('s1', 'Samsung de la casa'),
          ]);
      hermano.falla('DELETE', '/m/me/sessions/s1', status: 500, mensaje: 'Falló', demora: const Duration(milliseconds: 500));
      await t.pumpWidget(envolver(const AjustesSeguridadScreen()));
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.text('Cerrar'));
      await avanzar(t, const Duration(milliseconds: 700));
      expect(find.text('Samsung de la casa'), findsOneWidget);
      expect(find.text('Cerrando'), findsNothing);
      expect(find.textContaining('No se cerró la sesión de Samsung de la casa'), findsOneWidget);
      expect(hermano.de('DELETE', '/m/me/sessions/s1'), hasLength(1), reason: 'nunca se repite sola');
      await dejarTerminar(t);
    });

    testWidgets('cerrar las demás pide confirmación y deja solo este teléfono', (t) async {
      await entrar();
      hermano.al('GET', '/m/me/sessions', (_) => [
            _sesion('s0', 'Mi POCO', actual: true),
            _sesion('s1', 'Samsung de la casa'),
            _sesion('s2', 'iPhone viejo'),
          ]);
      hermano.al('POST', '/m/me/sessions/revoke-others', (_) => {'revoked': 2}, demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const AjustesSeguridadScreen()));
      await avanzar(t, const Duration(milliseconds: 300));
      await t.scrollUntilVisible(find.text('Cerrar las demás sesiones'), 200, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text('Cerrar las demás sesiones'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Cerrar las demás'), findsOneWidget, reason: 'confirmación');
      await t.tap(find.text('Cerrar las demás'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Cerrando las demás'), findsOneWidget);
      expect(find.text('iPhone viejo'), findsOneWidget);
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('iPhone viejo'), findsNothing);
      expect(find.text('Mi POCO'), findsOneWidget);
      expect(find.text('Listo. Cerramos 2 sesiones.'), findsOneWidget);
      await dejarTerminar(t);
    });
  });

  group('Iglesia', () {
    final inicio = DateTime.now().add(const Duration(days: 3)).toUtc();
    Map<String, dynamic> evento(String id) => {
          'id': id,
          'title': 'Vigilia $id',
          'type': 'CULTO',
          'scope': 'GLOBAL',
          'startsAt': inicio.toIso8601String(),
          'endsAt': inicio.add(const Duration(hours: 2)).toIso8601String(),
        };
    Map<String, dynamic> anuncio(String id) => {
          'id': id,
          'title': 'Anuncio $id',
          'description': 'Detalle del anuncio $id',
          'author': 'Pastor Juan',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        };

    testWidgets('la segunda vez anuncios y eventos salen de la memoria al instante', (t) async {
      await entrar();
      hermano.al('GET', '/announcements/latest', (_) => [anuncio('a1')]);
      hermano.al('GET', '/churches/c1/announcements', (_) => <Object>[]);
      hermano.al('GET', '/events', (_) => [evento('e1')]);
      hermano.al('GET', '/churches/c1/events', (_) => <Object>[]);
      await t.pumpWidget(envolver(const Scaffold(body: ChurchTab())));
      await t.pump(const Duration(milliseconds: 150));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Anuncio a1'), findsOneWidget);
      await t.pumpWidget(const SizedBox());

      hermano.al('GET', '/announcements/latest', (_) => [anuncio('a2'), anuncio('a1')], demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const Scaffold(body: ChurchTab())));
      await t.pump();
      await t.pump();
      expect(find.text('Anuncio a1'), findsOneWidget, reason: 'sin esperar al servidor');
      expect(find.byType(Esqueleto), findsNothing);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Anuncio a2'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('el recordatorio cambia al tocar y vuelve si no hay permiso', (t) async {
      await entrar();
      hermano.al('GET', '/announcements/latest', (_) => <Object>[]);
      hermano.al('GET', '/events', (_) => [evento('e1')]);
      await t.pumpWidget(envolver(const Scaffold(body: ChurchTab())));
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.text('Eventos'));
      await avanzar(t, const Duration(milliseconds: 500));

      await t.tap(find.byTooltip('Recordarme'));
      await t.pump();
      expect(find.byTooltip('Quitar recordatorio'), findsOneWidget, reason: 'cambia al tocar');
      await avanzar(t, const Duration(milliseconds: 300));
      expect(motor.programados, isNotEmpty);
      expect(await Recordatorios.tiene('e1'), isTrue);

      await t.tap(find.byTooltip('Quitar recordatorio'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.byTooltip('Recordarme'), findsOneWidget);
      expect(motor.programados, isEmpty);

      motor.permiso = false;
      await t.tap(find.byTooltip('Recordarme'));
      await t.pump();
      expect(find.byTooltip('Quitar recordatorio'), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.byTooltip('Recordarme'), findsOneWidget, reason: 'sin permiso vuelve');
      // El aviso anterior se retira antes de mostrar este.
      await avanzar(t, const Duration(milliseconds: 800));
      expect(find.textContaining('Activa las notificaciones'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('el detalle del anuncio se pinta con lo de la lista sin esperar', (t) async {
      await entrar();
      hermano.al('GET', '/announcements/a1', (_) => anuncio('a1'), demora: const Duration(seconds: 2));
      final a = AnuncioBreve.fromJson(anuncio('a1'));
      await t.pumpWidget(envolver(AnnouncementScreen(id: 'a1', inicial: a)));
      await t.pump();
      expect(find.text('Anuncio a1'), findsOneWidget);
      expect(find.byType(Esqueleto), findsNothing);
      await avanzar(t, const Duration(seconds: 2));
      await dejarTerminar(t);
    });
  });
}
