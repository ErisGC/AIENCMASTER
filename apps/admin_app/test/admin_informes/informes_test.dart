// Informes del modo administración: lista con memoria del teléfono, informes
// que aparecen al instante, documentos que suben por detrás y eliminaciones
// que se deshacen exactas si el servidor no las acepta.
import 'package:admin_app/core/api/api_client.dart';
import 'package:admin_app/core/models/domain.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/core/widgets/gem_widgets.dart';
import 'package:admin_app/features/reports/informes_en_curso.dart';
import 'package:admin_app/features/reports/new_report_screen.dart';
import 'package:admin_app/features/reports/reports_screen.dart';
import 'package:admin_app/member/member_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../soporte/arnes.dart';

Map<String, dynamic> informeJson(
  String id, {
  String titulo = 'Ofrendas noviembre',
  String tipo = 'OFFERINGS',
  String inicio = '2026-11-01T00:00:00.000Z',
  String fin = '2026-11-30T00:00:00.000Z',
  num total = 100000,
  List<Map<String, dynamic>> docs = const [],
  String createdAt = '2026-11-30T10:00:00.000Z',
}) => {
  'id': id,
  'churchId': 'c1',
  'reportType': tipo,
  'title': titulo,
  'notes': '',
  'periodStart': inicio,
  'periodEnd': fin,
  'data': {'totalCop': total},
  'createdByDisplayName': 'Cuenta de Prueba',
  'createdAt': createdAt,
  'church': {'name': 'Betania'},
  'documents': docs,
};

Map<String, dynamic> docJson(String id, {String nombre = 'recibo.pdf'}) => {
  'id': id,
  'fileName': nombre,
  'mimeType': 'application/pdf',
  'kind': 'pdf',
  'sizeBytes': 2048,
  'uploadedByAdminAccountId': 'cuenta-1',
  'uploadedByDisplayName': 'Cuenta de Prueba',
  'createdAt': '2026-11-30T10:00:00.000Z',
};

Map<String, dynamic> pagina(List<Map<String, dynamic>> items, {int? total}) => {
  'items': items,
  'total': total ?? items.length,
};

BorradorInforme borrador({
  String titulo = 'Ofrendas diciembre',
  num total = 50000,
  bool soloDocumento = false,
  List<ArchivoInforme> archivos = const [],
}) => BorradorInforme(
  tipo: ReportType.OFFERINGS,
  iglesiaId: 'c1',
  iglesiaNombre: 'Betania',
  titulo: titulo,
  desde: DateTime(2026, 12, 1),
  hasta: DateTime(2026, 12, 31),
  soloDocumento: soloDocumento,
  datos: soloDocumento ? const {'documentOnly': true} : {'totalCop': total},
  campos: {'totalCop': '$total'},
  archivos: archivos,
);

/// Unos cuadros para que lleguen las preferencias y lo guardado.
Future<void> pocosCuadros(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

MarcaPendiente marcaDeTexto(WidgetTester t, String texto) => t.widget(
  find
      .ancestor(of: find.text(texto), matching: find.byType(MarcaPendiente))
      .first,
);

MarcaPendiente marcaDeFila(WidgetTester t, String id) => t.widget(
  find
      .descendant(
        of: find.byKey(ValueKey(id)),
        matching: find.byType(MarcaPendiente),
      )
      .first,
);

double arriba(WidgetTester t, String texto) =>
    t.getTopLeft(find.text(texto)).dy;

void main() {
  final admin = ServidorFalso();
  late void Function(BorradorInforme) abrirEditorOriginal;
  late Future<List<ReportDocument>> Function(String, ArchivoInforme)
  subirOriginal;

  setUpAll(() async {
    await prepararApp(admin: admin);
    abrirEditorOriginal = InformesEnCurso.abrirEditor;
    subirOriginal = InformesEnCurso.subirArchivo;
  });

  setUp(() async {
    admin.limpiar();
    Sincronia.I.reiniciar();
    InformesEnCurso.I.reiniciar();
    InformesEnCurso.abrirEditor = abrirEditorOriginal;
    InformesEnCurso.subirArchivo = subirOriginal;
    // "Revisar" solo abre el formulario en el modo administración.
    Locator.modo.mode = AppMode.admin;
    SharedPreferences.setMockInitialValues({});
    // Sin cuenta abierta: cada prueba la abre dentro de su reloj falso (un
    // futuro creado aquí, fuera de él, se quedaría esperando para siempre).
    await CacheLocal.admin.olvidar();
    admin.al(
      'GET',
      '/admin/churches',
      (_) => [
        {'id': 'c1', 'name': 'Betania', 'city': 'Valledupar'},
      ],
    );
  });

  Widget pantalla() => envolver(const Scaffold(body: ReportsScreen()));

  group('Lista', () {
    testWidgets(
      'la primera vez muestra la silueta; la segunda abre con lo guardado',
      (t) async {
        await entrarComoAdmin();
        var version = 1;
        admin.al(
          'GET',
          '/admin/reports',
          (_) => pagina([informeJson('r1', titulo: 'Ofrendas v$version')]),
          demora: const Duration(seconds: 2),
        );
        await t.pumpWidget(pantalla());
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byType(Esqueleto), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ReportsScreen),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
          reason: 'nada de rueda en el centro',
        );
        await avanzar(t, const Duration(seconds: 2));
        expect(find.text('Ofrendas v1'), findsOneWidget);
        await dejarTerminar(t);

        version = 2;
        await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
        await t.pumpWidget(pantalla());
        await pocosCuadros(t);
        expect(
          find.text('Ofrendas v1'),
          findsOneWidget,
          reason: 'lo guardado se ve al instante',
        );
        expect(find.byType(Esqueleto), findsNothing);
        expect(indicadorGirando(), isTrue, reason: 'la esquina avisa');
        await avanzar(t, const Duration(seconds: 2));
        expect(find.text('Ofrendas v2'), findsOneWidget);
        await dejarTerminar(t);
      },
    );

    testWidgets('sin red, deja lo guardado y avisa arriba', (t) async {
      await entrarComoAdmin();
      admin.al(
        'GET',
        '/admin/reports',
        (_) => pagina([informeJson('r1', titulo: 'Guardado')]),
      );
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 300));
      await dejarTerminar(t);

      admin.sinRed = true;
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.text('Guardado'), findsOneWidget);
      expect(find.byType(AvisoSinConexion), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('los filtros se recuerdan para la próxima vez', (t) async {
      await entrarComoAdmin();
      admin.al('GET', '/admin/reports', (_) => pagina([]));
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.text('Gasto / egreso'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(
        admin.de('GET', '/admin/reports').last.queryParameters['reportType'],
        'EXPENSES',
      );
      await dejarTerminar(t);

      admin.pedidos.clear();
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 300));
      expect(
        admin.de('GET', '/admin/reports').first.queryParameters['reportType'],
        'EXPENSES',
      );
      await dejarTerminar(t);
    });

    testWidgets('si "Cargar más" falla, lo dice (antes quedaba mudo)', (
      t,
    ) async {
      await entrarComoAdmin();
      admin.al(
        'GET',
        '/admin/reports',
        (_) => pagina([informeJson('r1', titulo: 'Primero')], total: 2),
      );
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 300));
      admin.falla('GET', '/admin/reports', status: 500, veces: 1);
      await t.tap(find.text('Cargar más (1 restantes)'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(
        find.textContaining('No se pudieron cargar más informes'),
        findsOneWidget,
      );
      expect(find.text('Primero'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('un filtro que nunca cargó no dice que está vacío al reintentar', (
      t,
    ) async {
      await entrarComoAdmin();
      admin.al(
        'GET',
        '/admin/reports',
        (_) => pagina([informeJson('r1', titulo: 'Primero')]),
      );
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 300));
      await dejarTerminar(t);

      admin.falla(
        'GET',
        '/admin/reports',
        status: 500,
        demora: const Duration(milliseconds: 400),
      );
      final error = find.byWidgetPredicate(
        (w) => w is GemListMessage && w.isError,
      );
      await t.tap(find.text('Gasto / egreso'));
      await avanzar(t, const Duration(milliseconds: 600));
      expect(error, findsOneWidget);
      expect(find.text('Primero'), findsNothing, reason: 'era de otro filtro');

      await t.tap(find.text('Reintentar'));
      await t.pump(const Duration(milliseconds: 100));
      expect(
        find.textContaining('No hay informes para este filtro'),
        findsNothing,
        reason: 'mientras reintenta todavía no se sabe',
      );
      await avanzar(t, const Duration(milliseconds: 600));
      expect(
        find.textContaining('No hay informes para este filtro'),
        findsNothing,
        reason: 'ese filtro nunca cargó',
      );
      expect(error, findsOneWidget, reason: 'sigue el error con Reintentar');
      await dejarTerminar(t);
    });

    testWidgets('"Reintentar" de un aviso no falla si ya se salió de Informes', (
      t,
    ) async {
      await entrarComoAdmin();
      admin.al(
        'GET',
        '/admin/reports',
        (_) => pagina([informeJson('r1', titulo: 'Guardado')]),
      );
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 300));
      await dejarTerminar(t);

      // Abre con lo guardado y el refresco falla: avisa con Reintentar.
      admin.falla('GET', '/admin/reports', status: 500);
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 600));
      expect(
        find.textContaining('No se pudo actualizar la lista de informes'),
        findsOneWidget,
      );

      // Se sale de Informes con el aviso todavía abajo y se toca.
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      await t.pump(const Duration(milliseconds: 300));
      final lecturas = admin.de('GET', '/admin/reports').length;
      await t.tap(find.text('Reintentar'));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(admin.de('GET', '/admin/reports').length, lecturas);
      await dejarTerminar(t);
    });
  });

  group('Crear', () {
    testWidgets('aparece enseguida como pendiente y se confirma', (t) async {
      await entrarComoAdmin();
      admin.al(
        'GET',
        '/admin/reports',
        (_) => pagina([informeJson('r1', titulo: 'Viejo')]),
      );
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 300));
      await dejarTerminar(t);

      final nuevo = informeJson(
        'r2',
        titulo: 'Ofrendas diciembre',
        inicio: '2026-12-01T00:00:00.000Z',
        fin: '2026-12-31T00:00:00.000Z',
      );
      admin.al(
        'POST',
        '/admin/reports',
        (_) => nuevo,
        demora: const Duration(seconds: 2),
      );
      admin.al(
        'GET',
        '/admin/reports',
        (_) => pagina([nuevo, informeJson('r1', titulo: 'Viejo')]),
      );
      final antes = Locator.reports.cambios.value;

      InformesEnCurso.I.crear(borrador());
      await t.pump();
      expect(find.text('Ofrendas diciembre'), findsOneWidget);
      expect(find.text('Guardando…'), findsOneWidget);
      expect(marcaDeTexto(t, 'Ofrendas diciembre').pendiente, isTrue);
      expect(
        arriba(t, 'Ofrendas diciembre') < arriba(t, 'Viejo'),
        isTrue,
        reason: 'va en su mes, arriba del anterior',
      );
      await t.pump(const Duration(milliseconds: 300));
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(admin.de('POST', '/admin/reports'), hasLength(1));
      expect(find.text('Guardando…'), findsNothing);
      expect(marcaDeTexto(t, 'Ofrendas diciembre').pendiente, isFalse);
      expect(
        Locator.reports.cambios.value,
        antes + 1,
        reason: 'Métricas e Informes se enteran',
      );
      await dejarTerminar(t);
      expect(
        find.text('Ofrendas diciembre'),
        findsOneWidget,
        reason: 'al refrescar no se duplica',
      );
    });

    testWidgets(
      'si el servidor lo rechaza, se quita y "Revisar" trae lo escrito',
      (t) async {
        await entrarComoAdmin();
        admin.al('GET', '/admin/reports', (_) => pagina([]));
        await t.pumpWidget(pantalla());
        await avanzar(t, const Duration(milliseconds: 300));
        await dejarTerminar(t);
        final lecturas = admin.de('GET', '/admin/reports').length;

        BorradorInforme? reabierto;
        InformesEnCurso.abrirEditor = (b) => reabierto = b;
        admin.falla(
          'POST',
          '/admin/reports',
          status: 400,
          demora: const Duration(seconds: 1),
        );
        InformesEnCurso.I.crear(borrador(titulo: 'Gasto rechazado'));
        await t.pump();
        expect(find.text('Gasto rechazado'), findsOneWidget);

        await avanzar(t, const Duration(seconds: 1));
        expect(find.text('Gasto rechazado'), findsNothing);
        expect(
          find.text(
            'No se guardó el informe «Gasto rechazado». Datos inválidos.',
          ),
          findsOneWidget,
        );
        expect(
          admin.de('GET', '/admin/reports').length,
          lecturas,
          reason: 'un rechazo claro no necesita refrescar',
        );
        await t.pump(const Duration(milliseconds: 500));
        await t.tap(find.text('Revisar'));
        expect(reabierto?.titulo, 'Gasto rechazado');
        expect(reabierto?.campos['totalCop'], '50000');
        await dejarTerminar(t);
      },
    );

    testWidgets('si no se sabe si se guardó, la lista se refresca sola', (
      t,
    ) async {
      await entrarComoAdmin();
      admin.al('GET', '/admin/reports', (_) => pagina([]));
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 300));
      await dejarTerminar(t);

      admin.falla('POST', '/admin/reports', status: 502);
      // El servidor sí alcanzó a guardarlo.
      admin.al(
        'GET',
        '/admin/reports',
        (_) => pagina([informeJson('r9', titulo: 'Quedó guardado')]),
      );
      InformesEnCurso.I.crear(borrador(titulo: 'Quedó guardado'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Quedó guardado'), findsOneWidget);
      expect(InformesEnCurso.I.creaciones, isEmpty);
      await dejarTerminar(t);
    });

    testWidgets(
      'si el refresco también falla, el aviso con "Revisar" no se tapa',
      (t) async {
        await entrarComoAdmin();
        admin.al(
          'GET',
          '/admin/reports',
          (_) => pagina([informeJson('r1', titulo: 'Viejo')]),
        );
        await t.pumpWidget(pantalla());
        await avanzar(t, const Duration(milliseconds: 300));
        await dejarTerminar(t);
        final lecturas = admin.de('GET', '/admin/reports').length;

        BorradorInforme? reabierto;
        InformesEnCurso.abrirEditor = (b) => reabierto = b;
        // El servidor se está reiniciando: todo responde 502.
        admin.falla(
          'POST',
          '/admin/reports',
          status: 502,
          demora: const Duration(milliseconds: 300),
        );
        admin.falla('GET', '/admin/reports', status: 502);
        InformesEnCurso.I.crear(borrador(titulo: 'Con montos'));
        await avanzar(t, const Duration(milliseconds: 900));
        expect(
          admin.de('GET', '/admin/reports').length,
          greaterThan(lecturas),
          reason: 'sí intenta ver si quedó guardado',
        );
        expect(
          find.textContaining('No se pudo actualizar la lista de informes'),
          findsNothing,
        );
        expect(
          find.textContaining('No se guardó el informe «Con montos»'),
          findsOneWidget,
        );
        expect(find.text('Viejo'), findsOneWidget, reason: 'lo que se veía');
        await t.tap(find.text('Revisar'));
        expect(reabierto?.titulo, 'Con montos');
        await dejarTerminar(t);
      },
    );

    testWidgets('el formulario se cierra al guardar y vuelve con lo escrito', (
      t,
    ) async {
      await entrarComoAdmin();
      admin.al(
        'POST',
        '/admin/reports',
        (_) => informeJson('r5', titulo: 'Desde el formulario'),
        demora: const Duration(seconds: 2),
      );
      admin.al('GET', '/admin/reports', (_) => pagina([]));
      final b = borrador(titulo: 'Desde el formulario', total: 75000);
      await t.pumpWidget(
        envolver(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<bool>(
                      builder: (_) => NewReportScreen(borrador: b),
                    ),
                  ),
                  child: const Text('Abrir'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Abrir'));
      await avanzar(t, const Duration(milliseconds: 600));
      expect(
        find.widgetWithText(TextField, 'Desde el formulario'),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextField, '75000'), findsOneWidget);

      await t.ensureVisible(find.text('Guardar informe'));
      await t.tap(find.text('Guardar informe'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(
        find.byType(NewReportScreen),
        findsNothing,
        reason: 'no espera al servidor',
      );
      expect(InformesEnCurso.I.creaciones.single.creando, isTrue);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(seconds: 2));
      expect(InformesEnCurso.I.creaciones.single.creando, isFalse);
      final cuerpo = admin.de('POST', '/admin/reports').single.data as Map;
      expect(cuerpo['title'], 'Desde el formulario');
      expect((cuerpo['data'] as Map)['totalCop'], 75000);
      await dejarTerminar(t);
    });
  });

  group('"Revisar" con la app bloqueada', () {
    late List<BorradorInforme> reabiertos;

    /// Un informe que el servidor rechaza, con su aviso a la vista.
    Future<void> rechazarUno(WidgetTester t) async {
      await entrarComoAdmin();
      admin.al('GET', '/admin/reports', (_) => pagina([]));
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 300));
      reabiertos = [];
      InformesEnCurso.abrirEditor = reabiertos.add;
      admin.falla('POST', '/admin/reports', status: 400);
      InformesEnCurso.I.crear(borrador(titulo: 'Diezmos'));
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.text('Revisar'), findsOneWidget);
    }

    testWidgets('no abre el formulario encima del bloqueo; sí al desbloquear', (
      t,
    ) async {
      await rechazarUno(t);
      await Locator.authState.lock();
      await t.tap(find.text('Revisar'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(reabiertos, isEmpty, reason: 'con la app bloqueada no se abre');

      await Locator.authState.unlock();
      await avanzar(t, const Duration(milliseconds: 300));
      expect(reabiertos.single.titulo, 'Diezmos');
      expect(reabiertos.single.campos['totalCop'], '50000');
      await dejarTerminar(t);
    });

    testWidgets('si entra otra cuenta, el borrador se olvida', (t) async {
      await rechazarUno(t);
      await Locator.authState.lock();
      await t.tap(find.text('Revisar'));
      await avanzar(t, const Duration(milliseconds: 300));
      await Locator.authState.onLoginSuccess(cuentaDePrueba(id: 'cuenta-2'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(reabiertos, isEmpty);

      // Aunque después vuelva la primera cuenta.
      await Locator.authState.onLoginSuccess(cuentaDePrueba());
      await avanzar(t, const Duration(milliseconds: 300));
      expect(reabiertos, isEmpty);
      await dejarTerminar(t);
    });

    testWidgets('en el modo hermano espera a volver a administración', (
      t,
    ) async {
      await rechazarUno(t);
      await Locator.modo.set(AppMode.member);
      await t.tap(find.text('Revisar'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(reabiertos, isEmpty);

      await Locator.modo.set(AppMode.admin);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(reabiertos.single.titulo, 'Diezmos');
      await dejarTerminar(t);
    });
  });

  group('Documentos', () {
    testWidgets(
      'suben después del informe; si uno falla se reintenta sin rehacerlo',
      (t) async {
        await entrarComoAdmin();
        final nuevo = informeJson(
          'r2',
          titulo: 'Con recibo',
          inicio: '2026-12-01T00:00:00.000Z',
          fin: '2026-12-31T00:00:00.000Z',
        );
        admin.al('GET', '/admin/reports', (_) => pagina([]));
        await t.pumpWidget(pantalla());
        await avanzar(t, const Duration(milliseconds: 300));
        admin.al(
          'POST',
          '/admin/reports',
          (_) => nuevo,
          demora: const Duration(milliseconds: 500),
        );
        // El servidor de la lista no sabe del documento: lo pone la app.
        admin.al('GET', '/admin/reports', (_) => pagina([nuevo]));
        var intentos = 0;
        final ids = <String>[];
        InformesEnCurso.subirArchivo = (id, a) async {
          intentos++;
          ids.add(id);
          await Future<void>.delayed(const Duration(seconds: 1));
          if (intentos == 1) throw ApiException(500, 'Error del servidor.');
          return [ReportDocument.fromJson(docJson('d1', nombre: a.name))];
        };

        InformesEnCurso.I.crear(
          borrador(
            titulo: 'Con recibo',
            archivos: const [
              (path: '/tmp/recibo.pdf', name: 'recibo.pdf', size: 2048),
            ],
          ),
        );
        await t.pump();
        expect(find.text('Subiendo 1 documento…'), findsOneWidget);
        await avanzar(t, const Duration(milliseconds: 600));
        expect(find.text('Guardando…'), findsNothing);
        expect(find.text('Subiendo 1 documento…'), findsOneWidget);

        await avanzar(t, const Duration(seconds: 1));
        expect(
          find.text('1 documento sin subir. Toca para reintentar.'),
          findsOneWidget,
        );
        expect(
          find.text('No se subió «recibo.pdf». Error del servidor.'),
          findsOneWidget,
        );

        // El aviso termina de entrar antes de tocarlo.
        await t.pump(const Duration(milliseconds: 500));
        await t.tap(find.text('Reintentar'));
        await t.pump();
        expect(find.text('Subiendo 1 documento…'), findsOneWidget);
        await avanzar(t, const Duration(seconds: 1));
        expect(find.text('1 documento'), findsOneWidget);
        expect(
          admin.de('POST', '/admin/reports'),
          hasLength(1),
          reason: 'el informe no se vuelve a crear',
        );
        expect(intentos, 2);
        expect(ids, ['r2', 'r2'], reason: 'siempre al mismo informe');
        await dejarTerminar(t);
      },
    );

    group('entregado solo como documento', () {
      final soloPdf = {
        ...informeJson(
          'r2',
          titulo: 'Solo PDF',
          inicio: '2026-12-01T00:00:00.000Z',
          fin: '2026-12-31T00:00:00.000Z',
        ),
        'data': {'documentOnly': true},
      };
      const archivos = [
        (path: '/tmp/acta.pdf', name: 'acta.pdf', size: 2048),
        (path: '/tmp/anexo.pdf', name: 'anexo.pdf', size: 1024),
      ];
      late int intentos;

      /// Lista abierta, el informe se crea y ningún documento sube.
      Future<void> crearSinQueSuba(WidgetTester t) async {
        await entrarComoAdmin();
        admin.al('GET', '/admin/reports', (_) => pagina([]));
        await t.pumpWidget(pantalla());
        await avanzar(t, const Duration(milliseconds: 300));
        admin.al(
          'POST',
          '/admin/reports',
          (_) => soloPdf,
          demora: const Duration(milliseconds: 300),
        );
        // Al refrescar, el servidor ya lo lista (sin documentos).
        admin.al('GET', '/admin/reports', (_) => pagina([soloPdf]));
        intentos = 0;
        InformesEnCurso.subirArchivo = (id, a) async {
          intentos++;
          await Future<void>.delayed(const Duration(milliseconds: 500));
          throw ApiException(500, 'Error del servidor.');
        };
        InformesEnCurso.I.crear(
          borrador(titulo: 'Solo PDF', soloDocumento: true, archivos: archivos),
        );
        // Se crea a los 300 ms y la subida falla a los 800 ms.
        await avanzar(t, const Duration(milliseconds: 900));
      }

      testWidgets(
        'si el documento no sube, el informe se retira y "Revisar" trae los archivos',
        (t) async {
          admin.al(
            'DELETE',
            '/admin/reports/r2',
            (_) => {'deleted': true},
            demora: const Duration(milliseconds: 500),
          );
          BorradorInforme? reabierto;
          InformesEnCurso.abrirEditor = (b) => reabierto = b;
          await crearSinQueSuba(t);
          expect(
            find.text(
              'No se guardó el informe «Solo PDF» porque «acta.pdf» no se '
              'pudo subir. Error del servidor.',
            ),
            findsOneWidget,
          );
          expect(admin.de('DELETE', '/admin/reports/r2'), hasLength(1));

          await avanzar(t, const Duration(milliseconds: 800));
          expect(
            find.text('Solo PDF'),
            findsNothing,
            reason: 'no queda en la lista como entregado y vacío',
          );
          expect(intentos, 1, reason: 'el que esperaba turno ya no se sube');
          expect(InformesEnCurso.I.informeQuitado('r2'), isTrue);
          expect(
            InformesEnCurso.I
                .movimientos(-1)
                .fold<int>(0, (a, m) => a + m.signo),
            0,
            reason: 'las métricas no cuentan un informe que no quedó',
          );

          await t.tap(find.text('Revisar'));
          expect(reabierto?.titulo, 'Solo PDF');
          expect(reabierto?.soloDocumento, isTrue);
          expect(reabierto?.archivos.map((a) => a.name), [
            'acta.pdf',
            'anexo.pdf',
          ]);
          await dejarTerminar(t);
        },
      );

      testWidgets(
        'si tampoco se puede retirar, vuelve con sus documentos sin subir',
        (t) async {
          admin.falla(
            'DELETE',
            '/admin/reports/r2',
            status: 403,
            demora: const Duration(milliseconds: 500),
          );
          await crearSinQueSuba(t);
          await avanzar(t, const Duration(milliseconds: 800));
          expect(find.text('Solo PDF'), findsOneWidget);
          expect(
            find.text('2 documentos sin subir. Toca para reintentar.'),
            findsOneWidget,
          );
          expect(InformesEnCurso.I.informeQuitado('r2'), isFalse);

          // En el detalle, los dos esperan con el motivo del que falló.
          await t.tap(find.text('Solo PDF'));
          await avanzar(t, const Duration(milliseconds: 500));
          expect(
            find.text('No se subió. Error del servidor.'),
            findsNWidgets(2),
          );
          await dejarTerminar(t);
        },
      );
    });

    testWidgets('quitar un documento es inmediato y vuelve exacto si falla', (
      t,
    ) async {
      await entrarComoAdmin();
      admin.al(
        'GET',
        '/admin/reports',
        (_) => pagina([
          informeJson(
            'r1',
            titulo: 'Con dos',
            docs: [
              docJson('d1', nombre: 'a.pdf'),
              docJson('d2', nombre: 'b.pdf'),
            ],
          ),
        ]),
      );
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('2 documentos'), findsOneWidget);
      await t.tap(find.text('Con dos'));
      await avanzar(t, const Duration(milliseconds: 500));

      admin.falla(
        'DELETE',
        '/admin/reports/r1/documents/d1',
        status: 403,
        demora: const Duration(seconds: 1),
      );
      await t.tap(
        find.descendant(
          of: find.byKey(const ValueKey('doc-d1')),
          matching: find.byTooltip('Quitar'),
        ),
      );
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.widgetWithText(TextButton, 'Quitar'));
      await t.pump();
      expect(
        t.widget<MarcaPendiente>(find.byKey(const ValueKey('doc-d1'))).borrando,
        isTrue,
      );
      expect(
        find.text('1 documento'),
        findsOneWidget,
        reason: 'la fila de abajo',
      );

      await avanzar(t, const Duration(seconds: 1));
      expect(
        t.widget<MarcaPendiente>(find.byKey(const ValueKey('doc-d1'))).borrando,
        isFalse,
      );
      await avanzar(t, const Duration(milliseconds: 300));
      expect(arriba(t, 'a.pdf') < arriba(t, 'b.pdf'), isTrue);
      expect(find.text('2 documentos'), findsOneWidget);
      expect(
        find.text(
          'No se pudo quitar «a.pdf». No tienes permisos para esta acción.',
        ),
        findsOneWidget,
      );
      await dejarTerminar(t);

      // Ahora sí lo acepta.
      admin.al(
        'DELETE',
        '/admin/reports/r1/documents/d1',
        (_) => {'deleted': true},
        demora: const Duration(seconds: 1),
      );
      await t.tap(
        find.descendant(
          of: find.byKey(const ValueKey('doc-d1')),
          matching: find.byTooltip('Quitar'),
        ),
      );
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.widgetWithText(TextButton, 'Quitar'));
      await avanzar(t, const Duration(milliseconds: 1300));
      expect(find.byKey(const ValueKey('doc-d1')), findsNothing);
      expect(find.text('1 documento'), findsOneWidget);
      await dejarTerminar(t);
    });
  });

  group('Eliminar informe', () {
    /// Pantalla alta para ver los tres meses a la vez.
    void pantallaAlta(WidgetTester t) {
      t.view.physicalSize = const Size(800, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }

    Future<void> abrirYEliminar(WidgetTester t, String titulo) async {
      await t.tap(find.text(titulo));
      await avanzar(t, const Duration(milliseconds: 500));
      await t.ensureVisible(find.text('Eliminar informe'));
      await t.tap(find.text('Eliminar informe'));
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.widgetWithText(TextButton, 'Eliminar'));
      await t.pump();
    }

    final tres = [
      informeJson(
        'r3',
        titulo: 'Diciembre',
        inicio: '2026-12-01T00:00:00.000Z',
      ),
      informeJson('r1', titulo: 'Noviembre'),
      informeJson('r0', titulo: 'Octubre', inicio: '2026-10-01T00:00:00.000Z'),
    ];

    testWidgets(
      'se pliega enseguida y vuelve a su lugar si el servidor no deja',
      (t) async {
        pantallaAlta(t);
        await entrarComoAdmin();
        admin.al('GET', '/admin/reports', (_) => pagina(tres));
        await t.pumpWidget(pantalla());
        await avanzar(t, const Duration(milliseconds: 300));
        admin.falla(
          'DELETE',
          '/admin/reports/r1',
          status: 403,
          demora: const Duration(seconds: 1),
        );
        await abrirYEliminar(t, 'Noviembre');
        expect(marcaDeFila(t, 'r1').borrando, isTrue);
        await avanzar(t, const Duration(milliseconds: 400));
        expect(find.text('Noviembre'), findsNothing);

        await avanzar(t, const Duration(seconds: 1));
        expect(marcaDeFila(t, 'r1').borrando, isFalse);
        expect(find.text('Noviembre'), findsOneWidget);
        expect(arriba(t, 'Diciembre') < arriba(t, 'Noviembre'), isTrue);
        expect(arriba(t, 'Noviembre') < arriba(t, 'Octubre'), isTrue);
        expect(
          find.textContaining('No se pudo eliminar el informe «Noviembre»'),
          findsOneWidget,
        );
        await dejarTerminar(t);
      },
    );

    testWidgets('confirmado, sale de la lista y avisa a las métricas', (
      t,
    ) async {
      pantallaAlta(t);
      await entrarComoAdmin();
      admin.al('GET', '/admin/reports', (_) => pagina(tres));
      await t.pumpWidget(pantalla());
      await avanzar(t, const Duration(milliseconds: 300));
      admin.al(
        'DELETE',
        '/admin/reports/r1',
        (_) => {'deleted': true},
        demora: const Duration(seconds: 1),
      );
      // El servidor todavía responde con la lista vieja al refrescar.
      final antes = Locator.reports.cambios.value;
      await abrirYEliminar(t, 'Noviembre');
      await avanzar(t, const Duration(milliseconds: 1500));
      expect(Locator.reports.cambios.value, antes + 1);
      expect(
        find.text('Noviembre'),
        findsNothing,
        reason: 'lo borrado no reaparece aunque llegue algo viejo',
      );
      await dejarTerminar(t);
    });
  });
}
