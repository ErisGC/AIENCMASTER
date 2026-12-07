// Iglesias: la lista sale al instante, la edición se pinta con lo que ya se
// sabe, Guardar cierra enseguida y la tarjeta cambia, y activar/desactivar es
// inmediato pero nunca deja la iglesia al revés de lo pedido.
import 'dart:io';

import 'package:admin_app/core/models/domain.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/core/widgets/gem_widgets.dart';
import 'package:admin_app/features/churches/church_edit_screen.dart';
import 'package:admin_app/features/churches/churches_screen.dart';
import 'package:admin_app/features/churches/iglesias_almacen.dart';
import 'package:admin_app/features/churches/lista_viva.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../soporte/arnes.dart';

Map<String, dynamic> iglesia(String id, String nombre, {bool activa = true, String ciudad = 'Valledupar'}) => {
      'id': id,
      'name': nombre,
      'city': ciudad,
      'address': 'Calle 1',
      'avgAttendance': 80,
      'isActive': activa,
    };

const _seg = Duration(seconds: 1);

Widget _app() => envolverConRutas(
      const Scaffold(body: ChurchesScreen()),
      rutas: [
        GoRoute(
          path: '/churches/:id/edit',
          builder: (_, s) => ChurchEditScreen(churchId: s.pathParameters['id']!),
        ),
      ],
    );

void main() {
  // Si algo se queda esperando, que falle pronto y no a los diez minutos.
  (TestWidgetsFlutterBinding.ensureInitialized() as AutomatedTestWidgetsFlutterBinding)
      .defaultTestTimeout = const Timeout(Duration(seconds: 60));
  final admin = ServidorFalso();

  setUpAll(() async {
    await prepararApp(admin: admin);
    lectorDeArchivos = (ruta, nombre) async =>
        MultipartFile.fromBytes(const [1, 2, 3], filename: nombre);
  });

  setUp(() {
    admin.limpiar();
    Sincronia.I.reiniciar();
    Iglesias.olvidar();
  });

  // La memoria del teléfono se vuelve a abrir dentro de cada prueba: la que
  // quedó abierta en la anterior pertenece a otro reloj falso y esperarla
  // dejaría la primera lectura colgada.
  Future<void> entrar([AdminAccount? cuenta]) async {
    await CacheLocal.admin.olvidar();
    await entrarComoAdmin(cuenta);
  }

  MarcaPendiente marcaDe(WidgetTester t, String texto) => t.widget<MarcaPendiente>(
        find.ancestor(of: find.text(texto), matching: find.byType(MarcaPendiente)),
      );

  String campo(WidgetTester t, String etiqueta) =>
      t.widget<TextField>(find.widgetWithText(TextField, etiqueta)).controller!.text;

  Map<String, String> camposDe(RequestOptions o) =>
      {for (final f in (o.data as FormData).fields) f.key: f.value};

  testWidgets('la segunda vez la lista se ve al instante y la esquina gira', (t) async {
    await entrar();
    var nombre = 'Betania';
    admin.al('GET', '/admin/churches', (_) => [iglesia('c1', nombre)], demora: _seg);
    await t.pumpWidget(envolver(const Scaffold(body: ChurchesScreen())));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.byType(Esqueleto), findsOneWidget);
    await avanzar(t, _seg);
    expect(find.text('Betania'), findsOneWidget);
    await dejarTerminar(t);

    await t.pumpWidget(const SizedBox());
    Iglesias.olvidar();
    nombre = 'Betania Central';
    await t.pumpWidget(envolver(const Scaffold(body: ChurchesScreen())));
    await t.pump();
    await t.pump();
    expect(find.text('Betania'), findsOneWidget);
    expect(indicadorGirando(), isTrue);
    await avanzar(t, const Duration(milliseconds: 1100));
    expect(find.text('Betania Central'), findsOneWidget);
    await dejarTerminar(t);
  });

  testWidgets('la edición abierta otra vez sale al instante desde el teléfono', (t) async {
    await entrar();
    var ciudad = 'Valledupar';
    admin.al('GET', '/admin/churches/c1', (_) => iglesia('c1', 'Betania', ciudad: ciudad), demora: _seg);
    await t.pumpWidget(envolver(const ChurchEditScreen(churchId: 'c1')));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.byType(Esqueleto), findsOneWidget, reason: 'sin nada guardado: silueta');
    await avanzar(t, _seg);
    expect(campo(t, 'Ciudad'), 'Valledupar');
    await dejarTerminar(t);

    await t.pumpWidget(const SizedBox());
    Iglesias.olvidar();
    ciudad = 'La Paz';
    await t.pumpWidget(envolver(const ChurchEditScreen(churchId: 'c1')));
    await t.pump();
    await t.pump();
    expect(find.byType(Esqueleto), findsNothing);
    expect(campo(t, 'Ciudad'), 'Valledupar');
    expect(indicadorGirando(), isTrue);
    await avanzar(t, const Duration(milliseconds: 1100));
    expect(campo(t, 'Ciudad'), 'La Paz', reason: 'lo no tocado se pone al día');
    await dejarTerminar(t);
  });

  testWidgets('guardar cierra la edición al instante y la tarjeta muestra lo nuevo', (t) async {
    await entrar();
    admin.al('GET', '/admin/churches', (_) => [iglesia('c1', 'Betania'), iglesia('c2', 'Sion')]);
    // La ficha tarda: la edición no la espera para pintarse.
    admin.al('GET', '/admin/churches/c1', (_) => iglesia('c1', 'Betania'), demora: const Duration(seconds: 2));
    admin.al('PATCH', '/admin/churches/c1', (o) => {...iglesia('c1', camposDe(o)['name']!), 'avgAttendance': 95},
        demora: const Duration(seconds: 2));
    await t.pumpWidget(_app());
    await avanzar(t, const Duration(milliseconds: 200));

    await t.tap(find.text('Betania'));
    await avanzar(t, const Duration(milliseconds: 500));
    expect(find.byType(ChurchEditScreen), findsOneWidget);
    expect(campo(t, 'Nombre'), 'Betania', reason: 'pinta con lo que ya se sabía');
    expect(find.byType(Esqueleto), findsNothing);

    await t.enterText(find.widgetWithText(TextField, 'Nombre'), 'Betania Central');
    await t.enterText(find.widgetWithText(TextField, 'Asistencia promedio (opcional)'), '95');
    await t.ensureVisible(find.text('Guardar cambios'));
    await t.tap(find.text('Guardar cambios'));
    await avanzar(t, const Duration(milliseconds: 500));

    expect(find.byType(ChurchEditScreen), findsNothing, reason: 'no espera al servidor');
    expect(find.text('Betania Central'), findsOneWidget);
    expect(find.text('Asistencia promedio: 95'), findsOneWidget);
    expect(marcaDe(t, 'Betania Central').pendiente, isTrue);
    expect(indicadorGirando(), isTrue);

    await avanzar(t, const Duration(seconds: 2));
    expect(marcaDe(t, 'Betania Central').pendiente, isFalse);
    final patch = admin.de('PATCH', '/admin/churches/c1').single;
    final enviados = camposDe(patch);
    expect(enviados['name'], 'Betania Central');
    expect(enviados['avgAttendance'], '95');
    expect(enviados.containsKey('isActive'), isFalse, reason: 'el estado se guarda aparte, al instante');
    expect(admin.de('GET', '/admin/churches'), hasLength(1), reason: 'no recarga toda la lista');
    await dejarTerminar(t);
  });

  testWidgets('la imagen nueva se ve en la tarjeta mientras se sube', (t) async {
    await entrar();
    admin.al('GET', '/admin/churches', (_) => [iglesia('c1', 'Betania')]);
    admin.al('PATCH', '/admin/churches/c1', (_) => iglesia('c1', 'Betania'), demora: const Duration(seconds: 2));
    await t.pumpWidget(envolver(const Scaffold(body: ChurchesScreen())));
    await avanzar(t, const Duration(milliseconds: 200));
    guardarIglesia(BorradorIglesia(
      id: 'c1',
      nombre: 'Betania',
      ciudad: 'Valledupar',
      direccion: 'Calle 1',
      asistenciaTexto: '80',
      principal: File('C:/tmp/logo.jpg'),
      nombrePrincipal: 'logo.jpg',
    ));
    await t.pump();
    bool conImagenLocal(Widget w) =>
        w is Container &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).image?.image is FileImage;
    expect(find.byWidgetPredicate(conImagenLocal), findsOneWidget);
    await avanzar(t, const Duration(seconds: 2));
    expect(find.byWidgetPredicate(conImagenLocal), findsNothing, reason: 'confirmada, se usa la del servidor');
    final patch = admin.de('PATCH', '/admin/churches/c1').single;
    expect((patch.data as FormData).files.map((f) => f.key), ['mainImage']);
    await dejarTerminar(t);
  });

  testWidgets('guardar rechazado: la tarjeta vuelve y Revisar reabre la edición con lo escrito', (t) async {
    await entrar();
    admin.al('GET', '/admin/churches', (_) => [iglesia('c1', 'Betania')]);
    admin.al('GET', '/admin/churches/c1', (_) => iglesia('c1', 'Betania'));
    admin.falla('PATCH', '/admin/churches/c1', status: 400, demora: _seg);
    await t.pumpWidget(_app());
    await avanzar(t, const Duration(milliseconds: 200));

    await t.tap(find.text('Betania'));
    await avanzar(t, const Duration(milliseconds: 500));
    await t.enterText(find.widgetWithText(TextField, 'Nombre'), 'Betania Central');
    await t.enterText(find.widgetWithText(TextField, 'Ciudad'), 'La Paz');
    await t.ensureVisible(find.text('Guardar cambios'));
    await t.tap(find.text('Guardar cambios'));
    await avanzar(t, const Duration(milliseconds: 500));
    expect(find.text('Betania Central'), findsOneWidget);

    await avanzar(t, _seg);
    expect(find.text('Betania Central'), findsNothing);
    expect(find.text('Betania'), findsOneWidget, reason: 'vuelve a como estaba');
    expect(find.text('Valledupar'), findsOneWidget);
    expect(find.text('No se guardaron los cambios de "Betania Central". Datos inválidos.'), findsOneWidget);

    await t.tap(find.text('Revisar'));
    await avanzar(t, const Duration(milliseconds: 500));
    expect(find.byType(ChurchEditScreen), findsOneWidget);
    expect(campo(t, 'Nombre'), 'Betania Central');
    expect(campo(t, 'Ciudad'), 'La Paz');
    // La ficha que llega del servidor no pisa lo que se está revisando.
    await avanzar(t, const Duration(milliseconds: 300));
    expect(campo(t, 'Nombre'), 'Betania Central');
    await dejarTerminar(t);
  });

  testWidgets('desactivar es inmediato, no se repite mientras se guarda y llega a la lista', (t) async {
    await entrar();
    admin.al('GET', '/admin/churches', (_) => [iglesia('c1', 'Betania')]);
    admin.al('GET', '/admin/churches/c1', (_) => iglesia('c1', 'Betania'));
    admin.al('PATCH', '/admin/churches/c1/toggle', (_) => iglesia('c1', 'Betania', activa: false),
        demora: const Duration(seconds: 2));
    await t.pumpWidget(_app());
    await avanzar(t, const Duration(milliseconds: 200));
    await t.tap(find.text('Betania'));
    await avanzar(t, const Duration(milliseconds: 500));

    await t.ensureVisible(find.text('Marcar como inactiva'));
    await t.tap(find.text('Marcar como inactiva'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.textContaining('Dejará de aparecer en el listado público'), findsOneWidget);
    await t.tap(find.text('Confirmar'));
    await avanzar(t, const Duration(milliseconds: 300));

    expect(find.text('Reactivar iglesia'), findsOneWidget, reason: 'cambia sin esperar');
    final boton = find.ancestor(
      of: find.text('Reactivar iglesia'),
      matching: find.byWidgetPredicate((w) => w is OutlinedButton),
    );
    expect(t.widget<OutlinedButton>(boton).onPressed, isNull, reason: 'invertir dos veces la dejaría al revés');
    final interruptor = t.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(interruptor.value, isFalse);
    expect(interruptor.onChanged, isNull);
    expect(Iglesias.lista.buscar('c1')!.isActive, isFalse, reason: 'la lista también lo ve');
    expect(indicadorGirando(), isTrue);

    await avanzar(t, const Duration(seconds: 2));
    expect(t.widget<OutlinedButton>(boton).onPressed, isNotNull);
    expect(admin.de('PATCH', '/admin/churches/c1/toggle'), hasLength(1));
    expect(Iglesias.lista.pendiente('c1'), isFalse);
    await dejarTerminar(t);

    // De vuelta en la lista, la tarjeta dice INACTIVA.
    Navigator.of(t.element(find.byType(ChurchEditScreen))).maybePop();
    await avanzar(t, const Duration(milliseconds: 500));
    expect(find.text('INACTIVA'), findsOneWidget);
    await dejarTerminar(t);
  });

  testWidgets('si ya estaba como se pidió (un intento anterior sí llegó), no se invierte', (t) async {
    await entrar();
    admin.al('GET', '/admin/churches/c1', (_) => iglesia('c1', 'Betania'), veces: 1);
    await t.pumpWidget(envolver(const ChurchEditScreen(churchId: 'c1')));
    await avanzar(t, const Duration(milliseconds: 300));
    // Ahora el servidor ya la tiene inactiva.
    admin.al('GET', '/admin/churches/c1', (_) => iglesia('c1', 'Betania', activa: false));
    await t.ensureVisible(find.text('Marcar como inactiva'));
    await t.tap(find.text('Marcar como inactiva'));
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Confirmar'));
    await avanzar(t, const Duration(milliseconds: 500));
    expect(admin.de('PATCH', '/admin/churches/c1/toggle'), isEmpty);
    expect(find.text('Reactivar iglesia'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    await dejarTerminar(t);
  });

  testWidgets('desactivar rechazado: vuelve como estaba y lo explica', (t) async {
    await entrar();
    admin.al('GET', '/admin/churches/c1', (_) => iglesia('c1', 'Betania'));
    admin.falla('PATCH', '/admin/churches/c1/toggle', status: 403, demora: _seg);
    await t.pumpWidget(envolver(const ChurchEditScreen(churchId: 'c1')));
    await avanzar(t, const Duration(milliseconds: 300));
    await t.ensureVisible(find.text('Marcar como inactiva'));
    await t.tap(find.text('Marcar como inactiva'));
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Confirmar'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('Reactivar iglesia'), findsOneWidget);
    await avanzar(t, _seg);
    expect(find.text('Marcar como inactiva'), findsOneWidget);
    expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    expect(
      find.text('No se pudo marcar la iglesia como inactiva. No tienes permisos para esta acción.'),
      findsOneWidget,
    );
    await dejarTerminar(t);
  });

  testWidgets('quien solo edita su iglesia ve el estado sin poder cambiarlo y no envía el nombre', (t) async {
    // El nombre (de registro) y si la iglesia está activa los cambian solo la
    // principal y quien gestiona todas las iglesias; la API ignora esos
    // campos para los demás.
    await entrar(cuentaDePrueba(
      role: 'ADMIN',
      iglesias: [
        ChurchAssignment(
          id: 'as-1',
          churchId: 'c1',
          churchName: 'Betania',
          permissions: const [ChurchPermission.EDIT_CHURCH_INFO],
        ),
      ],
    ));
    admin.al('GET', '/admin/churches', (_) => [iglesia('c1', 'Betania')]);
    admin.al('GET', '/admin/churches/c1', (_) => iglesia('c1', 'Betania'));
    admin.al('PATCH', '/admin/churches/c1', (_) => iglesia('c1', 'Betania', ciudad: 'Codazzi'));
    await t.pumpWidget(_app());
    await avanzar(t, const Duration(milliseconds: 200));
    await t.tap(find.text('Betania'));
    await avanzar(t, const Duration(milliseconds: 500));

    expect(find.byType(Switch), findsNothing);
    expect(find.text('Marcar como inactiva'), findsNothing);
    expect(find.textContaining('Su estado lo cambia la cuenta principal'), findsOneWidget);
    expect(
      t.widget<TextField>(find.widgetWithText(TextField, 'Nombre')).enabled,
      isFalse,
    );

    await t.enterText(find.widgetWithText(TextField, 'Ciudad'), 'Codazzi');
    await t.ensureVisible(find.text('Guardar cambios'));
    await t.tap(find.text('Guardar cambios'));
    await avanzar(t, const Duration(milliseconds: 500));

    expect(admin.de('PATCH', '/admin/churches/c1/toggle'), isEmpty);
    final enviados = camposDe(admin.de('PATCH', '/admin/churches/c1').single);
    expect(enviados['city'], 'Codazzi');
    expect(enviados.containsKey('name'), isFalse);
    expect(enviados.containsKey('isActive'), isFalse);
    await dejarTerminar(t);
    // Vuelve a la cuenta principal para las demás pruebas.
    await entrar();
  });

  testWidgets('sin nada que mostrar y sin red: error con Reintentar, no un formulario vacío', (t) async {
    await entrar();
    admin.sinRed = true;
    await t.pumpWidget(envolver(const ChurchEditScreen(churchId: 'c1')));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.byType(GemListMessage), findsOneWidget);
    expect(find.text('Reintentar'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Nombre'), findsNothing);

    admin.sinRed = false;
    admin.al('GET', '/admin/churches/c1', (_) => iglesia('c1', 'Betania'));
    await t.tap(find.text('Reintentar'));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(campo(t, 'Nombre'), 'Betania');
    await dejarTerminar(t);
  });

  testWidgets('un refresco que llega tarde no pisa lo que la persona ya escribió', (t) async {
    await entrar();
    admin.al('GET', '/admin/churches', (_) => [iglesia('c1', 'Betania')]);
    admin.al('GET', '/admin/churches/c1', (_) => iglesia('c1', 'Betania', ciudad: 'Codazzi'),
        demora: const Duration(seconds: 2));
    await t.pumpWidget(_app());
    await avanzar(t, const Duration(milliseconds: 200));
    await t.tap(find.text('Betania'));
    await avanzar(t, const Duration(milliseconds: 500));
    await t.enterText(find.widgetWithText(TextField, 'Nombre'), 'Betania Norte');
    await avanzar(t, const Duration(seconds: 2));
    expect(campo(t, 'Nombre'), 'Betania Norte', reason: 'lo escrito se respeta');
    expect(campo(t, 'Ciudad'), 'Codazzi', reason: 'lo no tocado se pone al día');
    await dejarTerminar(t);
  });
}
