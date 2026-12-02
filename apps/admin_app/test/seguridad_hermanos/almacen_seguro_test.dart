// Secretos del modo hermano en el teléfono (S60, S61): el token de la
// sesión, la cuenta guardada y la clave maestra del chat van al almacén
// seguro del sistema y nunca quedan en las preferencias (texto plano). Si el
// almacén no responde, viven solo en memoria.
import 'dart:convert';
import 'dart:typed_data';

import 'package:admin_app/member/chat/almacen_seguro.dart';
import 'package:admin_app/member/chat/chat_storage.dart';
import 'package:admin_app/member/member_api.dart';
import 'package:admin_app/member/member_session.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../hermanos_perfil/datos.dart';

/// Almacén seguro que no responde (Keystore dañado, por ejemplo).
class _Roto extends Fake implements FlutterSecureStorage {
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      throw Exception('Keystore no disponible');

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      throw Exception('Keystore no disponible');

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      throw Exception('Keystore no disponible');
}

/// Servidor mínimo: GET /m/me devuelve la cuenta de prueba.
class _Servidor implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? cuerpo, Future<void>? cancelar) async {
    if (o.path == '/m/me') {
      return ResponseBody.fromString(jsonEncode(yoDePrueba(nombre: 'Del servidor')), 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });
    }
    return ResponseBody.fromString('{}', 404, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, String> seguro;

  setUp(() {
    seguro = <String, String>{};
    FlutterSecureStorage.setMockInitialValues(seguro);
    AlmacenSeguro.instancia = const FlutterSecureStorage();
    ChatStorage.reiniciarClave();
  });

  Future<SharedPreferences> prefs() => SharedPreferences.getInstance();

  group('S60: token de la sesión', () {
    test('el token de una versión anterior pasa una vez al almacén seguro y sale de las preferencias', () async {
      SharedPreferences.setMockInitialValues({'aienc_m_token': 'token-viejo'});
      final api = await MemberApi.create();
      expect(api.tokenActual, 'token-viejo');
      expect(seguro['aienc_m_token'], 'token-viejo');
      expect((await prefs()).getString('aienc_m_token'), isNull);

      await api.setToken('token-nuevo');
      expect(seguro['aienc_m_token'], 'token-nuevo');
      expect((await prefs()).getString('aienc_m_token'), isNull);

      // La próxima apertura lo lee del almacén seguro.
      final otra = await MemberApi.create();
      expect(otra.tokenActual, 'token-nuevo');

      await api.setToken(null);
      expect(seguro.containsKey('aienc_m_token'), isFalse);
    });

    test('sin almacén seguro el token vive solo en memoria y nunca va a las preferencias', () async {
      SharedPreferences.setMockInitialValues({'aienc_m_token': 'token-viejo'});
      AlmacenSeguro.instancia = _Roto();
      final api = await MemberApi.create();
      expect(api.tokenActual, 'token-viejo', reason: 'la sesión sigue mientras la app esté abierta');
      expect(api.tokenSoloEnMemoria, isTrue);
      expect((await prefs()).getString('aienc_m_token'), isNull);

      await api.setToken('token-nuevo');
      expect(api.tokenActual, 'token-nuevo');
      expect((await prefs()).getString('aienc_m_token'), isNull);
      expect((await prefs()).getKeys(), isNot(contains('aienc_m_token')));
    });
  });

  group('S60: cuenta guardada', () {
    test('se guarda en el almacén seguro, no en las preferencias, y se borra al salir', () async {
      SharedPreferences.setMockInitialValues({});
      final api = await MemberApi.create();
      final sesion = MemberSession(api)..fijarParaPrueba(yoDePrueba());
      sesion.cambiarLocal({'displayName': 'Ana María'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(jsonDecode(seguro['aienc_m_yo']!)['displayName'], 'Ana María');
      expect((await prefs()).getString('aienc_m_yo'), isNull);

      await sesion.logout();
      expect(seguro.containsKey('aienc_m_yo'), isFalse);
      sesion.dispose();
    });

    test('la de una versión anterior pasa al almacén seguro al abrir', () async {
      SharedPreferences.setMockInitialValues({'aienc_m_yo': jsonEncode(yoDePrueba(nombre: 'Guardada'))});
      seguro['aienc_m_token'] = 'token';
      final api = await MemberApi.create();
      api.dio.httpClientAdapter = _Servidor();
      final sesion = MemberSession(api);
      await sesion.bootstrap();
      expect(sesion.yo!.displayName, 'Guardada', reason: 'abre con lo guardado');
      expect((await prefs()).getString('aienc_m_yo'), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(jsonDecode(seguro['aienc_m_yo']!)['displayName'], 'Del servidor');
      sesion.pararSondeo();
      sesion.dispose();
    });
  });

  group('S61: clave maestra del chat', () {
    test('sin almacén seguro la clave queda solo en memoria y la de las preferencias se borra', () async {
      SharedPreferences.setMockInitialValues({'aienc_chat_clave': base64Encode(List.filled(32, 7))});
      AlmacenSeguro.instancia = _Roto();
      final clave = await ChatStorage.claveMaestraParaPruebas();
      expect(clave, hasLength(32));
      expect(ChatStorage.claveVolatil, isTrue, reason: 'la pantalla avisa que no quedará guardado');
      expect((await prefs()).getString('aienc_chat_clave'), isNull, reason: 'nunca en texto plano');
      expect(await ChatStorage.claveMaestraParaPruebas(), clave, reason: 'la misma durante toda la sesión');
    });

    test('sin almacén seguro y sin clave vieja, tampoco se escribe nada en las preferencias', () async {
      SharedPreferences.setMockInitialValues({});
      AlmacenSeguro.instancia = _Roto();
      await ChatStorage.claveMaestraParaPruebas();
      expect((await prefs()).getKeys(), isEmpty);
    });

    test('una clave que quedó en las preferencias pasa al almacén seguro', () async {
      final vieja = base64Encode(List.filled(32, 9));
      SharedPreferences.setMockInitialValues({'aienc_chat_clave': vieja});
      final clave = await ChatStorage.claveMaestraParaPruebas();
      expect(base64Encode(clave), vieja, reason: 'lo ya cifrado se sigue leyendo');
      expect(seguro['aienc_chat_clave'], vieja);
      expect((await prefs()).getString('aienc_chat_clave'), isNull);
      expect(ChatStorage.claveVolatil, isFalse);
    });

    test('el chat y las listas piden la clave a la vez y reciben la misma', () async {
      SharedPreferences.setMockInitialValues({});
      final r = await Future.wait([
        ChatStorage.claveMaestraParaPruebas(),
        ChatStorage.claveMaestraParaPruebas(),
        ChatStorage.claveMaestraParaPruebas(),
      ]);
      expect(r[1], r[0]);
      expect(r[2], r[0]);
      expect(seguro['aienc_chat_clave'], base64Encode(r[0]));
    });
  });
}
