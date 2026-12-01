// Representantes y estudios en audio: el formulario queda libre enseguida, la
// lista muestra el cambio al instante (con la foto o el audio del teléfono) y
// un rechazo devuelve lo escrito con "Revisar".
import 'dart:io';

import 'package:admin_app/core/models/domain.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/features/churches/directors_screen.dart';
import 'package:admin_app/features/churches/estudios_almacen.dart';
import 'package:admin_app/features/churches/lista_viva.dart';
import 'package:admin_app/features/churches/representantes_almacen.dart';
import 'package:admin_app/features/churches/studies_screen.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';

Map<String, dynamic> representante(String id, String nombre, {String cargo = 'Pastor'}) => {
      'id': id,
      'churchId': 'c1',
      'displayName': nombre,
      'role': cargo,
      'phone': '3001234567',
      'email': null,
      'photoUrl': null,
    };

Map<String, dynamic> estudio(String id, String tema) => {
      'id': id,
      'churchId': 'c1',
      'teacherName': 'Pastor Ruiz',
      'topic': tema,
      'outline': null,
      'audioUrl': 'https://res.cloudinary.com/demo/video/upload/v1/$id.mp3',
      'audioFormat': 'mp3',
      'createdAt': '2026-09-01T12:00:00Z',
    };

const _seg = Duration(seconds: 1);
const _rutaRep = '/admin/churches/c1/directors';
const _rutaEst = '/admin/churches/c1/studies';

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
    Representantes.olvidar();
    Estudios.olvidar();
  });

  // La memoria del teléfono se vuelve a abrir dentro de cada prueba: la que
  // quedó abierta en la anterior pertenece a otro reloj falso y esperarla
  // dejaría la primera lectura colgada.
  Future<void> entrar([AdminAccount? cuenta]) async {
    await CacheLocal.admin.olvidar();
    await entrarComoAdmin(cuenta);
  }

  // Mientras se borra, la tarjeta ya no tiene su contenido (se pliega):
  // se la busca por la clave de su elemento.
  MarcaPendiente marcaPorId(WidgetTester t, String id) => t.widget<MarcaPendiente>(
        find.descendant(of: find.byKey(ValueKey<String>(id)), matching: find.byType(MarcaPendiente)).first,
      );

  MarcaPendiente marcaDe(WidgetTester t, String texto) => t.widget<MarcaPendiente>(
        find.ancestor(of: find.text(texto), matching: find.byType(MarcaPendiente)),
      );

  String campo(WidgetTester t, String etiqueta) =>
      t.widget<TextField>(find.widgetWithText(TextField, etiqueta)).controller!.text;

  Finder iconoCon(String tooltip) => find.byTooltip(tooltip);

  group('Representantes', () {
    Future<void> abrir(WidgetTester t) async {
      await t.pumpWidget(envolver(const DirectorsScreen(churchId: 'c1', churchName: 'Betania')));
      await t.pump();
    }

    testWidgets('la segunda vez se ven al instante y el formulario nunca se esconde', (t) async {
      await entrar();
      var nombre = 'Luis Gómez';
      admin.al('GET', _rutaRep, (_) => [representante('d1', nombre)], demora: _seg);
      await abrir(t);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.byType(Esqueleto), findsOneWidget);
      expect(find.text('Agregar representante'), findsOneWidget, reason: 'se puede escribir mientras carga');
      await avanzar(t, _seg);
      expect(find.text('Luis Gómez'), findsOneWidget);
      await dejarTerminar(t);

      await t.pumpWidget(const SizedBox());
      Representantes.olvidar();
      nombre = 'Luis A. Gómez';
      await abrir(t);
      await t.pump();
      expect(find.text('Luis Gómez'), findsOneWidget);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.text('Luis A. Gómez'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('agregar: el formulario se limpia y la persona aparece como Guardando…', (t) async {
      await entrar();
      admin.al('GET', _rutaRep, (_) => [representante('d1', 'Luis Gómez')]);
      admin.al('POST', _rutaRep, (_) => representante('d2', 'Marta Díaz', cargo: 'Tesorera'),
          demora: const Duration(seconds: 2));
      await abrir(t);
      await avanzar(t, const Duration(milliseconds: 200));

      await t.enterText(find.widgetWithText(TextField, 'Nombre'), 'Marta Díaz');
      await t.enterText(find.widgetWithText(TextField, 'Cargo (opcional)'), 'Tesorera');
      await t.ensureVisible(find.text('Agregar representante'));
      await t.tap(find.text('Agregar representante'));
      await t.pump();
      expect(campo(t, 'Nombre'), '', reason: 'el formulario queda libre enseguida');
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Marta Díaz'), findsOneWidget);
      expect(find.text('Guardando…'), findsOneWidget);
      expect(find.text('Representantes (2)'), findsOneWidget);
      expect(marcaDe(t, 'Marta Díaz').pendiente, isTrue);
      expect(t.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.edit_outlined).last).onPressed, isNull);
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Guardando…'), findsNothing);
      expect(marcaDe(t, 'Marta Díaz').pendiente, isFalse);
      expect(admin.de('GET', _rutaRep), hasLength(1));
      await dejarTerminar(t);
    });

    testWidgets('agregar rechazado: se quita, se refresca y Revisar devuelve lo escrito', (t) async {
      await entrar();
      admin.al('GET', _rutaRep, (_) => [representante('d1', 'Luis Gómez')]);
      admin.falla('POST', _rutaRep, status: 400, demora: _seg);
      await abrir(t);
      await avanzar(t, const Duration(milliseconds: 200));

      await t.enterText(find.widgetWithText(TextField, 'Nombre'), 'Marta Díaz');
      await t.enterText(find.widgetWithText(TextField, 'Correo (opcional)'), 'marta@correo');
      await t.ensureVisible(find.text('Agregar representante'));
      await t.tap(find.text('Agregar representante'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Marta Díaz'), findsOneWidget);
      await avanzar(t, _seg);
      expect(find.text('Marta Díaz'), findsNothing);
      expect(find.text('No se agregó a "Marta Díaz". Datos inválidos.'), findsOneWidget);
      expect(admin.de('GET', _rutaRep), hasLength(2), reason: 'crear no es idempotente: se refresca');

      await t.tap(find.text('Revisar'));
      await t.pump();
      expect(campo(t, 'Nombre'), 'Marta Díaz');
      expect(campo(t, 'Correo (opcional)'), 'marta@correo');
      await dejarTerminar(t);
    });

    testWidgets('editar cambia la tarjeta al instante; un rechazo la deja igual', (t) async {
      await entrar();
      admin.al('GET', _rutaRep, (_) => [representante('d1', 'Luis Gómez')]);
      admin.al('PATCH', '/admin/directors/d1', (_) => representante('d1', 'Luis Gómez', cargo: 'Anciano'),
          demora: const Duration(seconds: 2), veces: 1);
      await abrir(t);
      await avanzar(t, const Duration(milliseconds: 200));

      await t.ensureVisible(iconoCon('Editar'));
      await t.tap(iconoCon('Editar'));
      await t.pump();
      expect(find.text('Editar representante'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, 'Cargo (opcional)'), 'Anciano');
      await t.ensureVisible(find.text('Guardar cambios'));
      await t.tap(find.text('Guardar cambios'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Nuevo representante'), findsOneWidget, reason: 'el formulario vuelve a crear');
      expect(find.text('Anciano'), findsOneWidget);
      expect(marcaDe(t, 'Anciano').pendiente, isTrue);
      await avanzar(t, const Duration(seconds: 2));
      expect(marcaDe(t, 'Anciano').pendiente, isFalse);
      await dejarTerminar(t);

      admin.falla('PATCH', '/admin/directors/d1', status: 409, demora: _seg);
      await t.ensureVisible(iconoCon('Editar'));
      await t.tap(iconoCon('Editar'));
      await t.pump();
      await t.enterText(find.widgetWithText(TextField, 'Cargo (opcional)'), 'Diácono');
      await t.ensureVisible(find.text('Guardar cambios'));
      await t.tap(find.text('Guardar cambios'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Diácono'), findsOneWidget);
      await avanzar(t, _seg);
      expect(find.text('Diácono'), findsNothing);
      expect(find.text('Anciano'), findsOneWidget);
      expect(find.textContaining('No se guardaron los cambios de "Luis Gómez"'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('eliminar pliega la tarjeta; si se rechaza vuelve igual', (t) async {
      await entrar();
      admin.al('GET', _rutaRep, (_) => [representante('d1', 'Luis Gómez'), representante('d2', 'Marta Díaz')]);
      admin.falla('DELETE', '/admin/directors/d1', status: 403, demora: _seg, veces: 1);
      await abrir(t);
      await avanzar(t, const Duration(milliseconds: 200));

      await t.ensureVisible(iconoCon('Eliminar').first);
      await t.tap(iconoCon('Eliminar').first);
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.text('Eliminar').last);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(marcaPorId(t, 'd1').borrando, isTrue);
      expect(find.text('Representantes (1)'), findsOneWidget);
      await avanzar(t, _seg);
      expect(marcaPorId(t, 'd1').borrando, isFalse);
      expect(Representantes.de('c1').items.map((d) => d.displayName), ['Luis Gómez', 'Marta Díaz']);
      await dejarTerminar(t);

      admin.al('DELETE', '/admin/directors/d1', (_) => {'ok': true}, demora: _seg);
      await t.ensureVisible(iconoCon('Eliminar').first);
      await t.tap(iconoCon('Eliminar').first);
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.text('Eliminar').last);
      await avanzar(t, const Duration(milliseconds: 300) + _seg);
      expect(find.text('Luis Gómez'), findsNothing);
      expect(find.text('Representantes (1)'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('la foto elegida se ve en la tarjeta mientras se sube', (t) async {
      await entrar();
      admin.al('GET', _rutaRep, (_) => []);
      admin.al('POST', _rutaRep, (_) => representante('d9', 'Ana'), demora: const Duration(seconds: 2));
      await abrir(t);
      await avanzar(t, const Duration(milliseconds: 200));
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      guardarRepresentante(
        BorradorRepresentante(
          churchId: 'c1',
          churchName: 'Betania',
          nombre: 'Ana',
          cargo: '',
          celular: '',
          correo: '',
          foto: File('C:/tmp/ana.jpg'),
        ),
        nav: nav,
      );
      await t.pump();
      bool conFotoLocal(Widget w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).image?.image is FileImage;
      expect(find.byWidgetPredicate(conFotoLocal), findsOneWidget);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.byWidgetPredicate(conFotoLocal), findsNothing, reason: 'confirmada, se usa la del servidor');
      await dejarTerminar(t);
    });
  });

  group('Estudios en audio', () {
    BorradorEstudio borrador() => BorradorEstudio(
          churchId: 'c1',
          churchName: 'Betania',
          ensenador: 'Pastor Ruiz',
          tema: 'La gracia',
          bosquejo: 'Romanos 5',
          audio: PlatformFile(name: 'gracia.mp3', size: 1048576, path: 'C:/tmp/gracia.mp3'),
        );

    testWidgets('la segunda vez se ven al instante desde el teléfono', (t) async {
      await entrar();
      var tema = 'La fe';
      admin.al('GET', _rutaEst, (_) => [estudio('s1', tema)], demora: _seg);
      await t.pumpWidget(envolver(const StudiesScreen(churchId: 'c1', churchName: 'Betania')));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.byType(Esqueleto), findsOneWidget);
      expect(find.text('Subir estudio'), findsOneWidget, reason: 'el formulario no espera a la lista');
      await avanzar(t, _seg);
      expect(find.text('La fe'), findsOneWidget);
      await dejarTerminar(t);

      await t.pumpWidget(const SizedBox());
      Estudios.olvidar();
      tema = 'La fe que obra';
      await t.pumpWidget(envolver(const StudiesScreen(churchId: 'c1', churchName: 'Betania')));
      await t.pump();
      await t.pump();
      expect(find.text('La fe'), findsOneWidget);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.text('La fe que obra'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('subir: aparece enseguida como Subiendo… y el formulario queda libre', (t) async {
      await entrar();
      admin.al('GET', _rutaEst, (_) => [estudio('s1', 'La fe')]);
      admin.al('POST', _rutaEst, (_) => estudio('s2', 'La gracia'), demora: const Duration(seconds: 3));
      // El formulario llega lleno (como al revisar): el selector de audio no
      // se puede abrir en una prueba.
      await t.pumpWidget(envolver(StudiesScreen(churchId: 'c1', churchName: 'Betania', borrador: borrador())));
      await avanzar(t, const Duration(milliseconds: 200));
      expect(find.textContaining('gracia.mp3'), findsOneWidget);

      await t.ensureVisible(find.text('Subir estudio'));
      await t.tap(find.text('Subir estudio'));
      await t.pump();
      expect(campo(t, 'Tema'), '');
      expect(find.textContaining('gracia.mp3'), findsNothing);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('La gracia'), findsOneWidget);
      expect(find.textContaining('Subiendo…'), findsOneWidget);
      expect(find.text('Publicados (2)'), findsOneWidget);
      expect(marcaDe(t, 'La gracia').pendiente, isTrue);
      final escuchar = find
          .ancestor(of: find.text('Escuchar').first, matching: find.byWidgetPredicate((w) => w is TextButton))
          .first;
      expect(t.widget<TextButton>(escuchar).onPressed, isNull, reason: 'todavía no hay audio que escuchar');
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 3));
      expect(find.textContaining('Subiendo…'), findsNothing);
      expect(t.widget<TextButton>(escuchar).onPressed, isNotNull);
      final enviados = {for (final f in (admin.de('POST', _rutaEst).single.data as FormData).fields) f.key: f.value};
      expect(enviados['topic'], 'La gracia');
      await dejarTerminar(t);
    });

    testWidgets('la subida sigue aunque se salga de la pantalla', (t) async {
      await entrar();
      admin.al('GET', _rutaEst, (_) => []);
      admin.al('POST', _rutaEst, (_) => estudio('s2', 'La gracia'), demora: const Duration(seconds: 3));
      await t.pumpWidget(envolver(StudiesScreen(churchId: 'c1', churchName: 'Betania', borrador: borrador())));
      await avanzar(t, const Duration(milliseconds: 200));
      await t.ensureVisible(find.text('Subir estudio'));
      await t.tap(find.text('Subir estudio'));
      await avanzar(t, const Duration(milliseconds: 300));

      await t.pumpWidget(const SizedBox());
      await avanzar(t, _seg);
      await t.pumpWidget(envolver(const StudiesScreen(churchId: 'c1', churchName: 'Betania')));
      await avanzar(t, const Duration(milliseconds: 100));
      expect(find.textContaining('Subiendo…'), findsOneWidget, reason: 'al volver se ve lo pendiente');
      await avanzar(t, const Duration(seconds: 2));
      expect(find.textContaining('Subiendo…'), findsNothing);
      expect(find.text('La gracia'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('subida rechazada: se quita y Revisar devuelve lo escrito y el audio', (t) async {
      await entrar();
      admin.al('GET', _rutaEst, (_) => []);
      admin.falla('POST', _rutaEst, status: 400, demora: _seg);
      await t.pumpWidget(envolver(StudiesScreen(churchId: 'c1', churchName: 'Betania', borrador: borrador())));
      await avanzar(t, const Duration(milliseconds: 200));
      await t.ensureVisible(find.text('Subir estudio'));
      await t.tap(find.text('Subir estudio'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('La gracia'), findsOneWidget);
      await avanzar(t, _seg);
      expect(find.text('La gracia'), findsNothing);
      expect(find.text('No se subió "La gracia". Datos inválidos.'), findsOneWidget);
      expect(admin.de('GET', _rutaEst), hasLength(2));

      await t.tap(find.text('Revisar'));
      await t.pump();
      expect(campo(t, 'Tema'), 'La gracia');
      expect(campo(t, 'Enseñador'), 'Pastor Ruiz');
      expect(find.textContaining('gracia.mp3'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('eliminar es inmediato y vuelve si el servidor no acepta', (t) async {
      await entrar();
      admin.al('GET', _rutaEst, (_) => [estudio('s1', 'La fe'), estudio('s2', 'La esperanza')]);
      admin.falla('DELETE', '$_rutaEst/s1', status: 500, demora: _seg, veces: 1);
      await t.pumpWidget(envolver(const StudiesScreen(churchId: 'c1', churchName: 'Betania')));
      await avanzar(t, const Duration(milliseconds: 200));

      await t.ensureVisible(find.text('Eliminar').first);
      await t.tap(find.text('Eliminar').first);
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.text('Eliminar').last);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(marcaPorId(t, 's1').borrando, isTrue);
      await avanzar(t, _seg);
      expect(marcaPorId(t, 's1').borrando, isFalse);
      expect(find.textContaining('No se eliminó "La fe"'), findsOneWidget);
      await dejarTerminar(t);

      admin.al('DELETE', '$_rutaEst/s1', (_) => {'deleted': true});
      await t.ensureVisible(find.text('Eliminar').first);
      await t.tap(find.text('Eliminar').first);
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.text('Eliminar').last);
      await avanzar(t, const Duration(milliseconds: 500));
      expect(find.text('La fe'), findsNothing);
      expect(find.text('Publicados (1)'), findsOneWidget);
      await dejarTerminar(t);
    });
  });
}
