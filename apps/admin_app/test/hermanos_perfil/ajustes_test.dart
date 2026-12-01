import 'dart:io';

import 'package:admin_app/core/ajustes/ajustes_app.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/theme/gem_palette.dart';
import 'package:admin_app/member/bloqueo_hermanos.dart';
import 'package:admin_app/member/fondos_chat.dart';
import 'package:admin_app/member/screens/ajustes_apariencia.dart';
import 'package:admin_app/member/screens/ajustes_chats.dart';
import 'package:admin_app/member/screens/ajustes_datos.dart';
import 'package:admin_app/member/screens/ajustes_seguridad.dart';
import 'package:admin_app/member/screens/perfil.dart';
import 'package:admin_app/member/screens/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';
import 'datos.dart';

class _HuellaFalsa implements Autenticador {
  bool hayBloqueo = true;
  ResultadoDesbloqueo respuesta = ResultadoDesbloqueo.listo;
  int veces = 0;

  @override
  Future<bool> disponible() async => hayBloqueo;

  @override
  Future<ResultadoDesbloqueo> autenticar(String motivo) async {
    veces++;
    return respuesta;
  }
}

/// Lleva un elemento a la vista (dentro de la primera lista desplazable).
Future<void> mostrar(WidgetTester t, Finder f, {double paso = 200}) async {
  await t.scrollUntilVisible(f, paso, scrollable: find.byType(Scrollable).first);
  await t.ensureVisible(f);
  await t.pump();
}

/// El disco de verdad responde fuera del reloj falso: se alterna entre los
/// dos hasta que la pantalla termina de medir.
Future<void> esperarDisco(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await t.pump();
  }
}

Future<void> entrar() async {
  await CacheLocal.hermano.olvidar();
  Locator.member.fijarParaPrueba(yoDePrueba());
  await CacheLocal.hermano.usarCuenta('h1');
}

void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();
  final huella = _HuellaFalsa();

  setUpAll(() async {
    await prepararApp(admin: admin, hermano: hermano);
    BloqueoHermanos.I.autenticador = huella;
  });
  setUp(() async {
    admin.limpiar();
    hermano.limpiar();
    Sincronia.I.reiniciar();
    huella
      ..hayBloqueo = true
      ..respuesta = ResultadoDesbloqueo.listo
      ..veces = 0;
  });

  group('Apariencia', () {
    testWidgets('tema automático, negrita, animaciones, vibración y pestaña de inicio se aplican al tocar', (t) async {
      await Ajustes.I.restablecer();
      await t.pumpWidget(envolver(const AppearanceScreen()));
      await t.tap(find.text('Automático'));
      await t.pump();
      expect(Locator.theme.automatico, isTrue);

      await mostrar(t, find.text('Letra en negrita'), paso: 200);
      await t.tap(find.text('Letra en negrita'));
      await t.pump();
      expect(Ajustes.I.negrita, isTrue);

      await mostrar(t, find.text('Hermanos'), paso: 200);
      await t.tap(find.text('Reducir animaciones'));
      await t.tap(find.text('Vibración al confirmar'));
      await t.tap(find.text('Hermanos'));
      await t.pump();
      expect(Ajustes.I.reducirAnimaciones, isTrue);
      expect(Ajustes.I.vibracion, isFalse);
      expect(Ajustes.I.pestanaInicial, 'hermanos');
      expect(indicePestana(null), 3, reason: 'la app abre en Hermanos');
      expect(indicePestana('mensajes'), 2, reason: 'una pestaña pedida manda');

      await Locator.theme.setMode(ThemeMode.light);
      await Ajustes.I.restablecer();
      expect(indicePestana(null), 0);
    });
  });

  group('Chats', () {
    testWidgets('el fondo elegido se ve marcado y queda en los ajustes', (t) async {
      await Ajustes.I.restablecer();
      await t.pumpWidget(envolver(const AjustesChatsScreen()));
      await t.tap(find.text('Enter envía el mensaje'));
      await mostrar(t, find.byKey(const ValueKey('fondo-lavanda')), paso: 200);
      await t.tap(find.byKey(const ValueKey('fondo-lavanda')));
      await t.pump();
      expect(Ajustes.I.enterEnvia, isTrue);
      expect(Ajustes.I.fondoChat, 'lavanda');
      expect(find.byIcon(Icons.check_rounded), findsOneWidget, reason: 'solo el elegido lleva chulito');

      await mostrar(t, find.text('2x'), paso: -200);
      await t.tap(find.text('2x'));
      await t.tap(find.text('Alta'));
      await t.pump();
      expect(Ajustes.I.velocidadVoz, 2.0);
      expect(Ajustes.I.calidadFotos, 'alta');
      await Ajustes.I.restablecer();
    });

    test('fondos: liso es el fondo de la app; los demás, degradados para claro y oscuro', () {
      final liso = fondoDeChat('liso', oscuro: false) as BoxDecoration;
      expect(liso.color, GemPalette.background);
      expect(liso.gradient, isNull);
      for (final id in Ajustes.fondosChat.keys.where((k) => k != 'liso')) {
        final claro = fondoDeChat(id, oscuro: false) as BoxDecoration;
        final oscuro = fondoDeChat(id, oscuro: true) as BoxDecoration;
        expect(claro.gradient, isNotNull, reason: id);
        expect(oscuro.gradient!.colors, isNot(claro.gradient!.colors), reason: id);
      }
      expect((fondoDeChat('desconocido', oscuro: true) as BoxDecoration).gradient, isNull);
    });
  });

  group('Datos y almacenamiento', () {
    testWidgets('liberar memoria pide confirmación y nunca borra el chat', (t) async {
      await entrar();
      CacheLocal.hermano.guardar(CacheLocal.claveDe('/m/blocks'), [hermanoDePrueba('b1', 'Carlos')]);
      // Un mensaje del chat en el disco del teléfono.
      final archivo = (await t.runAsync(() async {
        final dir = await AjustesDatosScreen.carpetaChat('h1');
        await dir.create(recursive: true);
        final f = File('${dir.path}${Platform.pathSeparator}mensaje.bin');
        await f.writeAsBytes(List.filled(2048, 7));
        return f;
      }))!;

      await t.pumpWidget(envolver(const AjustesDatosScreen()));
      await esperarDisco(t);
      expect(find.text('2 KB'), findsWidgets, reason: 'mide lo que ocupa el chat');

      await t.tap(find.text('Ahorro de datos'));
      await t.pump();
      expect(Ajustes.I.ahorroDatos, isTrue);

      await mostrar(t, find.text('Liberar memoria'), paso: 200);
      await t.tap(find.text('Liberar memoria'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Liberar'), findsOneWidget, reason: 'confirmación');
      await t.tap(find.text('Liberar'));
      await esperarDisco(t);
      await avanzar(t, const Duration(milliseconds: 300));

      expect(await CacheLocal.hermano.leer(CacheLocal.claveDe('/m/blocks')), isNull);
      expect(await t.runAsync(archivo.exists), isTrue, reason: 'los mensajes no se tocan');
      expect(find.textContaining('Listo.'), findsOneWidget);
      await Ajustes.I.setAhorroDatos(false);
    });
  });

  group('Seguridad', () {
    void sesiones() => hermano.al('GET', '/m/me/sessions', (_) => [
          {
            'id': 's0',
            'deviceName': 'Mi POCO',
            'platform': 'android',
            'createdAt': '2026-10-01T12:00:00.000Z',
            'current': true,
          },
        ]);

    testWidgets('el bloqueo solo se enciende tras confirmar la huella o el bloqueo del teléfono', (t) async {
      await entrar();
      await Ajustes.I.setBloqueoHermanos(false);
      sesiones();
      await t.pumpWidget(envolver(const AjustesSeguridadScreen()));
      await avanzar(t, const Duration(milliseconds: 300));

      huella.respuesta = ResultadoDesbloqueo.cancelado;
      await t.tap(find.text('Bloquear con huella o el bloqueo del teléfono'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(huella.veces, 1);
      expect(Ajustes.I.bloqueoHermanos, isFalse, reason: 'cancelado: no se enciende');

      huella.respuesta = ResultadoDesbloqueo.listo;
      await t.tap(find.text('Bloquear con huella o el bloqueo del teléfono'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(Ajustes.I.bloqueoHermanos, isTrue);

      await t.tap(find.text('5 min'));
      await t.pump();
      expect(Ajustes.I.bloqueoHermanosTras, 300);

      // Quitarlo también pide confirmar.
      await t.tap(find.text('Bloquear con huella o el bloqueo del teléfono'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(huella.veces, 3);
      expect(Ajustes.I.bloqueoHermanos, isFalse);
      await avanzar(t, const Duration(seconds: 5));
    });

    testWidgets('si el teléfono no tiene bloqueo, se explica y no se enciende', (t) async {
      await entrar();
      await Ajustes.I.setBloqueoHermanos(false);
      sesiones();
      huella.hayBloqueo = false;
      await t.pumpWidget(envolver(const AjustesSeguridadScreen()));
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.text('Bloquear con huella o el bloqueo del teléfono'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Tu teléfono no tiene bloqueo'), findsOneWidget);
      expect(huella.veces, 0);
      expect(Ajustes.I.bloqueoHermanos, isFalse);
      await t.tap(find.text('Entendido'));
      await avanzar(t, const Duration(milliseconds: 300));
    });
  });

  group('Restablecer', () {
    testWidgets('vuelve todo como venía, pero no toca el bloqueo', (t) async {
      await entrar();
      await Ajustes.I.setNegrita(true);
      await Ajustes.I.setFondoChat('noche');
      await Ajustes.I.setBloqueoHermanos(true);
      await Locator.theme.setMode(ThemeMode.dark);
      await Locator.theme.personalizar(escalaTexto: 1.2, acento: const Color(0xFF7656AE));

      await t.pumpWidget(envolver(const Scaffold(body: MeTab())));
      await mostrar(t, find.text('Restablecer ajustes de la app'), paso: 200);
      await t.tap(find.text('Restablecer ajustes de la app'));
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.text('Restablecer'));
      await avanzar(t, const Duration(milliseconds: 300));

      expect(Ajustes.I.negrita, isFalse);
      expect(Ajustes.I.fondoChat, 'liso');
      expect(Ajustes.I.bloqueoHermanos, isTrue, reason: 'la seguridad se cambia a propósito');
      expect(Locator.theme.mode, ThemeMode.light);
      expect(Locator.theme.escalaTexto, 1.0);
      expect(Locator.theme.acento, isNull);
      await Ajustes.I.setBloqueoHermanos(false);
      await avanzar(t, const Duration(seconds: 5));
    });
  });
}
