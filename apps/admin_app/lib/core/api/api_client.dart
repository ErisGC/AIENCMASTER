import 'dart:convert';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:path_provider/path_provider.dart';

import '../config/app_config.dart';
import '../security/cookie_crypto.dart';
import '../sync/cache_local.dart';
import '../sync/sincronia.dart';

/// Contenedor mutable del estado de cifrado del cookie jar. Los pre-handlers
/// del FileStorage lo leen en cada lectura/escritura, de modo que la llave se
/// puede fijar DESPUÉS de crear el jar (al desbloquear con PIN) sin recrearlo.
///   - `key != null`         → cookies cifradas AES-256-GCM con esa llave.
///   - `key == null && !sealed` → cookies en claro (sin PIN configurado).
///   - `key == null && sealed`  → store cifrado pero aún BLOQUEADO (hay PIN y
///     todavía no se desbloquea). En este estado NO debemos interpretar los
///     bytes cifrados como texto plano: devolvemos null (ausente) para no
///     corromper el índice del jar. En la práctica no se leen cookies en este
///     estado, pero el flag lo garantiza ante cualquier acceso inesperado.
class _CookieKeyHolder {
  List<int>? key;
  bool sealed = false;
}

/// Wrapper sobre Dio con:
///   - cookie jar persistente en disco (las cookies HttpOnly admin_session
///     y admin_device sobreviven a reinicios de la app).
///   - header Origin obligatorio para pasar AdminOriginGuard.
///   - timeouts razonables y mapping uniforme de errores.
///
/// Una sola instancia singleton se crea en [ApiClient.init] al arrancar.
class ApiClient {
  ApiClient._(this._dio);

  static ApiClient? _instance;
  static ApiClient get I {
    final v = _instance;
    if (v == null) {
      throw StateError('ApiClient.init() no ha sido llamado todavía');
    }
    return v;
  }

  final Dio _dio;
  Dio get dio => _dio;

  static Future<void> init() async {
    if (_instance != null) return;

    final cookiesDir = await _cookieDir();
    final holder = _CookieKeyHolder();

    // Cifrado transparente del cookie jar en reposo. Reutilizamos el
    // FileStorage probado e inyectamos cifrado/descifrado por sus pre-handlers.
    // Con la llave en null (sin PIN) se comporta como texto plano, idéntico al
    // comportamiento anterior.
    final storage = FileStorage(cookiesDir)
      ..writePreHandler = (String value) {
        final key = holder.key;
        if (key == null) return utf8.encode(value);
        return CookieCrypto.encryptString(value, key);
      }
      ..readPreHandler = (bytes) {
        final key = holder.key;
        if (key != null) {
          // Descifrado fallido → null → el jar lo trata como "sin cookie".
          return CookieCrypto.decryptToString(bytes, key);
        }
        // Sin llave y store cifrado-pero-bloqueado: no interpretar como texto
        // plano (serían bytes cifrados → basura → corromperían el índice).
        if (holder.sealed) return null;
        // Sin PIN: cookies en claro.
        return utf8.decode(bytes, allowMalformed: true);
      };

    final jar = PersistCookieJar(ignoreExpires: false, storage: storage);

    final dio = Dio(
      BaseOptions(
        baseUrl: AppConfig.apiBaseUrl,
        connectTimeout: const Duration(seconds: 12),
        // El envío cubre la subida COMPLETA, no la inactividad. Con 20 s, un
        // estudio en audio de 25 MB exigía unos 10 Mbps de subida sostenidos:
        // fuera de una red rápida moría por tiempo agotado y el usuario veía
        // "sin conexión con el servidor", que además era engañoso. Cinco
        // minutos dan margen a una subida móvil normal sin dejar la petición
        // colgada para siempre.
        sendTimeout: const Duration(minutes: 5),
        receiveTimeout: const Duration(seconds: 30),
        headers: <String, dynamic>{
          HttpHeaders.acceptHeader: 'application/json',
          HttpHeaders.contentTypeHeader: 'application/json',
          // Origin que el AdminOriginGuard espera para mutaciones.
          'Origin': AppConfig.mobileOrigin,
          HttpHeaders.userAgentHeader: AppConfig.userAgentTag,
        },
        validateStatus: (s) => s != null && s >= 200 && s < 600,
      ),
    );

    dio.interceptors.add(CookieManager(jar));
    // Las cabeceras base declaran `Content-Type: application/json` para todas
    // las peticiones, y dio no la retira cuando no hay cuerpo. Fastify, al ver
    // ese tipo de contenido sin cuerpo, responde 400 ("Body cannot be empty
    // when content-type is set to 'application/json'"), asi que TODO DELETE y
    // todo POST sin datos (cerrar sesion, eliminar anuncios, directores,
    // estudios, invitaciones o eventos) fallaba con "Datos invalidos". Sin
    // cuerpo, sin tipo de contenido.
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.data == null) {
            options.headers.remove(HttpHeaders.contentTypeHeader);
          }
          handler.next(options);
        },
      ),
    );
    dio.interceptors.add(_ErrorMappingInterceptor());

    _instance = ApiClient._(dio);
    _instance!._jar = jar;
    _instance!._keyHolder = holder;
    _instance!._cookiesDir = cookiesDir;
  }

  late final PersistCookieJar _jar;
  late final _CookieKeyHolder _keyHolder;
  late final String _cookiesDir;

  /// Marca el store como cifrado-pero-bloqueado: hay un PIN configurado y aún
  /// no se ha desbloqueado. Se llama en el arranque (bootstrap) antes de que
  /// cualquier lectura del jar pueda interpretar bytes cifrados como texto
  /// plano. La llave se fija luego con [setCookieKey] al desbloquear.
  void markCookiesSealed() {
    _keyHolder.sealed = true;
  }

  /// Fija la llave de descifrado del cookie jar (al desbloquear con PIN).
  /// Debe llamarse ANTES de la primera petición que use cookies.
  void setCookieKey(List<int> key) {
    _keyHolder.key = key;
    _keyHolder.sealed = false;
  }

  /// Re-cifra en disco todas las cookies existentes de la llave actual a
  /// [newKey] y adopta [newKey]. Se usa al configurar el PIN por primera vez
  /// (de texto plano a cifrado) sin perder la sesión activa.
  ///
  /// Si [newKey] es null se hace el camino inverso: se descifran y se dejan en
  /// texto plano. Eso ocurre al cambiar de PIN a huella (o a sin protección),
  /// donde ya no existe una llave derivada del PIN — sin esto, las cookies
  /// quedarían cifradas con una llave que nadie puede volver a derivar y la
  /// sesión se perdería.
  Future<void> rekeyCookies(List<int>? newKey) async {
    final oldKey = _keyHolder.key; // null = texto plano actual
    final dir = Directory(_cookiesDir);
    if (dir.existsSync()) {
      for (final entity in dir.listSync(recursive: true)) {
        if (entity is! File) continue;
        try {
          final bytes = await entity.readAsBytes();
          if (bytes.isEmpty) continue;
          final String? plain = oldKey == null
              ? utf8.decode(bytes, allowMalformed: true)
              : CookieCrypto.decryptToString(bytes, oldKey);
          if (plain == null) continue; // ilegible: se deja como está
          await entity.writeAsBytes(
            newKey == null
                ? utf8.encode(plain)
                : CookieCrypto.encryptString(plain, newKey),
          );
        } catch (_) {
          // Un archivo problemático no debe abortar el re-cifrado del resto.
        }
      }
    }
    _keyHolder.key = newKey;
    // Tras re-cifrar conocemos el estado real del store, así que levantamos el
    // "sellado" del arranque. Sin esto, al pasar a texto plano las lecturas
    // seguirían devolviendo null y se perdería la sesión.
    _keyHolder.sealed = false;
  }

  /// Borra todas las cookies persistentes (logout local).
  Future<void> clearCookies() async {
    await _jar.deleteAll();
  }

  static Future<String> _cookieDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/aienc_cookies');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.path;
  }

  /// Helper GET tipado.
  ///
  /// Con [enCache], primero entrega lo último que se vio (guardado cifrado en
  /// el teléfono, ver [CacheLocal]) para pintar la pantalla al instante, y
  /// luego devuelve lo nuevo del servidor, que también queda guardado.
  /// Mientras llega lo nuevo se ve el indicador de la esquina.
  Future<T> getJson<T>(
    String path, {
    Map<String, dynamic>? query,
    void Function(T guardado)? enCache,
  }) async {
    if (enCache == null) {
      final res = await _dio.get(path, queryParameters: query);
      ensureOk(res);
      return res.data as T;
    }
    final res = await _conCache(path, query, (v) => enCache(v as T));
    return res as T;
  }

  /// Lectura con memoria local: entrega lo guardado (si hay) y luego trae lo
  /// nuevo. Devuelve el cuerpo crudo de la respuesta.
  Future<Object?> _conCache(
    String path,
    Map<String, dynamic>? query,
    void Function(Object guardado) enCache,
  ) async {
    final cache = CacheLocal.admin;
    final clave = CacheLocal.claveDe(path, query);
    // Se anota de quién es la lectura: si la sesión cambia antes de que
    // llegue la respuesta, no se guarda en la memoria de otra cuenta.
    final turno = cache.turno;
    var mostrado = false;
    try {
      final guardado = await cache.leer(clave);
      if (guardado != null) {
        enCache(guardado);
        mostrado = true;
      }
    } catch (_) {
      // Lo guardado no sirvió (formato viejo): se espera lo del servidor.
    }
    // El estado se revisa DENTRO de lo que sigue la esquina: el cliente no
    // lanza ante 4xx/5xx, y sin esto un rechazo se contaba como éxito.
    final pedido = _dio.get(path, queryParameters: query).then((res) {
      // Ya no existe o ya no se puede ver: lo guardado tampoco debe volver a
      // aparecer al abrir la pantalla.
      if (CacheLocal.yaNoSeMuestra(res.statusCode ?? 0)) {
        cache.borrar(clave, turno: turno);
      }
      ensureOk(res);
      return res;
    });
    final res = mostrado
        ? await Sincronia.I.seguir(pedido, silencioso: true)
        : await pedido;
    cache.guardar(clave, res.data, turno: turno);
    return res.data;
  }

  /// Helper GET para listas, validando el estado.
  ///
  /// Existe porque `getJson` devuelve un tipo único y los servicios de listas
  /// llamaban a `dio.get` directamente, sin validar. Como el cliente no lanza
  /// ante 4xx, el cuerpo del error (que es un objeto, no una lista) no
  /// coincidía con lo esperado y el servicio devolvía la lista vacía: una
  /// sesión caída o un error del servidor se veían en pantalla como "no hay
  /// iglesias" o "no hay informes", sin ningún aviso.
  ///
  /// Con [enCache], como en [getJson]: primero lo último que se vio, luego lo
  /// nuevo.
  Future<List<T>> getList<T>(
    String path,
    T Function(Map<String, dynamic>) fromJson, {
    Map<String, dynamic>? query,
    void Function(List<T> guardado)? enCache,
  }) async {
    List<T> parse(Object? data) {
      if (data is! List) return const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(fromJson)
          .toList(growable: false);
    }

    if (enCache == null) {
      final res = await _dio.get(path, queryParameters: query);
      ensureOk(res);
      return parse(res.data);
    }
    final data = await _conCache(path, query, (v) {
      if (v is List) enCache(parse(v));
    });
    return parse(data);
  }

  /// Helper POST tipado.
  Future<T> postJson<T>(String path, {Object? body}) async {
    final res = await _dio.post(path, data: body);
    ensureOk(res);
    return res.data as T;
  }

  Future<T> patchJson<T>(String path, {Object? body}) async {
    final res = await _dio.patch(path, data: body);
    ensureOk(res);
    return res.data as T;
  }

  Future<T> putJson<T>(String path, {Object? body}) async {
    final res = await _dio.put(path, data: body);
    ensureOk(res);
    return res.data as T;
  }

  Future<T> deleteJson<T>(String path) async {
    final res = await _dio.delete(path);
    ensureOk(res);
    return res.data as T;
  }

  /// DELETE sin cuerpo de respuesta, validando el estado.
  Future<void> deleteVoid(String path) async {
    final res = await _dio.delete(path);
    ensureOk(res);
  }

  /// Lanza si la respuesta no es 2xx.
  ///
  /// Es PÚBLICO a propósito: el cliente está configurado para no lanzar ante
  /// 4xx (`validateStatus` acepta hasta 599), así que quien use `dio`
  /// directamente —por ejemplo para enviar multipart— debe validar el estado a
  /// mano. Sin esto, un rechazo del servidor se veía como éxito y la app
  /// anunciaba "eliminado" o "guardado" sin que hubiera pasado nada.
  void ensureOk(Response res) {
    final code = res.statusCode ?? 0;
    if (code >= 200 && code < 300) return;
    // La sesión venció a mitad del uso. Como el cliente acepta los 4xx sin
    // lanzar, el aviso del interceptor nunca llegaba a dispararse y cada
    // pantalla se quedaba con "Sesión no válida" sin salida: ahora se pide la
    // contraseña (o se vuelve al inicio) como estaba previsto.
    final path = res.requestOptions.path;
    if (code == 401 &&
        path.contains('/admin/') &&
        !path.contains('/admin/auth/')) {
      onAdminSessionExpired?.call();
    }
    throw ApiException.fromResponse(res);
  }
}

/// Excepción tipada que mapea los códigos HTTP a mensajes legibles en
/// español, igual que la web (`apps/web/app/lib/admin-*.ts`).
class ApiException implements Exception {
  final int statusCode;
  final String message;
  final dynamic raw;

  ApiException(this.statusCode, this.message, {this.raw});

  factory ApiException.fromResponse(Response res) {
    final code = res.statusCode ?? 0;
    final body = res.data;

    // No usamos body.message porque el backend NestJS devuelve los mensajes
    // de validación en inglés ("Invalid request origin", "must be a UUID",
    // etc.). El usuario final ve solo el mensaje friendly en español.
    // Si quieres debug, raw queda disponible para logging.
    final friendly = switch (code) {
      400 => 'Datos inválidos.',
      401 => 'Sesión no válida. Inicia sesión de nuevo.',
      403 => 'No tienes permisos para esta acción.',
      404 => 'No encontrado.',
      409 => 'Ya existe o el estado actual no lo permite.',
      413 => 'Archivo demasiado grande.',
      _ when code >= 500 => 'Error del servidor. Intenta más tarde.',
      _ => 'No se pudo completar la solicitud.',
    };
    return ApiException(code, friendly, raw: body);
  }

  /// Para `toString()` mostramos solo el mensaje legible — sin el código
  /// HTTP ni el nombre de la clase, porque este string puede acabar en
  /// banners de error visibles al usuario final.
  @override
  String toString() => message;
}

/// Extrae un mensaje legible para el usuario de cualquier error. Si es
/// `ApiException` devuelve su `message` (ya en español); de lo contrario
/// devuelve un fallback genérico — NO el `e.toString()` crudo, que puede
/// exponer stack traces o mensajes en inglés del Dart SDK.
String userMessageFor(Object e) {
  if (e is ApiException) return e.message;
  return 'No se pudo completar la operación. Intenta de nuevo.';
}

/// Se llama cuando una ruta del panel responde 401: la sesión venció
/// mientras se usaba la app. Locator lo conecta con AuthState, que pide la
/// contraseña (o lleva al inicio) en vez de dejar cada pantalla con el aviso
/// "Sesión no válida" sin salida.
void Function()? onAdminSessionExpired;

class _ErrorMappingInterceptor extends Interceptor {
  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final path = err.requestOptions.path;
    if (err.response?.statusCode == 401 &&
        path.contains('/admin/') &&
        !path.contains('/admin/auth/')) {
      onAdminSessionExpired?.call();
    }
    if (err.response != null) {
      handler.reject(
        DioException(
          requestOptions: err.requestOptions,
          response: err.response,
          type: err.type,
          error: ApiException.fromResponse(err.response!),
        ),
      );
      return;
    }
    handler.reject(
      DioException(
        requestOptions: err.requestOptions,
        error: ApiException(0, 'Sin conexión con el servidor. Revisa tu red.'),
        type: err.type,
      ),
    );
  }
}
