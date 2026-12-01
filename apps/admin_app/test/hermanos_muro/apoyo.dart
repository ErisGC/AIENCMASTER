// Apoyo para las pruebas del muro, el directorio y los perfiles del modo
// hermano: la app mínima con las rutas de estas pantallas (y el navegador de
// toda la app, para que "Revisar" pueda reabrir pantallas) y datos de prueba
// con la forma que devuelve el servidor.
import 'package:admin_app/core/ajustes/ajustes_app.dart';
import 'package:admin_app/core/router.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/indicador_sincronia.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/theme/app_theme.dart';
import 'package:admin_app/core/theme/gem_palette.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/member/member_models.dart';
import 'package:admin_app/member/muro_almacen.dart';
import 'package:admin_app/member/screens/hermanos.dart';
import 'package:admin_app/member/screens/muro.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../soporte/arnes.dart';

const yoId = 'yo-1';
const miIglesia = 'iglesia-1';

/// Entra como hermano sin pasar por el servidor y deja todo limpio.
Future<void> prepararHermano(ServidorFalso admin, ServidorFalso hermano) async {
  admin.limpiar();
  hermano.limpiar();
  Sincronia.I.reiniciar();
  Ajustes.I = Ajustes();
  MuroAlmacen.I = MuroAlmacen();
  Locator.member.yo = Yo.fromJson({
    'id': yoId,
    'displayName': 'Rubén Prueba',
    'email': 'yo@prueba.co',
    'churchId': miIglesia,
    'churchName': 'Betania',
    'status': 'ACTIVE',
  });
  await CacheLocal.hermano.olvidar();
}

/// Abre la memoria local de la cuenta. Va dentro de cada prueba de pantalla:
/// lo que se crea fuera del reloj falso no avanza con él y la lectura se
/// quedaría esperando.
Future<void> abrirMemoria() => CacheLocal.hermano.usarCuenta(yoId);

/// La app con las pantallas del muro y de hermanos.
Widget appHermano({String inicio = '/'}) {
  final router = GoRouter(
    navigatorKey: navegadorRaiz,
    initialLocation: inicio,
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold(body: FeedTab())),
      GoRoute(path: '/hermanos', builder: (_, _) => const Scaffold(body: DirectoryTab())),
      GoRoute(
        path: '/m/publicar',
        builder: (_, s) => ComposeScreen(oracion: s.uri.queryParameters['oracion'] == 'true'),
      ),
      GoRoute(path: '/m/post/:id', builder: (_, s) => PostDetailScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/m/hermano/:id', builder: (_, s) => MemberProfileScreen(id: s.pathParameters['id']!)),
      GoRoute(
        path: '/m/escribir/:id',
        builder: (_, s) => Scaffold(body: Text('Escribir a ${s.pathParameters['id']}')),
      ),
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

/// Abre una ruta desde la pantalla que esté a la vista.
Future<void> irA(WidgetTester t, String ruta) async {
  GoRouter.of(navegadorRaiz.currentContext!).push(ruta);
  await avanzar(t, const Duration(milliseconds: 500));
}

Future<void> volver(WidgetTester t) async {
  navegadorRaiz.currentState!.pop();
  await avanzar(t, const Duration(milliseconds: 500));
}

Map<String, dynamic> autorJson(String id, String nombre, {String iglesia = 'Betania'}) => {
      'id': id,
      'displayName': nombre,
      'photoUrl': null,
      'churchId': miIglesia,
      'churchName': iglesia,
    };

/// Publicación con la forma que entrega el servidor.
Map<String, dynamic> postJson(
  String id, {
  String body = 'Hola hermanos',
  String kind = 'POST',
  String autorId = 'a1',
  String autor = 'Ana Pérez',
  bool mine = false,
  int prayerCount = 0,
  int amenCount = 0,
  int commentCount = 0,
  bool iPrayed = false,
  String? parentId,
  String? parentSummary,
  DateTime? creada,
  List<Map<String, dynamic>> comments = const [],
  List<Map<String, dynamic>> updates = const [],
  List<String> media = const [],
}) =>
    {
      'id': id,
      'kind': kind,
      'parentId': parentId,
      'parentSummary': parentSummary,
      'body': body,
      'visibility': 'CHURCH',
      'media': [for (final m in media) {'url': m, 'width': 800, 'height': 600}],
      'urgent': false,
      'urgentStatus': mine ? 'NONE' : null,
      'prayerCount': prayerCount,
      'amenCount': amenCount,
      'commentCount': commentCount,
      'updateCount': updates.length,
      'iPrayed': iPrayed,
      'iAmen': false,
      'mine': mine,
      'hidden': false,
      'hiddenReason': null,
      'edited': false,
      'createdAt': (creada ?? DateTime.now().subtract(const Duration(hours: 1))).toUtc().toIso8601String(),
      'author': mine ? autorJson(yoId, 'Rubén Prueba') : autorJson(autorId, autor),
      'comments': comments,
      'updates': updates,
      'praying': const [],
    };

Map<String, dynamic> comentarioJson(String id, String body, {bool mine = false, String autorId = 'a2', String autor = 'Luis Gómez'}) => {
      'id': id,
      'body': body,
      'createdAt': DateTime.now().subtract(const Duration(minutes: 30)).toUtc().toIso8601String(),
      'mine': mine,
      'author': mine ? {'id': yoId, 'displayName': 'Rubén Prueba', 'photoUrl': null} : {'id': autorId, 'displayName': autor, 'photoUrl': null},
    };

Map<String, dynamic> hermanoJson(
  String id,
  String nombre, {
  String iglesiaId = miIglesia,
  String iglesia = 'Betania',
  bool canMessage = true,
  bool mutedByMe = false,
  String? telefono,
  String? birthday,
  int? daysUntil,
}) =>
    {
      'id': id,
      'displayName': nombre,
      'photoUrl': null,
      'bio': null,
      'churchId': iglesiaId,
      'churchName': iglesia,
      'phone': telefono,
      'email': null,
      'birthday': birthday,
      'blockedByMe': false,
      'mutedByMe': mutedByMe,
      'canMessage': canMessage,
      'canAddToGroup': true,
      'daysUntil': ?daysUntil,
    };

Map<String, dynamic> pagina(List<Map<String, dynamic>> items, {bool hasMore = false}) => {'items': items, 'hasMore': hasMore};

/// El campo de un formulario multipart (por ejemplo, el id de una publicación).
String? campo(RequestOptions o, String nombre) {
  final d = o.data;
  if (d is FormData) {
    for (final e in d.fields) {
      if (e.key == nombre) return e.value;
    }
    return null;
  }
  if (d is Map) return d[nombre] as String?;
  return null;
}

/// La marca de pendiente más cercana que envuelve un texto.
MarcaPendiente marcaDe(WidgetTester t, Finder texto) =>
    t.widget<MarcaPendiente>(find.ancestor(of: texto, matching: find.byType(MarcaPendiente)).first);

final uuidV4 = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
