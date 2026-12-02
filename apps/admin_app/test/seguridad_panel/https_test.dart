// S70: la API solo por HTTPS fuera de depuración (Dio no respeta la política
// de tráfico en claro de Android), y el manifiesto de producción no permite
// tráfico en claro.
import 'dart:io';

import 'package:admin_app/core/api/api_client.dart';
import 'package:admin_app/core/config/app_config.dart';
import 'package:admin_app/main.dart' show ConexionInsegura;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';

void main() {
  group('direcciones permitidas para la API', () {
    test('fuera de depuración, solo https', () {
      expect(
        AppConfig.urlApiPermitida('https://api.aienc.org', depuracion: false),
        isTrue,
      );
      expect(
        AppConfig.urlApiPermitida('http://api.aienc.org', depuracion: false),
        isFalse,
      );
      expect(
        AppConfig.urlApiPermitida('http://10.0.2.2:3001', depuracion: false),
        isFalse,
        reason:
            'una versión de producción compilada sin la URL real no sale en claro',
      );
      expect(
        AppConfig.urlApiPermitida('HTTP://localhost:3001', depuracion: false),
        isFalse,
      );
    });

    test(
      'en depuración, http solo hacia la API local del equipo o del emulador',
      () {
        expect(
          AppConfig.urlApiPermitida('http://10.0.2.2:3001', depuracion: true),
          isTrue,
        );
        expect(
          AppConfig.urlApiPermitida('http://localhost:3001', depuracion: true),
          isTrue,
        );
        expect(
          AppConfig.urlApiPermitida('http://127.0.0.1:3001', depuracion: true),
          isTrue,
        );
        expect(
          AppConfig.urlApiPermitida(
            'http://192.168.1.20:3001',
            depuracion: true,
          ),
          isFalse,
        );
        expect(
          AppConfig.urlApiPermitida('http://api.aienc.org', depuracion: true),
          isFalse,
        );
      },
    );

    test('lo que no es una dirección no se acepta', () {
      expect(AppConfig.urlApiPermitida('', depuracion: true), isFalse);
      expect(
        AppConfig.urlApiPermitida('ftp://api.aienc.org', depuracion: true),
        isFalse,
      );
      expect(
        AppConfig.urlApiPermitida('api.aienc.org', depuracion: false),
        isFalse,
      );
    });
  });

  group('cliente de la API', () {
    final admin = ServidorFalso();
    setUpAll(() => prepararApp(admin: admin));
    setUp(admin.limpiar);

    test('una petición que no va por https no sale', () async {
      Object? error;
      try {
        await ApiClient.I.dio.get<dynamic>(
          'http://api.aienc.org/admin/auth/session',
        );
      } on DioException catch (e) {
        error = e.error;
      }
      expect(error, isA<ApiException>());
      expect((error as ApiException).message, conexionInseguraBloqueada);
      expect(
        admin.pedidos,
        isEmpty,
        reason: 'ni siquiera llegó al adaptador de red',
      );
    });

    test('https sí sale', () async {
      final r = await ApiClient.I.dio.get<dynamic>(
        'https://api.aienc.org/admin/auth/session',
      );
      expect(
        r.statusCode,
        404,
        reason:
            'el servidor de prueba no tiene esa ruta, pero la petición salió',
      );
      expect(admin.pedidos, hasLength(1));
    });
  });

  testWidgets('una compilación sin https muestra el aviso en vez de abrir', (
    t,
  ) async {
    await t.pumpWidget(const ConexionInsegura());
    expect(
      find.textContaining('no usa una conexión segura (HTTPS)'),
      findsOneWidget,
    );
  });

  group('Android', () {
    test(
      'producción: sin tráfico en claro y con la política de red propia',
      () {
        final m = File(
          'android/app/src/main/AndroidManifest.xml',
        ).readAsStringSync();
        expect(m, contains('android:usesCleartextTraffic="false"'));
        expect(
          m,
          contains(
            'android:networkSecurityConfig="@xml/network_security_config"',
          ),
        );
        final x = File(
          'android/app/src/main/res/xml/network_security_config.xml',
        ).readAsStringSync();
        expect(x, contains('cleartextTrafficPermitted="false"'));
        expect(x, isNot(contains('cleartextTrafficPermitted="true"')));
        expect(
          x,
          isNot(contains('src="user"')),
          reason: 'no confía en certificados instalados por el usuario',
        );
      },
    );

    test('depuración: en claro solo hacia la API local', () {
      final x = File(
        'android/app/src/debug/res/xml/network_security_config.xml',
      ).readAsStringSync();
      final dominios = RegExp(
        r'<domain[^>]*>([^<]+)</domain>',
      ).allMatches(x).map((m) => m.group(1)).toSet();
      expect(dominios, {'localhost', '127.0.0.1', '10.0.2.2'});
    });
  });
}
