import 'package:flutter/foundation.dart';

/// Configuración inyectada en tiempo de compilación con --dart-define.
///
///   flutter build apk --dart-define=AIENC_API_BASE_URL=https://api.aienc.co
///                     --dart-define=AIENC_MOBILE_ORIGIN=aiencadmin://app
class AppConfig {
  AppConfig._();

  /// URL base del backend NestJS.
  /// En dev (sin --dart-define) cae a localhost:3001 que es el default del API.
  /// Fuera de depuración tiene que ser https (ver [apiUrlSegura]).
  static const String apiBaseUrl = String.fromEnvironment(
    'AIENC_API_BASE_URL',
    defaultValue: 'http://10.0.2.2:3001',
  );

  /// Servidores de desarrollo a los que se permite hablar por http, y solo
  /// en compilaciones de depuración: el propio equipo y el emulador de
  /// Android (10.0.2.2 es el equipo visto desde el emulador).
  static const hostsLocales = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};

  /// ¿Se puede usar esta dirección para hablar con la API? Siempre https;
  /// http solo en depuración y solo contra [hostsLocales]. Dio y dart:io no
  /// respetan la política de tráfico en claro de Android, así que esta
  /// comprobación es la que de verdad impide mandar contraseñas o cookies sin
  /// cifrar.
  static bool urlApiPermitida(String url, {required bool depuracion}) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) return false;
    final esquema = uri.scheme.toLowerCase();
    if (esquema == 'https') return true;
    return depuracion &&
        esquema == 'http' &&
        hostsLocales.contains(uri.host.toLowerCase());
  }

  /// La URL de la API compilada en esta versión es aceptable. Si no lo es,
  /// la app no arranca (main.dart) en vez de mandar datos en claro.
  static bool get apiUrlSegura =>
      urlApiPermitida(apiBaseUrl, depuracion: kDebugMode);

  /// Valor que enviamos como header `Origin` en las requests. El backend lo
  /// valida con `AdminOriginGuard` contra la lista WEB_ORIGIN +
  /// MOBILE_APP_ORIGIN. Debe coincidir exactamente con MOBILE_APP_ORIGIN del
  /// servidor.
  static const String mobileOrigin = String.fromEnvironment(
    'AIENC_MOBILE_ORIGIN',
    defaultValue: 'aiencadmin://app',
  );

  /// Dirección pública del portal. Con ella se arma el enlace de invitación
  /// que se comparte: en un celular abre la app y en un computador el panel
  /// web (un enlace aiencadmin:// no se puede tocar en WhatsApp ni abre en un
  /// computador).
  static const String webBaseUrl = String.fromEnvironment(
    'AIENC_WEB_BASE_URL',
    defaultValue: 'https://aienc.org',
  );

  /// Identificador que enviamos como user-agent para que el backend pueda
  /// distinguir la app de un navegador.
  ///
  /// La versión se rellena al arrancar con la real del paquete
  /// ([establecerVersion]). El valor de aquí es sólo el respaldo por si esa
  /// lectura fallara: cuando estaba escrito a mano se quedó en 0.1 mientras la
  /// app iba por la 0.3, así que los registros del servidor mentían sobre qué
  /// versión estaba usando cada administrador — justo el dato que se necesita
  /// cuando alguien reporta un fallo.
  static String userAgentTag = 'AIENCAdmin/desconocida (Android; Flutter)';

  /// La llama el arranque con la versión leída del paquete.
  static void establecerVersion(String version) {
    final limpia = version.trim();
    if (limpia.isEmpty) return;
    userAgentTag = 'AIENCAdmin/$limpia (Android; Flutter)';
  }
}
