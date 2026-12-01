// Métricas (pestaña de inicio del modo administración): abren con lo último
// que se vio, cambian al instante con los informes que se crean o eliminan, y
// recuerdan el rango y la opción de ocultar los montos.
import 'package:admin_app/core/models/domain.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/core/widgets/gem_widgets.dart';
import 'package:admin_app/features/dashboard/dashboard_screen.dart';
import 'package:admin_app/features/dashboard/metricas_pendientes.dart';
import 'package:admin_app/features/reports/informes_en_curso.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../soporte/arnes.dart';

String cop(num v) => NumberFormat.currency(
  locale: 'es-CO',
  symbol: r'$',
  decimalDigits: 0,
).format(v);

/// Mes en curso como lo agrupa el servidor ("2026-12").
String mesActual() {
  final h = DateTime.now();
  return '${h.year}-${h.month.toString().padLeft(2, '0')}';
}

Map<String, dynamic> metricas({num ofrendas = 0, num egresos = 0}) => {
  'offerings': [
    if (ofrendas != 0) {'month': mesActual(), 'total': ofrendas},
  ],
  'expenses': [
    if (egresos != 0) {'month': mesActual(), 'total': egresos},
  ],
  'attendance': [],
  'byChurch': [],
};

Map<String, dynamic> informeJson(String id, num total) {
  final h = DateTime.now();
  final inicio = DateTime.utc(h.year, h.month, 1).toIso8601String();
  return {
    'id': id,
    'churchId': 'c1',
    'reportType': 'OFFERINGS',
    'title': 'Ofrendas',
    'notes': '',
    'periodStart': inicio,
    'periodEnd': inicio,
    'data': {'totalCop': total},
    'createdByDisplayName': 'Cuenta de Prueba',
    'createdAt': DateTime.now().toUtc().toIso8601String(),
    'church': {'name': 'Betania'},
    'documents': [],
  };
}

BorradorInforme borrador(num total) {
  final h = DateTime.now();
  return BorradorInforme(
    tipo: ReportType.OFFERINGS,
    iglesiaId: 'c1',
    titulo: 'Ofrendas del mes',
    desde: DateTime(h.year, h.month, 1),
    hasta: DateTime(h.year, h.month, 1),
    datos: {'totalCop': total},
  );
}

/// Valor que muestra el recuadro de una cifra.
String kpi(WidgetTester t, String etiqueta) => t
    .widget<KpiTile>(
      find.byWidgetPredicate((w) => w is KpiTile && w.label == etiqueta),
    )
    .value;

void main() {
  final admin = ServidorFalso();

  setUpAll(() => prepararApp(admin: admin));

  setUp(() async {
    admin.limpiar();
    Sincronia.I.reiniciar();
    InformesEnCurso.I.reiniciar();
    SharedPreferences.setMockInitialValues({});
    // Sin cuenta abierta: cada prueba la abre dentro de su reloj falso (un
    // futuro creado aquí, fuera de él, se quedaría esperando para siempre).
    await CacheLocal.admin.olvidar();
  });

  Widget pantalla() => envolver(const Scaffold(body: DashboardScreen()));

  Future<void> abrir(WidgetTester t) async {
    await t.pumpWidget(pantalla());
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('la segunda vez abre con las cifras guardadas', (t) async {
    await entrarComoAdmin();
    var total = 100000;
    admin.al(
      'GET',
      '/admin/reports/metrics/timeline',
      (_) => metricas(ofrendas: total),
      demora: const Duration(seconds: 2),
    );
    await abrir(t);
    expect(kpi(t, 'Ofrendas'), '—');
    expect(find.byType(Esqueleto), findsWidgets, reason: 'gráficos en silueta');
    await avanzar(t, const Duration(seconds: 2));
    expect(kpi(t, 'Ofrendas'), cop(100000));
    await dejarTerminar(t);

    total = 120000;
    await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
    await abrir(t);
    expect(kpi(t, 'Ofrendas'), cop(100000), reason: 'al instante');
    expect(indicadorGirando(), isTrue);
    expect(find.byType(Esqueleto), findsNothing);
    await avanzar(t, const Duration(seconds: 2));
    expect(kpi(t, 'Ofrendas'), cop(120000));
    await dejarTerminar(t);
  });

  testWidgets('un informe que se está guardando ya suma en las cifras', (
    t,
  ) async {
    await entrarComoAdmin();
    var servidor = 100000;
    admin.al(
      'GET',
      '/admin/reports/metrics/timeline',
      (_) => metricas(ofrendas: servidor),
      demora: const Duration(milliseconds: 800),
    );
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 900));
    await dejarTerminar(t);
    expect(kpi(t, 'Ofrendas'), cop(100000));

    admin.al(
      'POST',
      '/admin/reports',
      (_) => informeJson('r1', 50000),
      demora: const Duration(seconds: 2),
    );
    InformesEnCurso.I.crear(borrador(50000));
    await t.pump();
    expect(kpi(t, 'Ofrendas'), cop(150000), reason: 'sin esperar');
    expect(kpi(t, 'Balance'), cop(150000));
    expect(
      find.text('Incluye un informe que se está guardando.'),
      findsOneWidget,
    );

    // Se confirma; el servidor ya lo cuenta, pero su respuesta tarda.
    servidor = 150000;
    await avanzar(t, const Duration(seconds: 2));
    expect(
      kpi(t, 'Ofrendas'),
      cop(150000),
      reason: 'mientras llegan las nuevas no se descuenta',
    );
    expect(
      find.text('Incluye un informe que se está guardando.'),
      findsNothing,
    );
    await avanzar(t, const Duration(seconds: 1));
    expect(kpi(t, 'Ofrendas'), cop(150000), reason: 'y no se cuenta dos veces');
    await dejarTerminar(t);
  });

  testWidgets('si no se guarda, la cifra vuelve a ser la de antes', (t) async {
    await entrarComoAdmin();
    admin.al(
      'GET',
      '/admin/reports/metrics/timeline',
      (_) => metricas(ofrendas: 100000),
    );
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 300));
    await dejarTerminar(t);
    admin.falla(
      'POST',
      '/admin/reports',
      status: 400,
      demora: const Duration(seconds: 1),
    );
    InformesEnCurso.I.crear(borrador(50000));
    await t.pump();
    expect(kpi(t, 'Ofrendas'), cop(150000));
    await avanzar(t, const Duration(seconds: 1));
    expect(kpi(t, 'Ofrendas'), cop(100000));
    await dejarTerminar(t);
  });

  testWidgets(
    'si no se guarda y las cifras tampoco cargan, el aviso con "Revisar" se queda',
    (t) async {
      await entrarComoAdmin();
      admin.al(
        'GET',
        '/admin/reports/metrics/timeline',
        (_) => metricas(ofrendas: 100000),
      );
      await abrir(t);
      await avanzar(t, const Duration(milliseconds: 300));
      await dejarTerminar(t);
      final lecturas = admin.de('GET', '/admin/reports/metrics/timeline').length;

      // El servidor se está reiniciando: todo responde 502.
      admin.falla(
        'POST',
        '/admin/reports',
        status: 502,
        demora: const Duration(milliseconds: 300),
      );
      admin.falla('GET', '/admin/reports/metrics/timeline', status: 502);
      InformesEnCurso.I.crear(borrador(50000));
      await avanzar(t, const Duration(milliseconds: 900));
      expect(
        admin.de('GET', '/admin/reports/metrics/timeline').length,
        greaterThan(lecturas),
      );
      expect(
        find.textContaining('No se pudieron actualizar las métricas'),
        findsNothing,
      );
      expect(find.text('Revisar'), findsOneWidget);
      expect(kpi(t, 'Ofrendas'), cop(100000));
      await dejarTerminar(t);
    },
  );

  testWidgets('"Reintentar" de un aviso no falla si el panel ya se cerró', (
    t,
  ) async {
    await entrarComoAdmin();
    admin.al(
      'GET',
      '/admin/reports/metrics/timeline',
      (_) => metricas(ofrendas: 70000),
    );
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 300));
    await dejarTerminar(t);

    // Abre con lo guardado y el refresco falla: avisa con Reintentar.
    admin.falla('GET', '/admin/reports/metrics/timeline', status: 500);
    await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 500));
    expect(
      find.textContaining('No se pudieron actualizar las métricas'),
      findsOneWidget,
    );

    // Se cierra el panel (por ejemplo, al pasar al modo hermano) y se toca.
    await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Reintentar'));
    await t.pump();
    expect(t.takeException(), isNull);
    await dejarTerminar(t);
  });

  testWidgets('sin red, deja las cifras y avisa arriba', (t) async {
    await entrarComoAdmin();
    admin.al(
      'GET',
      '/admin/reports/metrics/timeline',
      (_) => metricas(ofrendas: 70000),
    );
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 300));
    await dejarTerminar(t);
    admin.sinRed = true;
    await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 500));
    expect(kpi(t, 'Ofrendas'), cop(70000));
    expect(find.byType(AvisoSinConexion), findsOneWidget);
    await dejarTerminar(t);
  });

  testWidgets('ocultar los montos y el rango se recuerdan', (t) async {
    await entrarComoAdmin();
    admin.al(
      'GET',
      '/admin/reports/metrics/timeline',
      (_) => metricas(ofrendas: 70000),
    );
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.byTooltip('Ocultar los montos'));
    await t.pump();
    expect(kpi(t, 'Ofrendas'), r'$ •••••');
    await t.tap(find.text('Mes anterior'));
    await avanzar(t, const Duration(milliseconds: 300));
    final h = DateTime.now();
    final inicio = DateTime(h.year, h.month - 1, 1);
    expect(
      admin
          .de('GET', '/admin/reports/metrics/timeline')
          .last
          .queryParameters['fromDate'],
      inicio.toIso8601String().substring(0, 10),
    );
    await dejarTerminar(t);

    await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
    await abrir(t);
    await avanzar(t, const Duration(milliseconds: 300));
    expect(kpi(t, 'Ofrendas'), r'$ •••••');
    expect(
      t
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Mes anterior'))
          .selected,
      isTrue,
    );
    await dejarTerminar(t);
  });

  group('ajustarMetricas', () {
    final base = MetricsTimeline(
      offerings: [TimelinePoint(month: '2026-11', total: 100)],
      expenses: [],
      attendance: [],
      byChurch: [],
    );
    Report informe(String iglesia, DateTime inicio, num total) => Report(
      id: 'x',
      churchId: iglesia,
      reportType: ReportType.OFFERINGS,
      title: 't',
      notes: '',
      periodStart: inicio,
      periodEnd: inicio,
      data: {'totalCop': total},
      createdByDisplayName: '',
      createdAt: DateTime.now(),
    );

    test('suma y resta según la iglesia y el día de inicio', () {
      final m = ajustarMetricas(
        base,
        [
          (informe: informe('c1', DateTime.utc(2026, 11, 3), 50), signo: 1),
          (informe: informe('c2', DateTime.utc(2026, 11, 3), 999), signo: 1),
          (informe: informe('c1', DateTime.utc(2026, 10, 3), 999), signo: 1),
          (informe: informe('c1', DateTime.utc(2026, 11, 9), 30), signo: -1),
        ],
        iglesiaId: 'c1',
        desde: DateTime(2026, 11, 1),
        hasta: DateTime(2026, 11, 30),
      );
      expect(m.offerings.single.total, 120);
    });

    test('un mes que queda en cero sale del gráfico', () {
      final m = ajustarMetricas(
        base,
        [(informe: informe('c1', DateTime.utc(2026, 11, 3), 100), signo: -1)],
        iglesiaId: null,
        desde: DateTime(2026, 11, 1),
        hasta: DateTime(2026, 11, 30),
      );
      expect(m.offerings, isEmpty);
    });
  });
}
