// Arnés para probar pantallas sin servidor ni teléfono.
//
// Uso (una vez por archivo de prueba, porque Locator se inicia una sola vez):
//
//   final admin = ServidorFalso();
//   final hermano = ServidorFalso();
//   setUpAll(() => prepararApp(admin: admin, hermano: hermano));
//   setUp(() { admin.limpiar(); hermano.limpiar(); Sincronia.I.reiniciar(); });
//
// Para empezar una prueba con la memoria vacía usa `CacheLocal.admin.olvidar()`
// (o vuelve a llamar `entrarComoAdmin()`), no `vaciar()`: vaciar reabre la
// carpeta fuera del reloj falso.
//
//   testWidgets('...', (t) async {
//     admin.al('GET', '/admin/churches', (_) => [...], demora: Duration(seconds: 2));
//     await t.pumpWidget(envolver(const ChurchesScreen()));
//     ...
//   });
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:admin_app/core/models/domain.dart';
import 'package:admin_app/core/api/api_client.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/indicador_sincronia.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/theme/app_theme.dart';
import 'package:admin_app/core/theme/gem_palette.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Una respuesta programada del servidor falso.
class _Ruta {
  _Ruta(this.metodo, this.ruta, this.responder, this.status, this.demora, this.veces);
  final String metodo;
  final Pattern ruta;
  final Object? Function(RequestOptions pedido) responder;
  final int status;
  final Duration? demora;
  int? veces;

  bool sirve(RequestOptions o) {
    if (metodo != '*' && o.method.toUpperCase() != metodo) return false;
    final p = o.path;
    final r = ruta;
    if (r is String) return p == r;
    return r.allMatches(p).any((m) => m.start == 0 && m.end == p.length);
  }
}

/// Servidor falso: responde lo que se le programe, con la demora que se le
/// pida, y anota cada pedido. Lo que no esté programado responde 404.
class ServidorFalso implements HttpClientAdapter {
  ServidorFalso({this.demora = const Duration(milliseconds: 10)});

  /// Demora por defecto de cada respuesta.
  Duration demora;

  final List<_Ruta> _rutas = [];

  /// Pedidos recibidos, en orden.
  final List<RequestOptions> pedidos = [];

  /// Si se activa, todo pedido falla como si no hubiera red (no llega).
  bool sinRed = false;

  /// Programa una respuesta. [ruta] es el path exacto o una RegExp que debe
  /// cubrirlo entero. Las programadas después tienen prioridad. Con [veces],
  /// la respuesta se usa solo esa cantidad de veces.
  void al(
    String metodo,
    Pattern ruta,
    Object? Function(RequestOptions pedido) responder, {
    int status = 200,
    Duration? demora,
    int? veces,
  }) {
    _rutas.insert(0, _Ruta(metodo.toUpperCase(), ruta, responder, status, demora, veces));
  }

  /// Programa un fallo con el cuerpo de error típico de la API.
  void falla(String metodo, Pattern ruta, {int status = 400, String mensaje = 'Rechazado', Duration? demora, int? veces}) {
    al(metodo, ruta, (_) => {'statusCode': status, 'message': mensaje}, status: status, demora: demora, veces: veces);
  }

  /// Pedidos de un método y ruta.
  List<RequestOptions> de(String metodo, Pattern ruta) => pedidos
      .where((o) => _Ruta(metodo.toUpperCase(), ruta, (_) => null, 200, null, null).sirve(o))
      .toList();

  void limpiar() {
    _rutas.clear();
    pedidos.clear();
    sinRed = false;
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    pedidos.add(options);
    // Se consume el cuerpo para que dio no se quede esperando.
    if (requestStream != null) {
      await requestStream.drain<void>();
    }
    if (sinRed) {
      await Future<void>.delayed(demora);
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        error: const SocketException('sin red (prueba)'),
      );
    }
    _Ruta? r;
    for (final x in _rutas) {
      if (x.sirve(options) && (x.veces == null || x.veces! > 0)) {
        r = x;
        break;
      }
    }
    if (r == null) {
      await Future<void>.delayed(demora);
      return ResponseBody.fromString(
        jsonEncode({'statusCode': 404, 'message': 'No programado: ${options.method} ${options.path}'}),
        404,
        headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
      );
    }
    if (r.veces != null) r.veces = r.veces! - 1;
    await Future<void>.delayed(r.demora ?? demora);
    final cuerpo = r.responder(options);
    return ResponseBody.fromString(
      cuerpo == null ? '' : jsonEncode(cuerpo),
      r.status,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );
  }

  @override
  void close({bool force = false}) {}
}

class _CarpetasFalsas extends Fake with MockPlatformInterfaceMixin implements PathProviderPlatform {
  _CarpetasFalsas(this.base);
  final String base;
  @override
  Future<String?> getApplicationSupportPath() async => base;
  @override
  Future<String?> getApplicationDocumentsPath() async => base;
  @override
  Future<String?> getTemporaryPath() async => base;
  @override
  Future<String?> getApplicationCachePath() async => base;
}

/// Cuenta de administración para las pruebas: ROOT por defecto.
AdminAccount cuentaDePrueba({
  String id = 'cuenta-1',
  String role = 'ROOT',
  List<ChurchAssignment> iglesias = const [],
  List<GlobalPermission> permisos = const [],
}) =>
    AdminAccount(
      id: id,
      username: 'prueba',
      displayName: 'Cuenta de Prueba',
      role: role,
      isActive: true,
      globalPermissions: permisos,
      churchAssignments: iglesias,
    );

/// Inicia la app sin teléfono: preferencias en memoria, carpetas temporales,
/// servidores falsos para los dos modos y memoria local solo en RAM.
Future<void> prepararApp({
  required ServidorFalso admin,
  ServidorFalso? hermano,
  Map<String, Object> preferencias = const {},
}) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({...preferencias});
  final tmp = await Directory.systemTemp.createTemp('aienc_prueba_');
  PathProviderPlatform.instance = _CarpetasFalsas(tmp.path);
  await initializeDateFormatting('es');
  // Sin disco para la memoria local: en las pruebas vive solo en RAM, y así
  // ninguna lectura de archivo queda colgada dentro del reloj falso.
  for (final c in [CacheLocal.admin, CacheLocal.hermano]) {
    c.carpetaRaiz = () async => throw const FileSystemException('sin disco (prueba)');
    c.abrirAlmacen = (_) async => throw const FileSystemException('sin disco (prueba)');
  }
  await Locator.init();
  final dio = ApiClient.I.dio;
  dio.httpClientAdapter = admin;
  dio.interceptors.removeWhere((i) => i is CookieManager);
  Locator.memberApi.dio.httpClientAdapter = hermano ?? ServidorFalso();
  // Sin esperas largas entre reintentos de red.
  Sincronia.reintentosRed = const [Duration(milliseconds: 50), Duration(milliseconds: 50)];
}

/// La etapa del área de miembros con todo abierto (como llega en /m/me). Las
/// pruebas de funciones de las etapas 2 a 4 la usan; las de etapas piden la
/// suya con [areaEnEtapa].
const areaAbierta = {
  'etapa': 4,
  'funciones': {
    'directorio': true,
    'denunciasYBloqueos': true,
    'muroYOracion': true,
    'gruposDelChat': true,
    'mensajesPrivados': true,
  },
};

/// La etapa [n] con lo que habilita (la misma tabla del servidor).
Map<String, dynamic> areaEnEtapa(int n) => {
      'etapa': n,
      'funciones': {
        'directorio': n >= 1,
        'denunciasYBloqueos': n >= 2,
        'muroYOracion': n >= 3,
        'gruposDelChat': n >= 3,
        'mensajesPrivados': n >= 4,
      },
    };

/// Entra al modo administración con [cuenta] (sin pasar por el servidor).
Future<void> entrarComoAdmin([AdminAccount? cuenta]) async {
  final c = cuenta ?? cuentaDePrueba();
  // La memoria se abre dentro de la prueba actual: la apertura de la prueba
  // anterior pertenece a otro reloj falso y esperarla dejaría todo colgado.
  await CacheLocal.admin.olvidar();
  await Locator.authState.onLoginSuccess(c);
  await CacheLocal.admin.usarCuenta(c.id);
}

/// Pantalla dentro de una app mínima con el mismo tema, los avisos globales
/// y el indicador de la esquina que la app real.
Widget envolver(Widget pantalla) => MaterialApp(
      theme: AppTheme.build(GemColors.light),
      scaffoldMessengerKey: Sincronia.avisos,
      locale: const Locale('es', 'CO'),
      supportedLocales: const [Locale('es', 'CO'), Locale('es')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => Stack(
        fit: StackFit.expand,
        children: [child ?? const SizedBox.shrink(), const IndicadorSincronia()],
      ),
      home: pantalla,
    );

/// Igual que [envolver], con rutas de go_router (para pantallas que usan
/// `context.push`). [rutas] son las rutas extra; la pantalla va en '/'.
Widget envolverConRutas(Widget pantalla, {List<RouteBase> rutas = const []}) {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => pantalla),
      ...rutas,
    ],
  );
  return MaterialApp.router(
    theme: AppTheme.build(GemColors.light),
    scaffoldMessengerKey: Sincronia.avisos,
    locale: const Locale('es', 'CO'),
    supportedLocales: const [Locale('es', 'CO'), Locale('es')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    builder: (context, child) => Stack(
      fit: StackFit.expand,
      children: [child ?? const SizedBox.shrink(), const IndicadorSincronia()],
    ),
    routerConfig: router,
  );
}

/// El indicador de la esquina, para comprobar si está a la vista.
Finder get indicador => find.byKey(const ValueKey('indicador-sincronia'));

/// ¿El indicador está girando ahora?
bool indicadorGirando() => Sincronia.I.fase == FaseSincronia.trabajando;

/// Avanza el reloj en pasos cortos (sin pumpAndSettle, que no termina si hay
/// animaciones infinitas).
Future<void> avanzar(WidgetTester t, Duration total, {Duration paso = const Duration(milliseconds: 50)}) async {
  var hecho = Duration.zero;
  while (hecho < total) {
    await t.pump(paso);
    hecho += paso;
  }
}

/// Deja pasar el destello final del indicador (chulito o alerta).
Future<void> dejarTerminar(WidgetTester t) =>
    avanzar(t, Sincronia.destelloFallo + const Duration(milliseconds: 300));

/// Un uuid v4 de prueba con forma válida.
const uuidPrueba = '3f0c6c2e-8a8b-4c1e-9d2f-1b2a3c4d5e6f';

/// Completa una espera sin bloquear el reloj falso.
Future<T> esperarReal<T>(WidgetTester t, Future<T> f) async {
  late T r;
  await t.runAsync(() async => r = await f);
  return r;
}
