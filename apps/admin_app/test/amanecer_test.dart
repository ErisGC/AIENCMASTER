import 'package:admin_app/core/theme/amanecer.dart';
import 'package:admin_app/core/theme/gem_palette.dart';
import 'package:admin_app/core/theme/theme_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Contraste WCAG entre dos colores opacos.
double contraste(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final claro = la > lb ? la : lb;
  final oscuro = la > lb ? lb : la;
  return (claro + 0.05) / (oscuro + 0.05);
}

Matcher mismoColor(Color esperado) => predicate<Color>(
  (c) =>
      (c.r - esperado.r).abs() < 1 / 255 &&
      (c.g - esperado.g).abs() < 1 / 255 &&
      (c.b - esperado.b).abs() < 1 / 255 &&
      (c.a - esperado.a).abs() < 1 / 255,
  'el color $esperado',
);

void expectCuadro(
  CuadroAmanecer c, {
  required double salida,
  required double manana,
  required double solY,
  required double resplandor,
  required double rayos,
}) {
  const e = 1e-6;
  expect(c.salida, closeTo(salida, e), reason: 'salida');
  expect(c.manana, closeTo(manana, e), reason: 'mañana');
  expect(c.solY, closeTo(solY, e), reason: 'solY');
  expect(c.resplandor, closeTo(resplandor, e), reason: 'resplandor');
  expect(c.rayos, closeTo(rayos, e), reason: 'rayos');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Ciclo del amanecer (tabla de la especificación)', () {
    test('los puntos de la tabla dan sus valores exactos', () {
      expectCuadro(
        CuadroAmanecer.en(0),
        salida: 0,
        manana: 0,
        solY: 1.04,
        resplandor: 0.35,
        rayos: 0,
      );
      expectCuadro(
        CuadroAmanecer.en(0.30),
        salida: 1,
        manana: 0,
        solY: 0.76,
        resplandor: 1,
        rayos: 0.9,
      );
      expectCuadro(
        CuadroAmanecer.en(0.55),
        salida: 0,
        manana: 1,
        solY: 0.54,
        resplandor: 0.75,
        rayos: 0.5,
      );
      expectCuadro(
        CuadroAmanecer.en(0.80),
        salida: 0,
        manana: 1,
        solY: 0.52,
        resplandor: 0.7,
        rayos: 0.4,
      );
      expectCuadro(
        CuadroAmanecer.en(1),
        salida: 0,
        manana: 0,
        solY: 1.04,
        resplandor: 0.35,
        rayos: 0,
      );
    });

    test('da la vuelta fuera de 0 a 1', () {
      final base = CuadroAmanecer.en(0.30);
      for (final t in [1.30, 2.30, -0.70]) {
        final c = CuadroAmanecer.en(t);
        expect(c.salida, closeTo(base.salida, 1e-6), reason: 't=$t');
        expect(c.solY, closeTo(base.solY, 1e-6), reason: 't=$t');
      }
    });

    test('entre dos puntos pasa con ease-in-out', () {
      // A mitad de tramo la curva es simétrica: justo la mitad.
      final medio = CuadroAmanecer.en(0.15);
      expect(medio.salida, closeTo(0.5, 1e-3));
      expect(medio.solY, closeTo(0.90, 1e-3));
      // Al empezar el tramo va más despacio que una recta.
      final cuarto = CuadroAmanecer.en(0.075);
      expect(cuarto.salida, lessThan(0.25));
      expect(cuarto.salida, greaterThan(0));
      // Y al final, más rápido que una recta (se acerca antes).
      expect(CuadroAmanecer.en(0.225).salida, greaterThan(0.75));
    });

    test('el cuadro fijo es la mañana clara', () {
      final f = CuadroAmanecer.fijo;
      expect(f.salida, closeTo(0, 1e-6));
      expect(f.manana, closeTo(1, 1e-6));
      expect(f.solY, inInclusiveRange(0.52, 0.54));
    });

    test('dura 48 segundos', () {
      expect(CuadroAmanecer.duracion, const Duration(seconds: 48));
    });
  });

  group('Colores', () {
    test('el cielo va del alba a la salida y a la mañana', () {
      for (final p in [PaletaAmanecer.claro, PaletaAmanecer.oscuro]) {
        final alba = p.cielo(CuadroAmanecer.en(0));
        final salida = p.cielo(CuadroAmanecer.en(0.30));
        final manana = p.cielo(CuadroAmanecer.en(0.55));
        for (var i = 0; i < 3; i++) {
          expect(alba[i], mismoColor(p.alba[i]));
          expect(salida[i], mismoColor(p.salida[i]));
          expect(manana[i], mismoColor(p.manana[i]));
        }
        // A mitad del primer tramo, a medio camino entre alba y salida.
        final medio = p.cielo(CuadroAmanecer.en(0.15));
        expect(medio[0], mismoColor(Color.lerp(p.alba[0], p.salida[0], 0.5)!));
      }
    });

    test('los valores de la especificación', () {
      expect(PaletaAmanecer.para(Brightness.light), same(PaletaAmanecer.claro));
      expect(PaletaAmanecer.para(Brightness.dark), same(PaletaAmanecer.oscuro));
      expect(
        PaletaAmanecer.oscuro.manana[2],
        mismoColor(const Color(0xFF1A3B5E)),
      );
      // Núcleo: 90 % en claro, 30 % en oscuro.
      expect(PaletaAmanecer.claro.nucleo.a, closeTo(0.90, 0.01));
      expect(PaletaAmanecer.oscuro.nucleo.a, closeTo(0.30, 0.01));
      expect(PaletaAmanecer.oscuro.resplandor.a, closeTo(0.18, 0.01));
      expect(PaletaAmanecer.oscuro.rayos.a, closeTo(0.08, 0.01));
    });

    test('los textos apagados siguen legibles sobre el cielo', () {
      final claro = GemColors.light.conAmanecer();
      final oscuro = GemColors.dark.conAmanecer();
      expect(claro.textMuted, isNot(GemColors.light.textMuted));
      expect(oscuro.isDark, isTrue);
      expect(claro.isDark, isFalse);

      // Claro: el peor punto es donde se cruzan las dos cordilleras.
      final pc = PaletaAmanecer.claro;
      for (final capa in [pc.alba, pc.salida, pc.manana]) {
        for (final cielo in capa) {
          final cordilleras = Color.alphaBlend(
            pc.cercana,
            Color.alphaBlend(pc.lejana, cielo),
          );
          expect(
            contraste(claro.textMuted, cordilleras),
            greaterThanOrEqualTo(4.5),
            reason: 'claro sobre $cielo',
          );
        }
      }

      // Oscuro: el texto blanco aguanta el halo, los rayos y una nube en
      // todo el cielo; el apagado, en la parte alta, que es donde va.
      final po = PaletaAmanecer.oscuro;
      Color conHalo(Color cielo) => Color.alphaBlend(
        po.nubes,
        Color.alphaBlend(po.rayos, Color.alphaBlend(po.resplandor, cielo)),
      );
      for (final capa in [po.alba, po.salida, po.manana]) {
        for (var i = 0; i < 3; i++) {
          final fondo = conHalo(capa[i]);
          expect(
            contraste(Colors.white, fondo),
            greaterThanOrEqualTo(4.5),
            reason: 'blanco sobre ${capa[i]}',
          );
          if (i < 2) {
            expect(
              contraste(oscuro.textMuted, fondo),
              greaterThanOrEqualTo(4.5),
              reason: 'apagado sobre ${capa[i]}',
            );
          }
        }
      }
    });
  });

  group('Preferencia', () {
    tearDown(() {
      // Se deja la paleta global como la encuentran las demás pruebas.
      ThemeController()
        ..usarAmanecer(true)
        ..usarAmanecer(false);
    });

    test('arranca encendido y se guarda al apagarlo', () async {
      SharedPreferences.setMockInitialValues({});
      final tema = ThemeController();
      await tema.load();
      final c = AmanecerController(tema);
      await c.load();
      expect(c.encendido, isTrue);
      expect(tema.amanecer, isTrue);
      expect(GemPalette.textMuted, GemColors.light.conAmanecer().textMuted);

      var avisos = 0;
      c.addListener(() => avisos++);
      expect(await c.alternar(), isFalse);
      expect(avisos, 1);
      expect(tema.amanecer, isFalse);
      expect(GemPalette.textMuted, GemColors.light.textMuted);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(AmanecerController.clave), isFalse);

      // Poner el mismo valor no avisa de nuevo.
      await c.establecer(false);
      expect(avisos, 1);
    });

    test('respeta que lo hayan apagado', () async {
      SharedPreferences.setMockInitialValues({AmanecerController.clave: false});
      final tema = ThemeController();
      await tema.load();
      final c = AmanecerController(tema);
      await c.load();
      expect(c.encendido, isFalse);
      expect(tema.amanecer, isFalse);
    });
  });
}
