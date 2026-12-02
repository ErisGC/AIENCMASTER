// Llave del dispositivo que da la API (cookie aienc_admin_dk_*): sobrevive al
// cierre de sesión, cifrada en reposo como las demás; y un 409
// DEVICE_KEY_REQUIRED en el ingreso se trata como "identidad nueva".
import 'dart:convert';
import 'dart:io';

import 'package:admin_app/core/api/api_client.dart';
import 'package:admin_app/core/config/app_config.dart';
import 'package:admin_app/core/models/domain.dart';
import 'package:admin_app/core/security/cookie_crypto.dart';
import 'package:admin_app/core/security/llave_dispositivo.dart';
import 'package:admin_app/core/services/auth_service.dart';
import 'package:admin_app/core/services/local_auth_service.dart';
import 'package:admin_app/core/state/auth_state.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../soporte/arnes.dart';
import 'apoyo.dart';

const _llaveApi = 'aienc_admin_dk_0123456789abcdef';
const _valorLlave = 'valor-de-la-llave-del-dispositivo';

void main() {
  final admin = ServidorFalso();
  setUpAll(() => prepararApp(admin: admin));

  final api = Uri.parse(AppConfig.apiBaseUrl).resolve('/admin/auth/login');
  final llave = List<int>.generate(32, (i) => 200 - i);

  setUp(() async {
    admin.limpiar();
    SharedPreferences.setMockInitialValues({});
    ApiClient.I.setCookieKey(llave);
    await ApiClient.I.jarParaPruebas.deleteAll();
  });

  Future<void> guardar({int? maxAge}) =>
      ApiClient.I.jarParaPruebas.saveFromResponse(api, [
        Cookie('aienc_admin_session', 'sesion')
          ..httpOnly = true
          ..expires = DateTime.now().add(const Duration(days: 30)),
        Cookie('aienc_admin_device', 'confianza')
          ..httpOnly = true
          ..expires = DateTime.now().add(const Duration(days: 30)),
        Cookie(_llaveApi, _valorLlave)
          ..httpOnly = true
          ..path = '/'
          ..maxAge = maxAge
          ..expires = maxAge == null
              ? DateTime.now().add(const Duration(days: 365))
              : null,
      ]);

  /// Lo que quedó en disco, leído con [conLlave] como al arrancar la app.
  Future<Map<String, Cookie>> enDisco(List<int> conLlave) async {
    final st = FileStorage(ApiClient.I.carpetaCookies)
      ..readPreHandler = ((b) => CookieCrypto.decryptToString(b, conLlave))
      ..writePreHandler = ((v) => CookieCrypto.encryptString(v, conLlave));
    final jar = PersistCookieJar(ignoreExpires: false, storage: st);
    return {for (final c in await jar.loadForRequest(api)) c.name: c};
  }

  bool algoEnClaro(String texto) => Directory(ApiClient.I.carpetaCookies)
      .listSync(recursive: true)
      .whereType<File>()
      .any(
        (f) => utf8
            .decode(f.readAsBytesSync(), allowMalformed: true)
            .contains(texto),
      );

  group('al borrar las cookies', () {
    test(
      'se borra la sesión y se conserva la llave del dispositivo, cifrada',
      () async {
        await guardar();
        await ApiClient.I.clearCookies();
        final enMemoria = await ApiClient.I.jarParaPruebas.loadForRequest(api);
        expect(enMemoria.map((c) => c.name), [_llaveApi]);
        final disco = await enDisco(llave);
        expect(disco.keys, [_llaveApi]);
        expect(disco[_llaveApi]!.value, _valorLlave);
        expect(disco[_llaveApi]!.httpOnly, isTrue);
        expect(
          algoEnClaro(_valorLlave),
          isFalse,
          reason: 'sigue cifrada en reposo',
        );
      },
    );

    test('Max-Age no se alarga al volver a guardarla', () async {
      await guardar(maxAge: 3600);
      await ApiClient.I.clearCookies();
      final c = (await enDisco(llave))[_llaveApi]!;
      expect(c.maxAge, isNull);
      final vence = c.expires!;
      expect(
        vence.isAfter(DateTime.now().add(const Duration(minutes: 55))),
        isTrue,
      );
      expect(
        vence.isBefore(DateTime.now().add(const Duration(minutes: 61))),
        isTrue,
      );
    });

    test('sin cookies no pasa nada', () async {
      await ApiClient.I.clearCookies();
      expect(await ApiClient.I.jarParaPruebas.loadForRequest(api), isEmpty);
    });
  });

  group('al cerrar sesión', () {
    late AlmacenEnMemoria almacen;
    late LocalAuthService local;
    late AuthState estado;

    setUp(() {
      almacen = AlmacenEnMemoria();
      local = LocalAuthService(
        derivarPin: derivarRapido,
        llave: LlaveDispositivo(almacen: almacen),
      );
      estado = AuthState(auth: AuthFalsa(), localAuth: local);
    });

    test(
      'con PIN: la llave del dispositivo pasa a la llave del teléfono y sigue ahí',
      () async {
        await local.setLockMode(LockMode.none);
        await estado.bootstrap();
        await estado.cambiarProteccion(LockMode.pin, pin: '864213');
        await guardar();
        await estado.signOut();

        final kd = (await LlaveDispositivo(almacen: almacen).obtener())!;
        expect(ApiClient.I.llaveCookies, kd);
        final disco = await enDisco(kd);
        expect(disco.keys, [
          _llaveApi,
        ], reason: 'la sesión se fue; la llave del dispositivo no');
        expect(algoEnClaro(_valorLlave), isFalse);
      },
    );

    test(
      'cuando la sesión vence con PIN (se pide la contraseña), también se conserva',
      () async {
        final auth = AuthFalsa();
        final conPin = AuthState(auth: auth, localAuth: local);
        await local.setLockMode(LockMode.none);
        await local.setLastUser('pastor');
        await conPin.bootstrap();
        await conPin.cambiarProteccion(LockMode.pin, pin: '864213');
        await guardar();
        // Arranque con PIN y la sesión ya vencida en el servidor.
        await conPin.bootstrap();
        auth.respuesta = SessionResponse(
          status: 'UNAUTHENTICATED',
          account: null,
        );
        expect(await local.verifyPin('864213'), isTrue);
        expect(await conPin.unlock(pin: '864213'), UnlockOutcome.sessionEnded);
        expect(conPin.phase, AuthPhase.needsPassword);
        final llavePin = (await local.deriveCookieKey('864213'))!;
        expect((await enDisco(llavePin)).keys, [_llaveApi]);
      },
    );
  });

  group('ingreso con 409 DEVICE_KEY_REQUIRED', () {
    test('se reconoce por el código, aunque el texto cambie', () {
      expect(
        AuthService.pideIdentidadNueva(
          ApiException(
            409,
            'x',
            raw: {'code': 'DEVICE_KEY_REQUIRED', 'message': 'Otro texto'},
          ),
        ),
        isTrue,
      );
      expect(
        AuthService.pideIdentidadNueva(
          ApiException(
            409,
            'x',
            raw: {'message': 'Este teléfono está vinculado a otra cuenta'},
          ),
        ),
        isTrue,
      );
      expect(
        AuthService.pideIdentidadNueva(
          ApiException(409, 'x', raw: {'code': 'OTRO', 'message': 'Ya existe'}),
        ),
        isFalse,
      );
      expect(
        AuthService.pideIdentidadNueva(
          ApiException(403, 'x', raw: {'code': 'DEVICE_KEY_REQUIRED'}),
        ),
        isFalse,
      );
    });

    test(
      'el ingreso pide una identidad nueva y sigue por la aprobación normal',
      () async {
        admin.al(
          'POST',
          '/admin/auth/login',
          (_) => {'status': 'PENDING', 'account': null},
        );
        admin.al(
          'POST',
          '/admin/auth/login',
          (_) => {
            'statusCode': 409,
            'message': 'Necesita una aprobación nueva',
            'code': 'DEVICE_KEY_REQUIRED',
          },
          status: 409,
          veces: 1,
        );
        final s = await Locator.auth.login(
          username: 'pastor',
          password: 'clave-de-prueba-1',
        );
        expect(s.status, 'PENDING');
        final pedidos = admin.de('POST', '/admin/auth/login');
        expect(pedidos, hasLength(2));
        final primero = (pedidos[0].data as Map)['deviceId'];
        final segundo = (pedidos[1].data as Map)['deviceId'];
        expect(
          segundo,
          isNot(primero),
          reason: 'se presentó con una identidad nueva',
        );
      },
    );

    test('otro 409 no se reintenta', () async {
      admin.al(
        'POST',
        '/admin/auth/login',
        (_) => {'statusCode': 409, 'message': 'Ya existe', 'code': 'OTRO'},
        status: 409,
      );
      await expectLater(
        Locator.auth.login(username: 'pastor', password: 'clave-de-prueba-1'),
        throwsA(isA<ApiException>()),
      );
      expect(admin.de('POST', '/admin/auth/login'), hasLength(1));
    });
  });
}
