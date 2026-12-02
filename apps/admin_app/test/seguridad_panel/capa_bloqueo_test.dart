// S67: las pantallas de bloqueo van encima de todo. Lo que se abra después de
// bloquear (diálogos, hojas, avisos con "Revisar", pantallas) queda debajo.
import 'dart:async';

import 'package:admin_app/core/security/capa_bloqueo.dart';
import 'package:admin_app/core/services/local_auth_service.dart';
import 'package:admin_app/core/state/auth_state.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/theme/app_theme.dart';
import 'package:admin_app/core/theme/gem_palette.dart';
import 'package:admin_app/features/auth/lock_screen.dart';
import 'package:admin_app/member/bloqueo_hermanos.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';
import 'apoyo.dart';

class _HuellaHermano implements Autenticador {
  Completer<ResultadoDesbloqueo>? pendiente;
  int veces = 0;

  @override
  Future<bool> disponible() async => true;

  @override
  Future<ResultadoDesbloqueo> autenticar(String motivo) {
    veces++;
    final c = Completer<ResultadoDesbloqueo>();
    pendiente = c;
    return c.future;
  }
}

void main() {
  final admin = ServidorFalso();
  final huella = HuellaFalsa();
  setUpAll(() async {
    await prepararApp(admin: admin);
    huella.instalar();
  });

  final nav = GlobalKey<NavigatorState>();

  setUp(() async {
    admin.limpiar();
    Sincronia.I.reiniciar();
    huella
      ..disponible = false
      ..responde = false
      ..pedidas = 0;
    await Locator.localAuth.clearAll();
  });

  /// La app con la capa de bloqueo como en main.dart.
  Widget app({
    required List<Listenable> escuchar,
    required BloqueoVisible Function() cual,
    required Widget Function(BloqueoVisible) pantalla,
  }) => MaterialApp(
    navigatorKey: nav,
    scaffoldMessengerKey: Sincronia.avisos,
    theme: AppTheme.build(GemColors.light),
    locale: const Locale('es', 'CO'),
    supportedLocales: const [Locale('es', 'CO'), Locale('es')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    builder: (context, child) => CapaDeBloqueo(
      escuchar: escuchar,
      cual: cual,
      pantalla: pantalla,
      child: child ?? const SizedBox.shrink(),
    ),
    home: const Scaffold(body: Center(child: Text('Panel secreto'))),
  );

  Widget appAdmin() => app(
    escuchar: [Locator.authState],
    cual: () => Locator.authState.phase == AuthPhase.locked
        ? BloqueoVisible.administracion
        : BloqueoVisible.ninguno,
    pantalla: (_) => const LockScreen(),
  );

  /// Lo que llega tarde, ya con la app bloqueada: el enlace de una invitación,
  /// el aviso "¿Eres tú?", un error con "Revisar" y una pantalla abierta desde
  /// el navegador de toda la app.
  void abrirCosasEncima(void Function() alRevisar) {
    final ctx = nav.currentContext!;
    unawaited(
      showDialog<void>(
        context: ctx,
        builder: (_) => AlertDialog(
          content: const Text('https://aienc.org/admin/invite/TOKEN-SECRETO'),
          actions: [
            TextButton(onPressed: () {}, child: const Text('Copiar enlace')),
          ],
        ),
      ),
    );
    unawaited(
      showModalBottomSheet<void>(
        context: ctx,
        useRootNavigator: true,
        builder: (_) =>
            const SizedBox(height: 200, child: Text('¿Eres tú? Rechazar')),
      ),
    );
    Sincronia.avisos.currentState!.showSnackBar(
      SnackBar(
        content: const Text('No se guardó el anuncio'),
        action: SnackBarAction(label: 'Revisar', onPressed: alRevisar),
      ),
    );
    unawaited(
      nav.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              const Scaffold(body: Text('Formulario de invitación')),
        ),
      ),
    );
  }

  /// Pantalla de teléfono (alto): el teclado del PIN entero a la vista.
  void telefono(WidgetTester t) {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.4;
    addTearDown(t.view.reset);
  }

  Future<void> escribirPin(WidgetTester t, String pin) async {
    for (final d in pin.split('')) {
      await t.tap(find.text(d));
      await t.pump();
    }
  }

  group('administración', () {
    testWidgets(
      'lo que se abre después de bloquear queda debajo; al desbloquear sigue ahí',
      (t) async {
        telefono(t);
        await Locator.localAuth.setPin('135790');
        await Locator.localAuth.setLockMode(LockMode.pin);
        await entrarComoAdmin();
        await t.pumpWidget(appAdmin());
        await t.pump();
        expect(find.text('Panel secreto'), findsOneWidget);

        await Locator.authState.lockForInactivity();
        await t.pump();
        expect(find.byType(LockScreen), findsOneWidget);
        expect(find.text('Panel secreto'), findsNothing);

        var revisado = false;
        abrirCosasEncima(() => revisado = true);
        await avanzar(t, const Duration(milliseconds: 800));

        for (final texto in [
          'https://aienc.org/admin/invite/TOKEN-SECRETO',
          '¿Eres tú? Rechazar',
          'Revisar',
          'Formulario de invitación',
        ]) {
          expect(
            find.text(texto),
            findsNothing,
            reason: '"$texto" no puede verse encima del bloqueo',
          );
          expect(
            find.text(texto, skipOffstage: false),
            findsWidgets,
            reason: '"$texto" existe, pero debajo',
          );
        }
        expect(find.byType(LockScreen), findsOneWidget);

        await escribirPin(t, '135790');
        await avanzar(t, const Duration(seconds: 1));
        expect(Locator.authState.phase, AuthPhase.authenticated);
        expect(find.byType(LockScreen), findsNothing);
        expect(
          find.text('Formulario de invitación'),
          findsOneWidget,
          reason: 'la dueña lo ve al desbloquear',
        );
        expect(
          revisado,
          isFalse,
          reason: 'nadie pudo tocar "Revisar" desde el bloqueo',
        );
        await dejarTerminar(t);
      },
    );

    testWidgets(
      'PIN equivocado: sigue bloqueada y nada de abajo se puede tocar',
      (t) async {
        telefono(t);
        await Locator.localAuth.setPin('135790');
        await Locator.localAuth.setLockMode(LockMode.pin);
        await entrarComoAdmin();
        await t.pumpWidget(appAdmin());
        await Locator.authState.lockForInactivity();
        await t.pump();
        // El teclado se habilita cuando la pantalla termina de prepararse.
        await avanzar(t, const Duration(milliseconds: 300));
        await escribirPin(t, '111111');
        await avanzar(t, const Duration(seconds: 1));
        expect(Locator.authState.phase, AuthPhase.locked);
        expect(
          find.text('PIN incorrecto. Inténtalo de nuevo.'),
          findsOneWidget,
        );
        expect(find.text('Panel secreto').hitTestable(), findsNothing);
        await escribirPin(t, '135790');
        await avanzar(t, const Duration(seconds: 1));
        expect(Locator.authState.phase, AuthPhase.authenticated);
      },
    );

    testWidgets(
      'los diálogos de la propia pantalla de bloqueo salen dentro de la capa',
      (t) async {
        telefono(t);
        await Locator.localAuth.setPin('135790');
        await Locator.localAuth.setLockMode(LockMode.pin);
        await entrarComoAdmin();
        await t.pumpWidget(appAdmin());
        await Locator.authState.lockForInactivity();
        await t.pump();
        await t.tap(find.text('Cerrar sesión'));
        await avanzar(t, const Duration(milliseconds: 400));
        expect(find.text('¿Cerrar sesión?'), findsOneWidget);
        await t.tap(find.text('Cancelar'));
        await avanzar(t, const Duration(milliseconds: 400));
        expect(Locator.authState.phase, AuthPhase.locked);
      },
    );

    testWidgets(
      'con huella: arrancar sin red pide la huella y no deja pasar sin ella',
      (t) async {
        telefono(t);
        huella
          ..disponible = true
          ..responde = false;
        await Locator.localAuth.setLockMode(LockMode.bio);
        await Locator.localAuth.setLastUser('pastor');
        admin.sinRed = true;
        final b = Locator.authState.bootstrap();
        await avanzar(t, const Duration(seconds: 4));
        await b;
        expect(Locator.authState.phase, AuthPhase.locked);

        await t.pumpWidget(appAdmin());
        await avanzar(t, const Duration(milliseconds: 300));
        expect(find.byType(LockScreen), findsOneWidget);
        expect(huella.pedidas, 1, reason: 'la huella se pide sola');
        expect(find.text('Entrar con mi contraseña'), findsNothing);
        expect(Locator.authState.phase, AuthPhase.locked);

        // Huella correcta, pero aún sin red: sigue bloqueada.
        huella.responde = true;
        await t.tap(find.byIcon(Icons.fingerprint));
        await avanzar(t, const Duration(seconds: 4));
        expect(Locator.authState.phase, AuthPhase.locked);
        expect(find.textContaining('No se pudo conectar'), findsOneWidget);

        // Vuelve la red: con la huella otra vez, entra.
        admin.sinRed = false;
        admin.al(
          'GET',
          '/admin/auth/session',
          (_) => {'status': 'ACTIVE', 'account': cuentaApi()},
        );
        await t.tap(find.byIcon(Icons.fingerprint));
        await avanzar(t, const Duration(milliseconds: 600));
        expect(huella.pedidas, 3);
        expect(Locator.authState.phase, AuthPhase.authenticated);
        expect(find.text('Panel secreto'), findsOneWidget);
        await dejarTerminar(t);
      },
    );
  });

  group('atrás', () {
    testWidgets('con un bloqueo puesto, "atrás" no cierra nada', (t) async {
      final bloqueado = ValueNotifier(false);
      final guardia = GuardiaAtras(() => bloqueado.value);
      // Se registra antes que la app, como en main.dart.
      WidgetsBinding.instance.addObserver(guardia);
      addTearDown(() => WidgetsBinding.instance.removeObserver(guardia));
      await t.pumpWidget(
        app(
          escuchar: [bloqueado],
          cual: () => bloqueado.value
              ? BloqueoVisible.administracion
              : BloqueoVisible.ninguno,
          pantalla: (_) => const ColoredBox(
            color: Colors.black,
            child: Center(child: Text('Bloqueado')),
          ),
        ),
      );
      unawaited(
        nav.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Text('Pantalla abierta'),
          ),
        ),
      );
      await avanzar(t, const Duration(milliseconds: 500));
      bloqueado.value = true;
      await t.pump();
      expect(find.text('Bloqueado'), findsOneWidget);

      await t.binding.handlePopRoute();
      await avanzar(t, const Duration(milliseconds: 500));
      expect(
        find.text('Pantalla abierta', skipOffstage: false),
        findsOneWidget,
        reason: 'no se cerró por debajo',
      );
      expect(find.text('Bloqueado'), findsOneWidget);

      bloqueado.value = false;
      await t.pump();
      await t.binding.handlePopRoute();
      await avanzar(t, const Duration(milliseconds: 500));
      expect(
        find.text('Pantalla abierta'),
        findsNothing,
        reason: 'sin bloqueo, atrás funciona como siempre',
      );
    });
  });

  group('modo hermano', () {
    testWidgets(
      'el bloqueo del hermano también va encima de lo que se abra después, y una sola vez',
      (t) async {
        final h = _HuellaHermano();
        final control = BloqueoHermanos(autenticador: h)
          ..modoHermano = (() => true)
          ..activado = (() => true)
          ..navegador = (() => nav.currentState)
          ..sesion = (() => null)
          ..modo = (() => null)
          ..pantallaEnCapa = true;
        addTearDown(control.reiniciar);
        await t.pumpWidget(
          app(
            escuchar: [control.bloqueado],
            cual: () => control.bloqueado.value
                ? BloqueoVisible.hermano
                : BloqueoVisible.ninguno,
            pantalla: (_) => PantallaBloqueoHermanos(control: control),
          ),
        );
        control.bloquear();
        await avanzar(t, const Duration(milliseconds: 100));
        expect(
          find.byType(PantallaBloqueoHermanos, skipOffstage: false),
          findsOneWidget,
          reason: 'una sola pantalla: la ruta solo tapa',
        );
        expect(
          find.byKey(
            const ValueKey('tapa-bloqueo-hermanos'),
            skipOffstage: false,
          ),
          findsOneWidget,
        );

        unawaited(
          showDialog<void>(
            context: nav.currentContext!,
            builder: (_) => const AlertDialog(content: Text('Mensaje privado')),
          ),
        );
        await avanzar(t, const Duration(milliseconds: 500));
        expect(find.text('Mensaje privado'), findsNothing);
        expect(find.byType(PantallaBloqueoHermanos), findsOneWidget);
        expect(h.veces, 1, reason: 'una sola huella a la vez');

        h.pendiente!.complete(ResultadoDesbloqueo.listo);
        await avanzar(t, const Duration(milliseconds: 600));
        expect(control.bloqueado.value, isFalse);
        expect(find.byType(PantallaBloqueoHermanos), findsNothing);
        expect(find.text('Mensaje privado'), findsOneWidget);
      },
    );
  });
}
