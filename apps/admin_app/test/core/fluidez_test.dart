import 'dart:io';

import 'package:admin_app/core/ajustes/ajustes_app.dart';
import 'package:admin_app/core/api/api_client.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/theme/gem_palette.dart';
import 'package:admin_app/core/theme/theme_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../soporte/arnes.dart';

void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();

  setUpAll(() => prepararApp(admin: admin, hermano: hermano));
  setUp(() {
    admin.limpiar();
    hermano.limpiar();
    Sincronia.I.reiniciar();
  });

  group('Sincronia.optimista', () {
    testWidgets('aplica enseguida, gira en la esquina y desaparece al confirmar', (t) async {
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      final pasos = <String>[];
      final listo = optimista<int>(
        aplicar: () => pasos.add('aplicar'),
        tarea: () async {
          await Future<void>.delayed(const Duration(seconds: 2));
          return 7;
        },
        confirmar: (v) => pasos.add('confirmar $v'),
        revertir: (_) => pasos.add('revertir'),
        queFallo: 'No se pudo guardar',
      );
      expect(pasos, ['aplicar']);
      await t.pump(const Duration(milliseconds: 300));
      expect(indicadorGirando(), isTrue);
      expect(t.widget<AnimatedOpacity>(find.ancestor(of: indicador, matching: find.byType(AnimatedOpacity)).first).opacity, 1);

      await avanzar(t, const Duration(seconds: 2));
      expect(await listo, isTrue);
      expect(pasos, ['aplicar', 'confirmar 7']);
      expect(Sincronia.I.fase, FaseSincronia.lista);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);

      await dejarTerminar(t);
      expect(Sincronia.I.fase, FaseSincronia.quieta);
      expect(t.widget<AnimatedOpacity>(find.ancestor(of: indicador, matching: find.byType(AnimatedOpacity)).first).opacity, 0);
    });

    testWidgets('si el servidor rechaza, revierte y avisa con Reintentar', (t) async {
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      var aplicado = 0;
      var revertido = 0;
      var intentos = 0;
      final r = optimista<void>(
        aplicar: () => aplicado++,
        tarea: () async {
          intentos++;
          await Future<void>.delayed(const Duration(milliseconds: 200));
          if (intentos == 1) throw ApiException(400, 'Datos inválidos.');
        },
        revertir: (_) => revertido++,
        queFallo: 'No se pudo guardar el anuncio.',
      );
      await avanzar(t, const Duration(milliseconds: 400));
      expect(await r, isFalse);
      expect(aplicado, 1);
      expect(revertido, 1);
      expect(intentos, 1, reason: 'un rechazo del servidor no se repite solo');
      expect(Sincronia.I.fase, FaseSincronia.fallo);
      expect(find.text('No se pudo guardar el anuncio. Datos inválidos.'), findsOneWidget);

      await t.tap(find.text('Reintentar'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(aplicado, 2, reason: 'reintentar vuelve a mostrar el cambio');
      expect(intentos, 2);
      expect(revertido, 1);
      await dejarTerminar(t);
    });

    testWidgets('sin red, reintenta solo; si no llegó, no duplica nada', (t) async {
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      var intentos = 0;
      final r = optimista<String>(
        tarea: () async {
          intentos++;
          if (intentos < 3) {
            throw DioException(
              requestOptions: RequestOptions(path: '/x'),
              type: DioExceptionType.connectionError,
            );
          }
          return 'ok';
        },
        queFallo: 'No se pudo',
      );
      await avanzar(t, const Duration(milliseconds: 500));
      expect(await r, isTrue);
      expect(intentos, 3);
      await dejarTerminar(t);
    });

    testWidgets('un tiempo agotado esperando respuesta no se repite solo', (t) async {
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      var intentos = 0;
      final r = optimista<void>(
        tarea: () async {
          intentos++;
          throw DioException(
            requestOptions: RequestOptions(path: '/x'),
            type: DioExceptionType.receiveTimeout,
          );
        },
        queFallo: 'No se pudo publicar',
      );
      await avanzar(t, const Duration(milliseconds: 300));
      expect(await r, isFalse);
      expect(intentos, 1, reason: 'pudo haberse guardado: repetir duplicaría');
      expect(find.textContaining('Sin conexión con el servidor'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('varias a la vez: el chulito sale cuando terminan todas', (t) async {
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      optimista<void>(tarea: () => Future<void>.delayed(const Duration(milliseconds: 200)), queFallo: 'x');
      optimista<void>(tarea: () => Future<void>.delayed(const Duration(milliseconds: 800)), queFallo: 'x');
      await avanzar(t, const Duration(milliseconds: 400));
      expect(Sincronia.I.enCurso, 1);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 500));
      expect(Sincronia.I.fase, FaseSincronia.lista);
      await dejarTerminar(t);
    });
  });

  group('Memoria local de las listas', () {
    testWidgets('la segunda vez entrega lo guardado antes de lo nuevo', (t) async {
      await entrarComoAdmin();
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      var version = 1;
      admin.al('GET', '/admin/churches', (_) => [
            {'id': 'c1', 'name': 'Betania v$version', 'city': 'Valledupar'},
          ], demora: const Duration(seconds: 1));

      final vistos = <String>[];
      final primera = Locator.churches.list(enCache: (l) => vistos.add('memoria:${l.first.name}'));
      await avanzar(t, const Duration(milliseconds: 1100));
      final l1 = await primera;
      expect(vistos, isEmpty, reason: 'la primera vez no había nada guardado');
      expect(l1.first.name, 'Betania v1');

      version = 2;
      final segunda = Locator.churches.list(enCache: (l) => vistos.add('memoria:${l.first.name}'));
      await t.pump();
      await t.pump();
      expect(vistos, ['memoria:Betania v1'], reason: 'lo guardado llega antes que el servidor');
      expect(indicadorGirando(), isTrue, reason: 'mientras se actualiza, gira la esquina');
      await avanzar(t, const Duration(milliseconds: 1100));
      expect((await segunda).first.name, 'Betania v2');
      await dejarTerminar(t);
    });

    test('cada cuenta tiene la suya y al cerrar sesión se olvida', () async {
      final c = CacheLocal('prueba');
      c.carpetaRaiz = () async => throw const FileSystemException('x');
      c.abrirAlmacen = (_) async => throw const FileSystemException('x');
      expect(await c.leer('k'), isNull);
      c.guardar('k', [1]);
      expect(await c.leer('k'), isNull, reason: 'sin cuenta no guarda');

      await c.usarCuenta('a');
      c.guardar('k', [1, 2]);
      expect(await c.leer('k'), [1, 2]);
      await c.usarCuenta('b');
      expect(await c.leer('k'), isNull, reason: 'otra cuenta no ve lo de la anterior');
      c.guardar('k', [3]);
      await c.olvidar();
      expect(c.cuenta, isNull);
      expect(await c.leer('k'), isNull);
    });

    test('vaciar borra lo guardado pero sigue guardando para la misma cuenta', () async {
      final c = CacheLocal('prueba2');
      c.carpetaRaiz = () async => throw const FileSystemException('x');
      c.abrirAlmacen = (_) async => throw const FileSystemException('x');
      await c.usarCuenta('a');
      c.guardar('k', 1);
      await c.vaciar();
      expect(c.cuenta, 'a');
      expect(await c.leer('k'), isNull);
      c.guardar('k', 2);
      expect(await c.leer('k'), 2);
    });

    test('la clave no depende del orden de los parámetros', () {
      expect(
        CacheLocal.claveDe('/x', {'b': 2, 'a': 1}),
        CacheLocal.claveDe('/x', {'a': 1, 'b': 2}),
      );
      expect(CacheLocal.claveDe('/x', {'a': null}), 'GET /x?');
    });
  });

  group('Ajustes de la app', () {
    test('se guardan y se leen', () async {
      final a = Ajustes();
      await a.setEnterEnvia(true);
      await a.setVelocidadVoz(1.5);
      await a.setPestanaInicial('mensajes');
      final b = Ajustes();
      await b.load();
      expect(b.enterEnvia, isTrue);
      expect(b.velocidadVoz, 1.5);
      expect(b.pestanaInicial, 'mensajes');
    });

    test('el bloqueo del panel nunca pasa de dos minutos', () async {
      final a = Ajustes();
      await a.setAdminBloqueoTras(600);
      expect(a.adminBloqueoTras, 120);
      final p = await SharedPreferences.getInstance();
      await p.setInt('aienc_aj_admin_tras', 9999);
      await a.load();
      expect(a.adminBloqueoTras, 120);
    });

    test('ahorro de datos: fotos de Cloudinary más livianas, otras iguales', () {
      final a = Ajustes();
      const url = 'https://res.cloudinary.com/demo/image/upload/v1/aienc/foto.jpg';
      expect(a.foto(url), url);
      a.ahorroDatos = true;
      expect(a.foto(url), 'https://res.cloudinary.com/demo/image/upload/w_900,c_limit,q_auto:eco,f_auto/v1/aienc/foto.jpg');
      expect(a.foto('https://otro.sitio/foto.jpg'), 'https://otro.sitio/foto.jpg');
      const conTransformacion = 'https://res.cloudinary.com/demo/image/upload/w_200/v1/x.jpg';
      expect(a.foto(conTransformacion), conTransformacion);
    });

    test('restablecer no apaga el bloqueo', () async {
      final a = Ajustes();
      await a.setBloqueoHermanos(true);
      await a.setNegrita(true);
      await a.restablecer();
      expect(a.negrita, isFalse);
      final b = Ajustes();
      await b.load();
      expect(b.bloqueoHermanos, isTrue);
      expect(b.negrita, isFalse);
    });
  });

  group('Tema', () {
    test('automático sigue al teléfono y se guarda', () async {
      final c = ThemeController();
      var brillo = Brightness.dark;
      c.brilloDelSistema = () => brillo;
      await c.load();
      await c.setMode(ThemeMode.system);
      expect(c.isDark, isTrue);
      expect(GemPalette.current.isDark, isTrue);
      brillo = Brightness.light;
      c.brilloCambio();
      expect(c.isDark, isFalse);
      expect(GemPalette.current.isDark, isFalse);
      final p = await SharedPreferences.getInstance();
      expect(p.getString('aienc_theme'), 'system');
      final d = ThemeController()..brilloDelSistema = () => Brightness.dark;
      await d.load();
      expect(d.automatico, isTrue);
      expect(d.isDark, isTrue);
      await c.setMode(ThemeMode.light);
    });

    test('un color principal propio deja el degradado bien formado', () {
      final c = GemColors.light.personalizado(acento: const Color(0xFF7656AE));
      expect(c.primaryGradientColors, hasLength(3));
      GemPalette.use(c);
      final g = GemPalette.primaryGradient;
      expect(g.colors.length, g.stops!.length);
      // Pintarlo no lanza (antes: ArgumentError por colores y paradas distintos).
      g.createShader(const Rect.fromLTWH(0, 0, 100, 40));
      GemPalette.use(GemColors.light);
    });
  });

  test('una sesión vencida en el panel pide la contraseña', () {
    var avisado = 0;
    final antes = onAdminSessionExpired;
    onAdminSessionExpired = () => avisado++;
    Response r(String path, int code) => Response(requestOptions: RequestOptions(path: path), statusCode: code);
    expect(() => ApiClient.I.ensureOk(r('/admin/churches', 401)), throwsA(isA<ApiException>()));
    expect(avisado, 1);
    expect(() => ApiClient.I.ensureOk(r('/admin/auth/login', 401)), throwsA(isA<ApiException>()));
    expect(() => ApiClient.I.ensureOk(r('/admin/churches', 403)), throwsA(isA<ApiException>()));
    expect(avisado, 1);
    onAdminSessionExpired = antes;
  });
}
