import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/app_config.dart';
import '../core/sync/cache_local.dart';
import '../core/sync/sincronia.dart';
import 'chat/almacen_seguro.dart';

/// Cliente HTTP del modo feligrés. Va aparte del de administración: no usa
/// cookies sino un token de sesión en el encabezado, y los mensajes de error
/// del servidor (ya en español) se muestran tal cual.
///
/// El token se guarda en el almacén seguro del sistema ([AlmacenSeguro]).
/// Si el teléfono no lo permite, vale solo mientras la app esté abierta:
/// nunca se escribe en las preferencias, que quedan en texto plano.
class MemberApi {
  MemberApi._(this._dio);

  static const _kToken = 'aienc_m_token';

  /// Lo más que puede pesar un adjunto cifrado del chat al bajarlo. El
  /// servidor acepta hasta 25 MB; se deja un poco de margen.
  static const maxArchivo = 26 * 1024 * 1024;

  /// Nube de los adjuntos cifrados. Con --dart-define=AIENC_CLOUDINARY_CLOUD
  /// se fija además la cuenta exacta.
  static const _hostArchivos = 'res.cloudinary.com';
  static const _nubeFija = String.fromEnvironment('AIENC_CLOUDINARY_CLOUD');
  static final _segmentoNube = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
  static final _segmentoVersion = RegExp(r'^v\d{1,20}$');

  /// Firma de una URL de Cloudinary con entrega `authenticated` (s--xxxx--).
  static final _segmentoFirma = RegExp(r'^s--[A-Za-z0-9_-]{8,64}--$');
  static final _segmentoArchivo = RegExp(r'^[A-Za-z0-9_.-]{1,200}$');

  final Dio _dio;
  String? _token;

  /// El token no se pudo guardar en el almacén seguro: dura lo que dure la
  /// app abierta.
  bool tokenSoloEnMemoria = false;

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
    await api._cargarToken();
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

  /// Lee el token guardado. Las versiones anteriores lo dejaban en las
  /// preferencias: se pasa una sola vez al almacén seguro y se borra de ahí.
  Future<void> _cargarToken() async {
    String? seguro;
    var leido = false;
    try {
      seguro = await AlmacenSeguro.I.read(key: _kToken);
      leido = true;
    } catch (_) {
      tokenSoloEnMemoria = true;
    }
    String? viejo;
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      viejo = prefs.getString(_kToken);
    } catch (_) {}
    _token = seguro ?? viejo;
    if (viejo == null) return;
    if (leido && seguro == null) {
      try {
        await AlmacenSeguro.I.write(key: _kToken, value: viejo);
      } catch (_) {
        tokenSoloEnMemoria = true;
      }
    }
    // Aunque el almacén seguro falle, en las preferencias no se deja.
    try {
      await prefs?.remove(_kToken);
    } catch (_) {}
  }

  Future<void> setToken(String? token) async {
    _token = token;
    try {
      if (token == null) {
        await AlmacenSeguro.I.delete(key: _kToken);
      } else {
        await AlmacenSeguro.I.write(key: _kToken, value: token);
      }
      tokenSoloEnMemoria = false;
    } catch (_) {
      // Si no se puede guardar, la sesión dura mientras la app esté abierta.
      tokenSoloEnMemoria = token != null;
    }
    // Por si quedó uno de una versión anterior.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kToken);
    } catch (_) {}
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

  /// ¿[url] es de un adjunto cifrado del chat en la nube de la AIENC? Solo
  /// https, solo el host de Cloudinary y solo la carpeta `chat-cifrado`:
  /// `https://res.cloudinary.com/NUBE/raw/authenticated/s--FIRMA--/v1/chat-cifrado/ID`
  /// (como las firma hoy el servidor) o la forma anterior con `upload`.
  /// La dirección viene dentro de un mensaje que escribió otra persona, así
  /// que no se confía en ella: sin esto, un mensaje podría hacer que el
  /// teléfono pidiera cualquier dirección (rastrear a quien lo abre, tocar la
  /// red de la casa o bajar algo enorme).
  static bool urlDeArchivoPermitida(String url) {
    if (url.length > 600) return false;
    final u = Uri.tryParse(url);
    if (u == null || u.scheme != 'https' || u.host != _hostArchivos) return false;
    if (u.hasPort && u.port != 443) return false;
    if (u.userInfo.isNotEmpty || u.hasQuery || u.hasFragment) return false;
    final s = u.pathSegments;
    if (s.length < 5) return false;
    if (!_segmentoNube.hasMatch(s[0])) return false;
    if (_nubeFija.isNotEmpty && s[0] != _nubeFija) return false;
    if (!const {'raw', 'image', 'video'}.contains(s[1])) return false;
    if (!const {'upload', 'authenticated'}.contains(s[2])) return false;
    var i = 3;
    if (i < s.length && _segmentoFirma.hasMatch(s[i])) i++;
    if (i < s.length && _segmentoVersion.hasMatch(s[i])) i++;
    if (i + 2 > s.length || s[i] != 'chat-cifrado') return false;
    for (final parte in s.skip(i + 1)) {
      if (!_segmentoArchivo.hasMatch(parte) || parte == '.' || parte == '..') return false;
    }
    return true;
  }

  /// Cliente aparte para bajar adjuntos: sin el token de la sesión, sin
  /// seguir redirecciones (una podría llevar a otro host) y con tiempos
  /// límite.
  Dio? _dioArchivos;

  @visibleForTesting
  Dio get dioArchivos => _dioArchivos ??= Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 60),
          followRedirects: false,
          maxRedirects: 0,
          responseType: ResponseType.stream,
          validateStatus: (s) => s == 200,
          headers: {'User-Agent': AppConfig.userAgentTag},
        ),
      );

  /// Descarga de un adjunto cifrado del chat desde la nube. Rechaza cualquier
  /// dirección que no pase [urlDeArchivoPermitida], y corta si el archivo
  /// pasa de [maxBytes] o si la descarga entera tarda más de [limite].
  Future<Uint8List> bytes(
    String url, {
    int maxBytes = maxArchivo,
    Duration limite = const Duration(minutes: 3),
  }) async {
    if (!urlDeArchivoPermitida(url)) throw StateError('Archivo no disponible.');
    final corte = CancelToken();
    final reloj = Timer(limite, () => corte.cancel('tiempo'));
    try {
      final r = await dioArchivos.get<ResponseBody>(
        url,
        cancelToken: corte,
        options: Options(responseType: ResponseType.stream),
      );
      final largo = int.tryParse(r.headers.value(Headers.contentLengthHeader) ?? '');
      if (largo != null && largo > maxBytes) {
        corte.cancel('grande');
        throw StateError('El archivo es demasiado grande.');
      }
      final b = BytesBuilder(copy: false);
      await for (final trozo in r.data!.stream) {
        b.add(trozo);
        if (b.length > maxBytes) {
          corte.cancel('grande');
          throw StateError('El archivo es demasiado grande.');
        }
      }
      return b.takeBytes();
    } on DioException {
      throw StateError('No se pudo bajar el archivo.');
    } finally {
      reloj.cancel();
    }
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
