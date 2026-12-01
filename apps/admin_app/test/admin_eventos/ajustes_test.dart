// Ajustes de la app en el modo administración: todo se aplica al tocarlo,
// sin botón de guardar.
import 'package:admin_app/core/ajustes/ajustes_app.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/features/events/preferencias_eventos.dart';
import 'package:admin_app/features/settings/admin_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../soporte/arnes.dart';

final admin = ServidorFalso();

Future<void> abrir(WidgetTester t) async {
  // Alta para que se construyan todas las secciones sin desplazar.
  t.view.physicalSize = const Size(1080, 5200);
  t.view.devicePixelRatio = 2.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(envolver(const AdminSettingsScreen()));
  await t.pump();
}

Future<void> volverAFabrica() async {
  await Ajustes.I.restablecer();
  await Ajustes.I.setAdminBloqueoTras(120);
  await Locator.theme.setMode(ThemeMode.light);
  await Locator.theme.personalizar(escalaTexto: 1.0);
  await PreferenciasEventos.I.restablecer();
}

void main() {
  // La sesión se abre fuera de las pruebas con reloj falso (ver eventos_test).
  setUpAll(() async {
    await prepararApp(admin: admin);
    await entrarComoAdmin();
  });
  setUp(() async {
    admin.limpiar();
    Sincronia.I.reiniciar();
    await volverAFabrica();
  });
  tearDown(volverAFabrica);

  testWidgets('tema claro, oscuro y automático se aplican al tocarlos', (t) async {
    await abrir(t);
    expect(find.text('Ajustes de la app'), findsOneWidget);
    await t.tap(find.text('Oscuro'));
    await t.pump();
    expect(Locator.theme.mode, ThemeMode.dark);
    await t.tap(find.text('Automático'));
    await t.pump();
    expect(Locator.theme.mode, ThemeMode.system);
    expect(find.textContaining('Sigue al teléfono'), findsOneWidget);
    await t.tap(find.text('Claro'));
    await t.pump();
    expect(Locator.theme.mode, ThemeMode.light);
    final p = await SharedPreferences.getInstance();
    expect(p.getString('aienc_theme'), 'light');
  });

  testWidgets('tamaño de letra, negrita y vista previa', (t) async {
    await abrir(t);
    expect(find.text('Normal'), findsOneWidget);
    expect(find.text('Culto de jóvenes'), findsOneWidget, reason: 'la vista previa');
    final slider = t.widget<Slider>(find.byType(Slider));
    expect(slider.min, 0.9);
    expect(slider.max, 1.3);
    slider.onChanged!(1.2000000001);
    await t.pump();
    expect(Locator.theme.escalaTexto, 1.2);
    expect(find.text('120 %'), findsOneWidget);

    await t.tap(find.text('Letra en negrita'));
    await t.pump();
    expect(Ajustes.I.negrita, isTrue);
  });

  testWidgets('reducir animaciones y vibración', (t) async {
    await abrir(t);
    await t.tap(find.text('Reducir animaciones'));
    await t.pump();
    expect(Ajustes.I.reducirAnimaciones, isTrue);
    await t.tap(find.text('Vibración al confirmar'));
    await t.pump();
    expect(Ajustes.I.vibracion, isFalse);
  });

  testWidgets('el bloqueo se puede acortar y explica que dos minutos es el máximo', (t) async {
    await abrir(t);
    expect(find.textContaining('Dos minutos es el máximo'), findsOneWidget);
    await t.tap(find.text('30 s'));
    await t.pump();
    expect(Ajustes.I.adminBloqueoTras, 30);
    final p = await SharedPreferences.getInstance();
    expect(p.getInt('aienc_aj_admin_tras'), 30);
    await t.tap(find.text('1 min'));
    await t.pump();
    expect(Ajustes.I.adminBloqueoTras, 60);
  });

  testWidgets('el cronograma: semana desde el lunes, hora y duración de un evento nuevo', (t) async {
    await abrir(t);
    await t.tap(find.text('La semana empieza el lunes'));
    await t.pump();
    expect(PreferenciasEventos.I.semanaEnLunes, isTrue);
    await t.tap(find.text('1 h 30 min'));
    await t.pump();
    expect(PreferenciasEventos.I.duracionMinutos, 90);
    final otra = PreferenciasEventos();
    await otra.cargar();
    expect(otra.semanaEnLunes, isTrue);
    expect(otra.duracionMinutos, 90);
  });

  testWidgets('borrar la memoria pide confirmación y deja la memoria vacía', (t) async {
    // Vaciada dentro del reloj de esta prueba (ver eventos_test).
    await CacheLocal.admin.vaciar();
    CacheLocal.admin.guardar('GET /admin/events', [1, 2, 3]);
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('tamano-memoria')), findsOneWidget);

    await t.tap(find.text('Borrar memoria'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('¿Borrar la memoria de este teléfono?'), findsOneWidget);
    expect(find.textContaining('se volverán a cargar del servidor'), findsOneWidget);
    // Cancelar no borra nada.
    await t.tap(find.text('Cancelar'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(CacheLocal.admin.enMemoria('GET /admin/events'), isNotNull);

    await t.tap(find.text('Borrar memoria'));
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.widgetWithText(TextButton, 'Borrar memoria'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(CacheLocal.admin.enMemoria('GET /admin/events'), isNull);
    expect(await esperarReal(t, CacheLocal.admin.leer('GET /admin/events')), isNull);
    expect(find.text('Vacía'), findsOneWidget);
    expect(CacheLocal.admin.cuenta, isNotNull, reason: 'la sesión sigue');
    await dejarTerminar(t);
  });

  testWidgets('restablecer vuelve todo a como venía, menos el bloqueo', (t) async {
    await Ajustes.I.setNegrita(true);
    await Ajustes.I.setReducirAnimaciones(true);
    await Ajustes.I.setAdminBloqueoTras(30);
    await Locator.theme.setMode(ThemeMode.dark);
    await Locator.theme.personalizar(escalaTexto: 1.2);
    await PreferenciasEventos.I.setSemanaEnLunes(true);
    await abrir(t);

    await t.tap(find.text('Restablecer ajustes de la app'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('¿Restablecer los ajustes de la app?'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Restablecer'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(Ajustes.I.negrita, isFalse);
    expect(Ajustes.I.reducirAnimaciones, isFalse);
    expect(Locator.theme.mode, ThemeMode.light);
    expect(Locator.theme.escalaTexto, 1.0);
    expect(PreferenciasEventos.I.semanaEnLunes, isFalse);
    expect(Ajustes.I.adminBloqueoTras, 30, reason: 'el bloqueo se cambia a propósito');
    expect(find.text('Normal'), findsOneWidget);
    await dejarTerminar(t);
  });

  testWidgets('cabe en un teléfono angosto con la letra más grande', (t) async {
    t.view.physicalSize = const Size(1080, 18000);
    t.view.devicePixelRatio = 3.0;
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await Ajustes.I.setNegrita(true);
    await t.pumpWidget(envolver(const AdminSettingsScreen()));
    await t.pump();
    expect(t.takeException(), isNull, reason: 'nada se sale de la pantalla');
    expect(find.text('Restablecer ajustes de la app'), findsOneWidget);
  });

  test('tamaños legibles', () {
    expect(tamanoLegible(0), 'Vacía');
    expect(tamanoLegible(300), '1 KB');
    expect(tamanoLegible(20 * 1024), '20 KB');
    expect(tamanoLegible((1.4 * 1024 * 1024).round()), '1,4 MB');
    expect(tamanoLegible(3 * 1024 * 1024), '3,0 MB');
  });
}
