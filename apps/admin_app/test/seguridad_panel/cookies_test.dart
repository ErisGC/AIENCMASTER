// S20: las cookies de la sesión de administración quedan cifradas en reposo
// en todos los modos, con una llave que no está junto a los archivos.
import 'dart:convert';
import 'dart:io';

import 'package:admin_app/core/api/api_client.dart';
import 'package:admin_app/core/security/cookie_crypto.dart';
import 'package:admin_app/core/security/llave_dispositivo.dart';
import 'package:admin_app/core/services/local_auth_service.dart';
import 'package:admin_app/core/state/auth_state.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../soporte/arnes.dart';
import 'apoyo.dart';

final _api = Uri.parse('https://api.aienc.org/admin/auth/session');
const _secreto = 'secreto-de-la-sesion-del-pastor';

void main() {
  final admin = ServidorFalso();
  setUpAll(() => prepararApp(admin: admin));

  late AlmacenEnMemoria almacen;
  late LocalAuthService local;
  late AuthFalsa auth;
  late AuthState estado;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    almacen = AlmacenEnMemoria();
    local = LocalAuthService(
      derivarPin: derivarRapido,
      llave: LlaveDispositivo(almacen: almacen),
    );
    auth = AuthFalsa();
    estado = AuthState(auth: auth, localAuth: local);
    ApiClient.I.setCookieKey(null);
    await ApiClient.I.jarParaPruebas.deleteAll();
  });

  Future<void> guardarSesion() =>
      ApiClient.I.jarParaPruebas.saveFromResponse(_api, [
        Cookie('aienc_admin_session', _secreto)
          ..httpOnly = true
          ..expires = DateTime.now().add(const Duration(days: 30)),
      ]);

  List<List<int>> archivos() => Directory(ApiClient.I.carpetaCookies)
      .listSync(recursive: true)
      .whereType<File>()
      .map((f) => f.readAsBytesSync())
      .where((b) => b.isNotEmpty)
      .toList();

  bool algunoEnClaro() => archivos().any(
    (b) => utf8.decode(b, allowMalformed: true).contains(_secreto),
  );

  /// Lee el jar desde el disco con [llave], como haría la app al arrancar.
  Future<List<Cookie>> leerDelDisco(List<int> llave) {
    final st = FileStorage(ApiClient.I.carpetaCookies)
      ..readPreHandler = ((b) => CookieCrypto.decryptToString(b, llave))
      ..writePreHandler = ((v) => CookieCrypto.encryptString(v, llave));
    return PersistCookieJar(
      ignoreExpires: false,
      storage: st,
    ).loadForRequest(_api);
  }

  Future<List<int>> llaveDelTelefono() async =>
      (await LlaveDispositivo(almacen: almacen).obtener())!;

  group('llave del teléfono', () {
    test(
      'se crea una vez y se reutiliza; si el almacén falla no se inventa ni se pisa',
      () async {
        final a = await LlaveDispositivo(almacen: almacen).obtener();
        expect(a, hasLength(32));
        expect(await LlaveDispositivo(almacen: almacen).obtener(), a);
        almacen.falla = true;
        expect(await LlaveDispositivo(almacen: almacen).obtener(), isNull);
        almacen.falla = false;
        expect(almacen.valores[LlaveDispositivo.clave], base64Encode(a!));
      },
    );
  });

  group('modos sin PIN', () {
    test(
      'huella: las cookies en claro de la versión anterior pasan a la llave del teléfono sin cerrar la sesión',
      () async {
        await local.setLockMode(LockMode.bio);
        await local.setLastUser('pastor');
        await guardarSesion();
        expect(
          algunoEnClaro(),
          isTrue,
          reason: 'así quedaban antes en modo huella',
        );

        await estado.bootstrap();
        expect(estado.phase, AuthPhase.locked);
        final kd = await llaveDelTelefono();
        expect(ApiClient.I.llaveCookies, kd);
        expect(
          algunoEnClaro(),
          isFalse,
          reason: 'ya nada queda en claro en el disco',
        );
        final leidas = await leerDelDisco(kd);
        expect(
          leidas.map((c) => c.value),
          contains(_secreto),
          reason: 'la sesión sigue: no hay que volver a entrar',
        );
        expect(await local.formatoCookies(), FormatoCookies.dispositivo);
      },
    );

    test(
      'sin protección: también quedan cifradas con la llave del teléfono',
      () async {
        await local.setLockMode(LockMode.none);
        await guardarSesion();
        await estado.bootstrap();
        expect(estado.phase, AuthPhase.authenticated);
        expect(algunoEnClaro(), isFalse);
        expect(
          (await leerDelDisco(await llaveDelTelefono())).map((c) => c.value),
          contains(_secreto),
        );
      },
    );

    test(
      'sin almacén seguro la app sigue como antes (no cierra la sesión)',
      () async {
        almacen.falla = true;
        await local.setLockMode(LockMode.none);
        await guardarSesion();
        await estado.bootstrap();
        expect(estado.phase, AuthPhase.authenticated);
        expect(ApiClient.I.llaveCookies, isNull);
        expect(await local.formatoCookies(), FormatoCookies.plano);
      },
    );
  });

  group('PIN', () {
    test(
      'PIN del formato anterior: al desbloquear pasa a Argon2id + llave del teléfono sin cerrar la sesión',
      () async {
        // Estado de una instalación anterior: verificador SHA-256 iterado, cookies
        // con la llave derivada solo del PIN y sin formato anotado.
        final anterior = LocalAuthService(
          derivarPin: derivarRapido,
          llave: LlaveDispositivo(almacen: AlmacenEnMemoria()..falla = true),
        );
        await anterior.setPin('482915');
        await anterior.setLockMode(LockMode.pin);
        await anterior.setLastUser('pastor');
        final p = await SharedPreferences.getInstance();
        await p.remove('cookie_jar_formato');
        final llaveVieja = (await anterior.deriveCookieKey('482915'))!;
        ApiClient.I.setCookieKey(llaveVieja);
        await guardarSesion();
        expect(await local.pinActualizado(), isFalse);

        await estado.bootstrap();
        expect(estado.phase, AuthPhase.locked);
        expect(
          ApiClient.I.cookiesSelladas,
          isTrue,
          reason: 'sin el PIN no se leen',
        );
        expect(await local.verifyPin('482915'), isTrue);
        expect(await estado.unlock(pin: '482915'), UnlockOutcome.authenticated);

        expect(await local.pinActualizado(), isTrue);
        expect(p.getString('local_pin_hash'), startsWith('v2:'));
        expect(await local.formatoCookies(), FormatoCookies.pin);
        final llaveNueva = (await local.deriveCookieKey('482915'))!;
        expect(llaveNueva, isNot(llaveVieja));
        expect(
          (await leerDelDisco(llaveNueva)).map((c) => c.value),
          contains(_secreto),
        );
        expect(
          archivos().every(
            (b) => CookieCrypto.decryptToString(b, llaveVieja) == null,
          ),
          isTrue,
          reason: 'la llave vieja (derivable solo con el PIN) ya no abre nada',
        );
        expect(await local.verifyPin('000000'), isFalse);
        expect(await local.verifyPin('482915'), isTrue);
      },
    );

    test(
      'el verificador y la llave del PIN no sirven fuera del teléfono: hace falta su llave',
      () async {
        await local.setPin('135790');
        final p = await SharedPreferences.getInstance();
        expect(p.getString('local_pin_hash'), startsWith('v2:'));
        // Mismos archivos de la app (preferencias), otro teléfono (otra llave).
        final copia = LocalAuthService(
          derivarPin: derivarRapido,
          llave: LlaveDispositivo(almacen: AlmacenEnMemoria()),
        );
        expect(
          await copia.deriveCookieKey('135790'),
          isNot(await local.deriveCookieKey('135790')),
        );
        expect(await copia.verifyPin('135790'), isFalse);
        expect(await local.verifyPin('135790'), isTrue);
      },
    );

    test(
      'el PIN pasa por Argon2id con los parámetros mínimos de OWASP',
      () async {
        expect(LocalAuthService.argon2Memoria, greaterThanOrEqualTo(19456));
        expect(LocalAuthService.argon2Pasadas, greaterThanOrEqualTo(2));
        expect(
          LocalAuthService.derivarPinPredeterminado,
          LocalAuthService.argon2id,
        );
        final sal = List<int>.generate(16, (i) => i * 7);
        final a = await LocalAuthService.argon2id('123456', sal);
        final b = await LocalAuthService.argon2id('123456', sal);
        final c = await LocalAuthService.argon2id('123457', sal);
        expect(a, hasLength(32));
        expect(a, b);
        expect(a, isNot(c));
      },
    );
  });

  group('cambiar la protección', () {
    test(
      'de huella a PIN y a sin protección: las cookies cambian de llave y la sesión sigue',
      () async {
        await local.setLockMode(LockMode.bio);
        await local.setLastUser('pastor');
        await guardarSesion();
        await estado.bootstrap();
        expect(await estado.unlock(), UnlockOutcome.authenticated);

        await estado.cambiarProteccion(LockMode.pin, pin: '246810');
        final llavePin = (await local.deriveCookieKey('246810'))!;
        expect(ApiClient.I.llaveCookies, llavePin);
        expect(await local.formatoCookies(), FormatoCookies.pin);
        expect(
          (await leerDelDisco(llavePin)).map((c) => c.value),
          contains(_secreto),
        );

        await estado.cambiarProteccion(LockMode.none);
        final kd = await llaveDelTelefono();
        expect(ApiClient.I.llaveCookies, kd);
        expect(await local.hasPin(), isFalse);
        expect(await local.formatoCookies(), FormatoCookies.dispositivo);
        expect(
          (await leerDelDisco(kd)).map((c) => c.value),
          contains(_secreto),
        );
        expect(algunoEnClaro(), isFalse);
      },
    );

    test(
      'al cerrar sesión, quien entre después usa la llave del teléfono (no la del PIN anterior)',
      () async {
        await local.setLockMode(LockMode.none);
        await estado.bootstrap();
        await estado.cambiarProteccion(LockMode.pin, pin: '975310');
        await estado.signOut();
        expect(ApiClient.I.llaveCookies, await llaveDelTelefono());
        expect(await local.formatoCookies(), FormatoCookies.dispositivo);
        expect(
          archivos().where(
            (b) => utf8.decode(b, allowMalformed: true).contains(_secreto),
          ),
          isEmpty,
        );
      },
    );
  });

  test(
    'las copias de seguridad y el paso a otro teléfono excluyen los archivos de la app',
    () {
      final xml = File(
        'android/app/src/main/res/xml/data_extraction_rules.xml',
      ).readAsStringSync();
      for (final seccion in ['cloud-backup', 'device-transfer']) {
        final m = RegExp('<$seccion>([\\s\\S]*?)</$seccion>').firstMatch(xml);
        expect(m, isNotNull, reason: seccion);
        expect(m!.group(1), contains('domain="file"'), reason: seccion);
        expect(m.group(1), contains('domain="sharedpref"'), reason: seccion);
      }
    },
  );
}
