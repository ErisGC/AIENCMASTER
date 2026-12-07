import 'package:admin_app/core/services/monitoring_service.dart';
import 'package:admin_app/core/theme/app_theme.dart';
import 'package:admin_app/core/theme/gem_palette.dart';
import 'package:admin_app/features/monitoring/monitoring_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

/// Servicio falso: no toca la red y anota lo que le piden.
class _Falso extends MonitoringService {
  _Falso({this.fallar = false}) : super(null);

  final bool fallar;
  final pedidosResumen = <(DateTime, DateTime)>[];
  final filtros = <MonFiltro>[];

  @override
  Future<MonOverview> overview({
    required DateTime from,
    required DateTime to,
  }) async {
    pedidosResumen.add((from, to));
    if (fallar) throw StateError('sin red');
    final hoy = DateTime.now();
    String dia(int atras) => diaApi(hoy.subtract(Duration(days: atras)));
    return MonOverview.fromJson({
      'desde': dia(29),
      'hasta': dia(0),
      'dias': [dia(2), dia(1), dia(0)],
      'categorias': [
        {'clave': 'anuncios', 'etiqueta': 'Anuncios', 'total': 12},
        {'clave': 'eventos', 'etiqueta': 'Eventos', 'total': 0},
      ],
      'totales': {
        'acciones': 120,
        'cambios': 80,
        'ingresos': 20,
        'fallidos': 3,
        'adminsConActividad': 2,
        'enLinea': 1,
        'alertas': 1,
      },
      'serie': [
        {'dia': dia(2), 'total': 3, 'cambios': 2, 'ingresos': 1, 'fallidos': 0},
        {'dia': dia(1), 'total': 5, 'cambios': 4, 'ingresos': 0, 'fallidos': 1},
        {'dia': dia(0), 'total': 2, 'cambios': 1, 'ingresos': 1, 'fallidos': 0},
      ],
      'mapaCalor': [
        [0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 2],
      ],
      'admins': [
        {
          'id': 'a1',
          'username': 'pastor',
          'displayName': 'Pastor Juan',
          'role': 'ADMIN',
          'isActive': true,
          'estado': 'reciente',
          'ultimaActividad': hoy.toUtc().toIso8601String(),
          'iglesias': [
            {'id': 'i1', 'name': 'IGLESIA EMAÚS'},
          ],
          'permisos': {'globales': [], 'porIglesia': 3},
          'dispositivos': {'total': 1, 'activos': 1, 'web': 0, 'app': 1},
          'totales': {
            'acciones': 9,
            'cambios': 7,
            'ingresos': 2,
            'fallidos': 0,
          },
          'porCategoria': {'anuncios': 7},
          'serie': [1, 5, 3],
          'ultimaAccion': {
            'actionType': 'ANNOUNCEMENT_CREATED',
            'etiqueta': 'Publicó un anuncio',
            'descripcion': 'Culto de jóvenes',
            'categoria': 'anuncios',
            'createdAt': hoy.toUtc().toIso8601String(),
          },
          'ips': 1,
        },
      ],
      'alertas': [
        {
          'id': 'f1',
          'nivel': 'alta',
          'tipo': 'fallidos_repetidos',
          'titulo': '3 intentos fallidos de @diacono',
          'detalle': 'Contraseña equivocada tres veces.',
          'adminId': null,
          'createdAt': hoy.toUtc().toIso8601String(),
        },
      ],
    });
  }

  @override
  Future<MonTimeline> timeline({
    required DateTime from,
    required DateTime to,
    MonFiltro filtro = const MonFiltro(),
    String? antes,
    int limite = 50,
  }) async {
    filtros.add(filtro);
    return MonTimeline.fromJson({
      'items': [
        {
          'id': 'e1',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'actionType': 'ANNOUNCEMENT_CREATED',
          'etiqueta': 'Publicó un anuncio',
          'categoria': 'anuncios',
          'descripcion': 'Culto de jóvenes del sábado',
          'actor': {
            'id': 'a1',
            'displayName': 'Pastor Juan',
            'username': 'pastor',
            'role': 'ADMIN',
          },
          'dispositivo': {'id': 'd1', 'nombre': 'Redmi Note', 'tipo': 'APP'},
          'ip': '1.2.3.4',
          'alerta': false,
        },
      ],
      'siguiente': null,
    });
  }
}

Future<void> _montar(WidgetTester tester, _Falso srv) async {
  // Pantalla alta para que la lista construya todo sin desplazarse.
  tester.view.physicalSize = const Size(900, 7000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(GemColors.light),
      home: MonitoringScreen(servicio: srv),
    ),
  );
  // Hay animaciones que se repiten (el punto de "en línea"), así que no se
  // espera a que todo quede quieto: basta con dejar pasar unos cuadros.
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('es');
  });

  testWidgets('muestra cifras, cuentas, alertas, gráficos y registro', (
    tester,
  ) async {
    final srv = _Falso();
    await _montar(tester, srv);

    expect(srv.pedidosResumen, hasLength(1));
    final (desde, hasta) = srv.pedidosResumen.single;
    // Por defecto, los últimos 30 días contando hoy.
    expect(hasta.difference(desde).inDays, 29);

    expect(find.text('Monitoreo'), findsOneWidget);
    expect(find.text('EN LÍNEA AHORA'), findsOneWidget);
    expect(find.text('INTENTOS FALLIDOS'), findsOneWidget);
    expect(find.text('Pastor Juan'), findsWidgets);
    expect(find.text('3 intentos fallidos de @diacono'), findsOneWidget);
    expect(find.text('Actividad por día'), findsOneWidget);
    expect(find.text('Cuándo se trabaja'), findsOneWidget);
    expect(find.text('En qué se trabaja'), findsOneWidget);
    expect(find.text('Anuncios'), findsWidgets);
    expect(find.text('Registro'), findsOneWidget);
    expect(find.textContaining('Culto de jóvenes del sábado'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('el filtro "Solo alertas" vuelve a pedir el registro', (
    tester,
  ) async {
    final srv = _Falso();
    await _montar(tester, srv);
    expect(srv.filtros, hasLength(1));
    expect(srv.filtros.single.soloAlertas, isFalse);

    await tester.tap(find.text('Solo alertas'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(srv.filtros.last.soloAlertas, isTrue);
  });

  testWidgets('cambiar el rango vuelve a pedir el resumen', (tester) async {
    final srv = _Falso();
    await _montar(tester, srv);
    await tester.tap(find.text('7 días'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(srv.pedidosResumen, hasLength(2));
    final (desde, hasta) = srv.pedidosResumen.last;
    expect(hasta.difference(desde).inDays, 6);
  });

  testWidgets('si el servidor falla lo dice sin romper la pantalla', (
    tester,
  ) async {
    await _montar(tester, _Falso(fallar: true));
    expect(
      find.text('No se pudo completar la operación. Intenta de nuevo.'),
      findsOneWidget,
    );
    expect(find.text('EN LÍNEA AHORA'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
