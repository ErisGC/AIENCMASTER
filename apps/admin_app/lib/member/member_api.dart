import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/app_config.dart';
import '../core/sync/cache_local.dart';
import '../core/sync/sincronia.dart';

/// Cliente HTTP del modo feligrés. Va aparte del de administración: no usa
/// cookies sino un token de sesión en el encabezado, y los mensajes de error
/// del servidor (ya en español) se muestran tal cual.
class MemberApi {
  MemberApi._(this._dio);

  static const _kToken = 'aienc_m_token';

  final Dio _dio;
  String? _token;

  /// Se llama cuando el servidor dice que la sesión ya no sirve.
  void Function()? onSessionInvalid;

  static Future<MemberApi> create() async {
    final dio = Dio(
      BaseOptions(
        baseUrl: AppConfig.apiBaseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 60),
        headers: {'User-Agent': AppConfig.userAgentTag},
      ),
    );
    final api = MemberApi._(dio);
    try {
      final prefs = await SharedPreferences.getInstance();
      api._token = prefs.getString(_kToken);
    } catch (_) {
      api._token = null;
    }
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          final t = api._token;
          if (t != null) o.headers['Authorization'] = 'Bearer $t';
          h.next(o);
        },
        onError: (e, h) {
          final r = e.response;
          if (r?.statusCode == 401 &&
              !e.requestOptions.path.startsWith('/m/auth/')) {
            api.onSessionInvalid?.call();
          }
          h.reject(
            DioException(
              requestOptions: e.requestOptions,
              response: r,
              type: e.type,
              error: MemberApiException.from(e),
            ),
          );
        },
      ),
    );
    return api;
  }

  bool get hasToken => _token != null;

  /// Para pruebas: cambiar el adaptador HTTP por uno falso (con demoras).
  @visibleForTesting
  Dio get dio => _dio;

  Future<void> setToken(String? token) async {
    _token = token;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (token == null) {
        await prefs.remove(_kToken);
      } else {
        await prefs.setString(_kToken, token);
      }
    } catch (_) {
      // Si no se puede guardar, la sesión dura mientras la app esté abierta.
    }
  }

  Future<T> _run<T>(Future<Response<dynamic>> Function() f) async {
    try {
      final r = await f();
      return r.data as T;
    } on DioException catch (e) {
      throw e.error is MemberApiException
          ? e.error as MemberApiException
          : MemberApiException.from(e);
    }
  }

  /// Con [enCache], primero entrega lo último que se vio (guardado cifrado en
  /// el teléfono, ver [CacheLocal]) para pintar al instante, y luego devuelve
  /// lo nuevo, que también queda guardado. Mientras llega se ve el indicador
  /// de la esquina.
  Future<T> get<T>(
    String path, {
    Map<String, dynamic>? query,
    void Function(T guardado)? enCache,
  }) async {
    if (enCache == null) return _run(() => _dio.get(path, queryParameters: query));
    final cache = CacheLocal.hermano;
    final clave = CacheLocal.claveDe(path, query);
    // Se anota de quién es la lectura: si alguien sale y otra persona entra
    // antes de que llegue la respuesta, no se guarda en la memoria de esta.
    final turno = cache.turno;
    var mostrado = false;
    try {
      final guardado = await cache.leer(clave);
      if (guardado != null) {
        enCache(guardado as T);
        mostrado = true;
      }
    } catch (_) {
      // Lo guardado no sirvió: se espera lo del servidor.
    }
    final pedido = _run<T>(() => _dio.get(path, queryParameters: query));
    final T r;
    try {
      r = mostrado ? await Sincronia.I.seguir(pedido, silencioso: true) : await pedido;
    } on MemberApiException catch (e) {
      // Ya no existe o ya no se puede ver (una cuenta eliminada, una
      // publicación retirada): lo guardado no debe volver a aparecer.
      if (CacheLocal.yaNoSeMuestra(e.status)) cache.borrar(clave, turno: turno);
      rethrow;
    }
    cache.guardar(clave, r, turno: turno);
    return r;
  }

  Future<T> post<T>(String path, [Object? body]) =>
      _run(() => _dio.post(path, data: body));

  /// Token de la sesión de este teléfono (para revocarlo al salir).
  String? get tokenActual => _token;

  /// POST con un token dado, aunque el de la app ya se haya borrado. Sirve
  /// para cerrar la sesión en el servidor sin hacer esperar a la persona.
  Future<T> postConToken<T>(String path, String token, [Object? body]) => _run(
        () => _dio.post(
          path,
          data: body,
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        ),
      );

  Future<T> put<T>(String path, [Object? body]) =>
      _run(() => _dio.put(path, data: body));

  Future<T> patch<T>(String path, [Object? body]) =>
      _run(() => _dio.patch(path, data: body));

  Future<T> delete<T>(String path, [Object? body]) =>
      _run(() => _dio.delete(path, data: body));

  /// Respuesta en flujo (Server-Sent Events del chat). Sin límite corto de
  /// recepción: el servidor manda un latido cada 25 s.
  Future<Response<ResponseBody>> stream(String path, {CancelToken? cancel}) => _dio.get<ResponseBody>(
        path,
        cancelToken: cancel,
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(minutes: 2),
          headers: {'Accept': 'text/event-stream'},
        ),
      );

  /// Descarga de bytes (archivos cifrados del chat, desde la nube).
  Future<List<int>> bytes(String url) async {
    final r = await Dio().get<List<int>>(url, options: Options(responseType: ResponseType.bytes));
    return r.data ?? const [];
  }

  /// Subida de formulario con archivos (publicaciones con fotos, foto de perfil).
  Future<T> upload<T>(
    String path,
    FormData form, {
    void Function(int, int)? onProgress,
  }) =>
      _run(() => _dio.post(path, data: form, onSendProgress: onProgress));
}

class MemberApiException implements Exception {
  MemberApiException(this.status, this.message, {this.code, this.sinLlegar = false});

  final int status;
  final String message;

  /// Código del servidor (MEMBER_PENDING, MEMBER_SUSPENDED…), si lo hay.
  final String? code;

  /// La petición no alcanzó a llegar al servidor (sin red, o el servidor no
  /// contestó la conexión). Solo en ese caso es seguro repetirla sola.
  final bool sinLlegar;

  static final _ingles = RegExp(
    r'\b(must|should|property|is not|invalid|cannot)\b',
    caseSensitive: false,
  );

  factory MemberApiException.from(DioException e) {
    final r = e.response;
    if (r == null) {
      return MemberApiException(
        0,
        'Sin conexión con el servidor. Revisa tu internet.',
        sinLlegar: e.type == DioExceptionType.connectionError ||
            e.type == DioExceptionType.connectionTimeout,
      );
    }
    final status = r.statusCode ?? 0;
    String? mensaje;
    String? code;
    final data = r.data;
    if (data is Map) {
      code = data['code'] as String?;
      final m = data['message'];
      if (m is String) mensaje = m;
      if (m is List && m.isNotEmpty) mensaje = m.first.toString();
    }
    if (mensaje == null || _ingles.hasMatch(mensaje)) {
      mensaje = switch (status) {
        400 => 'Revisa los datos e intenta de nuevo.',
        401 => 'Tu sesión terminó. Vuelve a entrar.',
        403 => 'No tienes permiso para hacer esto.',
        404 => 'No lo encontramos.',
        413 => 'El archivo es demasiado grande.',
        429 => 'Demasiados intentos. Espera unos minutos.',
        _ when status >= 500 => 'El servidor tuvo un problema. Intenta más tarde.',
        _ => 'No se pudo completar. Intenta de nuevo.',
      };
    }
    return MemberApiException(status, mensaje, code: code);
  }

  @override
  String toString() => message;
}

/// Mensaje legible de cualquier error del modo feligrés.
String mensajeDe(Object e) =>
    e is MemberApiException ? e.message : 'Algo salió mal. Intenta de nuevo.';
