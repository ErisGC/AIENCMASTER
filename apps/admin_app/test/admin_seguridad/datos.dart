// Datos y atajos compartidos por las pruebas de seguridad, soporte y
// hermanos del modo administración.
import 'package:admin_app/core/router.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/indicador_sincronia.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/theme/app_theme.dart';
import 'package:admin_app/core/theme/gem_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';

/// Como `envolver`, pero con el navegador raíz de la app real y la pantalla
/// abierta encima de una de inicio (botón "Abrir"). Sirve para cerrarla con
/// [cerrarPantalla] y comprobar lo que pasa con el aviso cuando la pantalla
/// que lo pidió ya no existe.
Widget envolverConRaiz(Widget pantalla) => MaterialApp(
  navigatorKey: navegadorRaiz,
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
  home: Builder(
    builder: (c) => Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => Navigator.of(
            c,
          ).push(MaterialPageRoute<void>(builder: (_) => pantalla)),
          child: const Text('Abrir'),
        ),
      ),
    ),
  ),
);

/// Abre la pantalla de [envolverConRaiz].
Future<void> abrirPantalla(WidgetTester t) async {
  await t.tap(find.text('Abrir'));
  await avanzar(t, const Duration(milliseconds: 500));
}

/// Vuelve a la pantalla de inicio: la de prueba se cierra y se destruye.
Future<void> cerrarPantalla(WidgetTester t) async {
  navegadorRaiz.currentState!.popUntil((r) => r.isFirst);
  await avanzar(t, const Duration(milliseconds: 500));
}

int _cuentas = 0;

/// Entra con una cuenta distinta en cada prueba: así la memoria local de una
/// prueba no se cuela en la siguiente (cada cuenta tiene la suya).
Future<String> entrarNueva({String role = 'ROOT', bool principal = true}) async {
  final id = 'cuenta-prueba-${++_cuentas}';
  final c = cuentaDePrueba(id: id, role: role);
  await Locator.authState.onLoginSuccess(c, isRootDevice: principal);
  await CacheLocal.admin.usarCuenta(id);
  return id;
}

/// Pantalla alta para que las listas se construyan completas.
void pantallaAlta(WidgetTester t) {
  t.view.physicalSize = const Size(1000, 2600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

/// Cierra la pantalla (cancela sondeos) y deja pasar el destello final.
Future<void> cerrar(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await dejarTerminar(t);
}

String hace([int minutos = 5]) =>
    DateTime.now().subtract(Duration(minutes: minutos)).toUtc().toIso8601String();

String enDias(int dias) =>
    DateTime.now().add(Duration(days: dias)).toUtc().toIso8601String();

Map<String, dynamic> iglesiaJson(String id, String nombre) => {
  'id': id,
  'name': nombre,
  'city': 'Valledupar',
  'isActive': true,
};

Map<String, dynamic> cuentaJson(
  String id,
  String nombre, {
  String role = 'ADMIN',
  List<String> globales = const [],
  List<Map<String, dynamic>> iglesias = const [],
}) => {
  'id': id,
  'username': nombre.toLowerCase().replaceAll(' ', '.'),
  'displayName': nombre,
  'role': role,
  'isActive': true,
  'globalPermissions': globales,
  'churchAssignments': iglesias,
};

Map<String, dynamic> catalogoJson() => {
  'catalog': [
    {
      'key': 'MANAGE_CHURCHES',
      'label': 'Gestionar iglesias',
      'description': 'Crear y editar iglesias',
      'group': 'global',
    },
    {
      'key': 'SUBMIT_REPORTS',
      'label': 'Enviar informes',
      'description': 'Informes de la iglesia',
      'group': 'church',
    },
    {
      'key': 'MANAGE_EVENTS',
      'label': 'Gestionar eventos',
      'description': 'Cronograma de la iglesia',
      'group': 'church',
    },
  ],
  'templates': [
    {
      'key': 'PASTOR',
      'name': 'Pastor',
      'description': 'Todo sobre su iglesia',
      'churchPermissions': ['SUBMIT_REPORTS', 'MANAGE_EVENTS'],
      'globalPermissions': <String>[],
    },
  ],
};

/// Opacidad con la que se ve un elemento (para saber si está "pendiente").
double opacidadDe(WidgetTester t, Finder f) {
  final o = find.ancestor(of: f, matching: find.byType(AnimatedOpacity));
  return t.widget<AnimatedOpacity>(o.first).opacity;
}
