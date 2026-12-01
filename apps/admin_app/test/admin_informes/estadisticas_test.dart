// Estadísticas de uso (solo la cuenta principal): abren con lo último que se
// vio de cada rango, no mezclan respuestas de rangos distintos y respetan el
// ahorro de datos con el mapa.
import 'package:admin_app/core/ajustes/ajustes_app.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/features/stats/stats_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../soporte/arnes.dart';

Map<String, dynamic> stats(int visitas) => {
  'publico': {
    'totales': {'visitas': visitas},
  },
  'panel': {'totales': {}},
  'ubicaciones': {'total': 0, 'lugares': []},
};

/// Días que pidió un pedido de estadísticas.
int diasDe(Map<String, dynamic> q) {
  final desde = DateTime.parse(q['from'] as String);
  final hasta = DateTime.parse(q['to'] as String);
  return hasta.difference(desde).inDays + 1;
}

void main() {
  final admin = ServidorFalso();

  setUpAll(() => prepararApp(admin: admin));

  setUp(() async {
    admin.limpiar();
    Sincronia.I.reiniciar();
    SharedPreferences.setMockInitialValues({});
    // Sin cuenta abierta: cada prueba la abre dentro de su reloj falso (un
    // futuro creado aquí, fuera de él, se quedaría esperando para siempre).
    await CacheLocal.admin.olvidar();
    // El mapa baja imágenes de internet: en las pruebas se queda sin cargar.
    Ajustes.I.ahorroDatos = true;
  });

  tearDown(() => Ajustes.I.ahorroDatos = false);

  Widget pantalla() => envolver(const StatsScreen());

  Future<void> abrir(WidgetTester t) async {
    await t.pumpWidget(pantalla());
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('la segunda vez abre con lo guardado de ese rango', (t) async {
    await entrarComoAdmin();
    var visitas = 12;
    admin.al(
      'GET',
      '/admin/stats',
      (_) => stats(visitas),
      demora: const Duration(seconds: 2),
    );
    await abrir(t);
    await t.pump(const Duration(milliseconds: 200));
    expect(find.byType(Esqueleto), findsOneWidget);
    await avanzar(t, const Duration(seconds: 2));
    expect(find.text('12'), findsOneWidget);
    await dejarTerminar(t);

    visitas = 15;
    await t.pumpWidget(envolver(const SizedBox()));
    await abrir(t);
    expect(find.text('12'), findsOneWidget, reason: 'al instante');
    expect(indicadorGirando(), isTrue);
    await avanzar(t, const Duration(seconds: 2));
    expect(find.text('15'), findsOneWidget);
    await dejarTerminar(t);
  });

  testWidgets('cambiar rápido de rango no deja la respuesta de otro', (
    t,
  ) async {
    await entrarComoAdmin();
    admin.al('GET', '/admin/stats', (p) {
      final d = diasDe(p.queryParameters);
      return stats(d == 7 ? 7 : (d == 90 ? 90 : 30));
    }, demora: const Duration(seconds: 1));
    await abrir(t);
    await avanzar(t, const Duration(seconds: 1));
    expect(find.text('30'), findsWidgets);

    await t.tap(find.text('7 días'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('3 meses'));
    await avanzar(t, const Duration(milliseconds: 1500));
    expect(
      t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '3 meses')).selected,
      isTrue,
    );
    expect(find.text('90'), findsOneWidget);
    expect(find.text('7'), findsNothing);
    await dejarTerminar(t);
  });

  testWidgets('si un rango nuevo no carga, vuelve al que se veía', (t) async {
    await entrarComoAdmin();
    admin.al('GET', '/admin/stats', (_) => stats(30));
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 300));
    await dejarTerminar(t);

    admin.falla('GET', '/admin/stats', status: 500);
    await t.tap(find.text('12 meses'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(
      t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '30 días')).selected,
      isTrue,
    );
    expect(find.textContaining('No se pudo cargar ese rango'), findsOneWidget);
    expect(find.text('30'), findsWidgets);
    await dejarTerminar(t);
  });

  testWidgets('"Reintentar" del aviso no falla si ya se salió de la pantalla', (
    t,
  ) async {
    await entrarComoAdmin();
    admin.al('GET', '/admin/stats', (_) => stats(30));
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 300));
    await dejarTerminar(t);

    admin.falla('GET', '/admin/stats', status: 500);
    await t.tap(find.text('12 meses'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.textContaining('No se pudo cargar ese rango'), findsOneWidget);

    // Se vuelve atrás con el aviso todavía abajo y se toca.
    await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
    await t.pump(const Duration(milliseconds: 300));
    final pedidos = admin.de('GET', '/admin/stats').length;
    await t.tap(find.text('Reintentar'));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(admin.de('GET', '/admin/stats').length, pedidos);
    await dejarTerminar(t);
  });

  testWidgets('recuerda el rango y, con ahorro de datos, el mapa espera', (
    t,
  ) async {
    await entrarComoAdmin();
    admin.al('GET', '/admin/stats', (_) => stats(5));
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.byType(FlutterMap), findsNothing);
    expect(find.text('Ver el mapa'), findsOneWidget);
    await t.tap(find.text('7 días'));
    await avanzar(t, const Duration(milliseconds: 300));
    await dejarTerminar(t);

    admin.pedidos.clear();
    await t.pumpWidget(envolver(const SizedBox()));
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 300));
    expect(diasDe(admin.de('GET', '/admin/stats').first.queryParameters), 7);
    await dejarTerminar(t);
  });
}
