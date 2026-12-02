// S68: cambiar o quitar el bloqueo de la app exige primero el PIN o la huella
// actuales. La primera configuración (sin bloqueo todavía) no pide nada.
import 'package:admin_app/core/services/local_auth_service.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/theme/app_theme.dart';
import 'package:admin_app/core/theme/gem_palette.dart';
import 'package:admin_app/features/auth/setup_lock_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../soporte/arnes.dart';
import 'apoyo.dart';

void main() {
  final admin = ServidorFalso();
  final huella = HuellaFalsa();
  setUpAll(() async {
    await prepararApp(admin: admin);
    huella.instalar();
  });

  setUp(() async {
    admin.limpiar();
    Sincronia.I.reiniciar();
    huella
      ..disponible = false
      ..responde = false
      ..pedidas = 0;
    await Locator.localAuth.clearAll();
  });

  /// "Proteger la app" abierta desde Seguridad; al terminar vuelve al panel.
  Widget app() {
    final router = GoRouter(
      initialLocation: '/setup-lock',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('Panel')),
        ),
        GoRoute(
          path: '/setup-lock',
          builder: (_, _) => const SetupLockScreen(),
        ),
      ],
    );
    return MaterialApp.router(
      theme: AppTheme.build(GemColors.light),
      scaffoldMessengerKey: Sincronia.avisos,
      locale: const Locale('es', 'CO'),
      supportedLocales: const [Locale('es', 'CO'), Locale('es')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: router,
    );
  }

  Future<void> conPin(String pin) async {
    await Locator.localAuth.setPin(pin);
    await Locator.localAuth.setLockMode(LockMode.pin);
  }

  Future<void> quitarProteccion(WidgetTester t) async {
    await t.pumpWidget(app());
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Entrar sin protección'));
    await avanzar(t, const Duration(milliseconds: 400));
  }

  const avisoNoCambio =
      'No se confirmó tu identidad. La protección de la app no cambió.';

  testWidgets('primera configuración (sin bloqueo): elegir no pide nada', (
    t,
  ) async {
    await quitarProteccion(t);
    expect(find.text('Escribe tu PIN'), findsNothing);
    expect(await Locator.localAuth.lockMode(), LockMode.none);
    expect(find.text('Panel'), findsOneWidget);
  });

  testWidgets(
    'con PIN puesto, quitarlo pide el PIN actual; cancelar no cambia nada',
    (t) async {
      await conPin('246810');
      await quitarProteccion(t);
      expect(find.text('Escribe tu PIN'), findsOneWidget);
      await t.tap(find.text('Cancelar'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(await Locator.localAuth.lockMode(), LockMode.pin);
      expect(await Locator.localAuth.hasPin(), isTrue);
      expect(find.text(avisoNoCambio), findsOneWidget);
      expect(find.text('Panel'), findsNothing);
    },
  );

  testWidgets('con PIN puesto, un PIN equivocado no lo quita; el correcto sí', (
    t,
  ) async {
    await conPin('246810');
    await quitarProteccion(t);
    await t.enterText(find.byType(TextField).last, '111111');
    await avanzar(t, const Duration(milliseconds: 600));
    expect(find.text('PIN incorrecto.'), findsOneWidget);
    expect(await Locator.localAuth.lockMode(), LockMode.pin);

    await t.enterText(find.byType(TextField).last, '246810');
    await avanzar(t, const Duration(milliseconds: 800));
    expect(await Locator.localAuth.lockMode(), LockMode.none);
    expect(await Locator.localAuth.hasPin(), isFalse);
    expect(find.text('Panel'), findsOneWidget);
  });

  testWidgets('poner otro PIN también pide el actual', (t) async {
    await conPin('246810');
    await t.pumpWidget(app());
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Prefiero un PIN de 6 dígitos'));
    await t.pump();
    await t.enterText(
      find.widgetWithText(TextField, 'PIN (6 dígitos)'),
      '999999',
    );
    await t.enterText(
      find.widgetWithText(TextField, 'Confirmar PIN'),
      '999999',
    );
    await t.tap(find.text('Guardar PIN'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Escribe tu PIN'), findsOneWidget);
    await t.tap(find.text('Cancelar'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(
      await Locator.localAuth.verifyPin('246810'),
      isTrue,
      reason: 'el PIN de antes sigue',
    );
    expect(await Locator.localAuth.verifyPin('999999'), isFalse);
  });

  testWidgets('con huella puesta, si la huella no se confirma no cambia nada', (
    t,
  ) async {
    huella
      ..disponible = true
      ..responde = false;
    await Locator.localAuth.setLockMode(LockMode.bio);
    await quitarProteccion(t);
    expect(huella.pedidas, 1, reason: 'se pidió la huella actual');
    expect(await Locator.localAuth.lockMode(), LockMode.bio);
    expect(find.text(avisoNoCambio), findsOneWidget);

    huella.responde = true;
    await t.tap(find.text('Entrar sin protección'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(await Locator.localAuth.lockMode(), LockMode.none);
  });

  testWidgets('de PIN a huella: primero el PIN actual, luego la huella nueva', (
    t,
  ) async {
    huella
      ..disponible = true
      ..responde = true;
    await conPin('246810');
    await t.pumpWidget(app());
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Entrar con mi huella'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Escribe tu PIN'), findsOneWidget);
    expect(
      huella.pedidas,
      0,
      reason: 'la huella nueva va después del PIN actual',
    );
    await t.enterText(find.byType(TextField).last, '246810');
    await avanzar(t, const Duration(milliseconds: 800));
    expect(huella.pedidas, 1);
    expect(await Locator.localAuth.lockMode(), LockMode.bio);
    expect(await Locator.localAuth.hasPin(), isFalse);
  });
}
