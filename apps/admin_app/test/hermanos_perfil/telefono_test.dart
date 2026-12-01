import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/member/bloqueo_hermanos.dart';
import 'package:admin_app/member/screens/ajustes_apariencia.dart';
import 'package:admin_app/member/screens/ajustes_chats.dart';
import 'package:admin_app/member/screens/ajustes_personas.dart';
import 'package:admin_app/member/screens/ajustes_seguridad.dart';
import 'package:admin_app/member/screens/perfil.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';
import 'datos.dart';

/// Las pantallas nuevas en un teléfono angosto y con la letra más grande que
/// permite Apariencia: nada se debe desbordar.
void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();
  setUpAll(() => prepararApp(admin: admin, hermano: hermano));
  setUp(() {
    admin.limpiar();
    hermano.limpiar();
    Sincronia.I.reiniciar();
  });

  Widget telefono(Widget pantalla) => envolver(pantalla);

  Future<void> preparar(WidgetTester t) async {
    // 360 x 740 puntos, letra al 130 %.
    t.view.physicalSize = const Size(1080, 2220);
    t.view.devicePixelRatio = 3;
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await CacheLocal.hermano.olvidar();
    Locator.member.fijarParaPrueba(yoDePrueba(nombre: 'María Fernanda de los Ángeles Pérez Gómez'));
    await CacheLocal.hermano.usarCuenta('h1');
  }

  Future<void> recorrer(WidgetTester t) async {
    final s = find.byType(Scrollable);
    if (s.evaluate().isEmpty) return;
    for (var i = 0; i < 8; i++) {
      await t.drag(s.first, const Offset(0, -500));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  final pantallas = <String, Widget>{
    'Yo': const Scaffold(body: MeTab()),
    'Apariencia': const AppearanceScreen(),
    'Chats': const AjustesChatsScreen(),
    'Privacidad': const PrivacyScreen(),
    'Notificaciones': const NotificationSettingsScreen(),
    'Cuenta': const AccountScreen(),
    'Respaldo': const RespaldoScreen(),
  };

  for (final p in pantallas.entries) {
    testWidgets('${p.key} cabe en un teléfono con letra grande', (t) async {
      await preparar(t);
      await t.pumpWidget(telefono(p.value));
      await t.pump(const Duration(milliseconds: 300));
      await recorrer(t);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('Seguridad con sesiones cabe en un teléfono con letra grande', (t) async {
    await preparar(t);
    hermano.al('GET', '/m/me/sessions', (_) => [
          {
            'id': 's0',
            'deviceName': 'Xiaomi POCO X7 Pro de María',
            'platform': 'android',
            'createdAt': '2026-10-01T12:00:00.000Z',
            'lastUsedAt': '2026-11-30T12:00:00.000Z',
            'current': true,
          },
          {
            'id': 's1',
            'deviceName': 'iPhone de la casa de mi mamá',
            'platform': 'ios',
            'createdAt': '2026-09-01T12:00:00.000Z',
            'current': false,
          },
        ]);
    await t.pumpWidget(telefono(const AjustesSeguridadScreen()));
    await t.pump(const Duration(milliseconds: 300));
    await recorrer(t);
    expect(t.takeException(), isNull);
  });

  testWidgets('Personas bloqueadas cabe en un teléfono', (t) async {
    await preparar(t);
    hermano.al('GET', '/m/blocks', (_) => [hermanoDePrueba('b1', 'José Gregorio Hernández de la Torre')]);
    await t.pumpWidget(telefono(const BlockedScreen()));
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeException(), isNull);
  });

  testWidgets('la pantalla de bloqueo cabe en un teléfono', (t) async {
    await preparar(t);
    final c = BloqueoHermanos(autenticador: _Nunca())
      ..modoHermano = (() => true)
      ..activado = (() => true)
      ..sesion = (() => null);
    await t.pumpWidget(telefono(PantallaBloqueoHermanos(control: c)));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Hola, María'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}

class _Nunca implements Autenticador {
  @override
  Future<bool> disponible() async => true;

  @override
  Future<ResultadoDesbloqueo> autenticar(String motivo) async => ResultadoDesbloqueo.cancelado;
}
