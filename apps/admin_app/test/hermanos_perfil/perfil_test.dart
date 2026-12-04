import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/member/bloqueo_hermanos.dart';
import 'package:admin_app/member/member_models.dart';
import 'package:admin_app/member/screens/ajustes_comunes.dart';
import 'package:admin_app/member/screens/perfil.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../soporte/arnes.dart';
import 'datos.dart';

/// Huella que responde cuando la prueba lo decide.
class _HuellaQueEspera implements Autenticador {
  _HuellaQueEspera(this.respuesta);
  final Completer<ResultadoDesbloqueo> respuesta;

  @override
  Future<bool> disponible() async => true;

  @override
  Future<ResultadoDesbloqueo> autenticar(String motivo) => respuesta.future;
}

/// Entra como el hermano de prueba con la memoria local vacía. Va dentro de
/// cada prueba: lo que se abre aquí vive en el reloj falso de esa prueba.
Future<void> entrar() async {
  await CacheLocal.hermano.olvidar();
  Locator.member.fijarParaPrueba(yoDePrueba());
  await CacheLocal.hermano.usarCuenta('h1');
}

void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();
  // La cuenta guardada va en el almacén seguro del sistema (falso aquí).
  final seguro = <String, String>{};

  setUpAll(() {
    FlutterSecureStorage.setMockInitialValues(seguro);
    return prepararApp(admin: admin, hermano: hermano);
  });
  setUp(() async {
    admin.limpiar();
    hermano.limpiar();
    Sincronia.I.reiniciar();
  });

  Widget conEditor(Widget pantalla) => envolverConRutas(
        pantalla,
        rutas: [
          GoRoute(
            path: '/m/perfil/editar',
            builder: (_, s) => EditProfileScreen(
              borrador: s.extra is Map ? (s.extra as Map).cast<String, dynamic>() : null,
            ),
          ),
        ],
      );

  Future<void> abrirEditor(WidgetTester t) async {
    await t.tap(find.byType(AvatarYo));
    await avanzar(t, const Duration(milliseconds: 600));
    expect(find.byType(EditProfileScreen), findsOneWidget);
  }

  group('Editar perfil', () {
    testWidgets('se cierra de una vez y la pestaña Yo ya muestra lo nuevo mientras el servidor tarda', (t) async {
      await entrar();
      hermano.al('PATCH', '/m/me', (_) => <String, dynamic>{}, demora: const Duration(seconds: 2));
      await t.pumpWidget(conEditor(const Scaffold(body: MeTab())));
      await abrirEditor(t);

      await t.enterText(find.widgetWithText(TextField, 'Nombre'), 'Ana María Pérez');
      await t.tap(find.text('Guardar'));
      await avanzar(t, const Duration(milliseconds: 600));

      expect(find.byType(EditProfileScreen), findsNothing, reason: 'no espera al servidor');
      expect(find.text('Ana María Pérez'), findsOneWidget);
      expect(Locator.member.yo!.displayName, 'Ana María Pérez');
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(Sincronia.I.fase, FaseSincronia.lista);
      final pedido = hermano.de('PATCH', '/m/me').single;
      expect(pedido.data, {'displayName': 'Ana María Pérez'}, reason: 'solo lo que cambió');
      final guardado = seguro['aienc_m_yo'];
      expect(jsonDecode(guardado!)['displayName'], 'Ana María Pérez', reason: 'la cuenta guardada también');
      await dejarTerminar(t);
    });

    testWidgets('si el servidor rechaza, vuelve lo anterior y Revisar reabre con lo escrito', (t) async {
      await entrar();
      hermano.falla('PATCH', '/m/me', status: 400, mensaje: 'El teléfono no es válido.', demora: const Duration(seconds: 1));
      await t.pumpWidget(conEditor(const Scaffold(body: MeTab())));
      await abrirEditor(t);

      await t.enterText(find.widgetWithText(TextField, 'Nombre'), 'Otro Nombre');
      await t.enterText(find.widgetWithText(TextField, 'Celular (opcional)'), '300 999 8888');
      await t.tap(find.text('Guardar'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(find.text('Otro Nombre'), findsOneWidget);

      await avanzar(t, const Duration(milliseconds: 700));
      expect(find.text('Ana Pérez'), findsOneWidget, reason: 'vuelve exactamente lo que había');
      expect(Locator.member.yo!.phone, '3001234567');
      expect(find.text('No se guardó tu perfil. El teléfono no es válido.'), findsOneWidget);

      await t.tap(find.text('Revisar'));
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.byType(EditProfileScreen), findsOneWidget);
      final nombre = t.widget<TextField>(find.widgetWithText(TextField, 'Nombre'));
      expect(nombre.controller!.text, 'Otro Nombre', reason: 'no se pierde lo escrito');
      final tel = t.widget<TextField>(find.widgetWithText(TextField, 'Celular (opcional)'));
      expect(tel.controller!.text, '300 999 8888');
      await dejarTerminar(t);
    });

    testWidgets('si fallan dos ediciones seguidas del nombre, queda el que tiene el servidor', (t) async {
      await entrar();
      hermano.falla('PATCH', '/m/me', status: 400, mensaje: 'Rechazado', demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const Scaffold(body: MeTab())));

      unawaited(guardarPerfil({'displayName': 'Anna'}));
      await avanzar(t, const Duration(milliseconds: 300));
      unawaited(guardarPerfil({'displayName': 'Ana María'}));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Ana María'), findsOneWidget);

      await avanzar(t, const Duration(seconds: 1));
      expect(Locator.member.yo!.displayName, 'Ana Pérez', reason: '"Anna" nunca se guardó');
      expect(find.text('Ana Pérez'), findsOneWidget);
      final guardado = seguro['aienc_m_yo'];
      expect(jsonDecode(guardado!)['displayName'], 'Ana Pérez');
      await dejarTerminar(t);
    });

    testWidgets('valida en el teléfono antes de cerrar', (t) async {
      await entrar();
      await t.pumpWidget(conEditor(const Scaffold(body: MeTab())));
      await abrirEditor(t);
      await t.enterText(find.widgetWithText(TextField, 'Nombre'), 'A');
      await t.tap(find.text('Guardar'));
      await t.pump();
      expect(find.byType(EditProfileScreen), findsOneWidget);
      expect(find.text('Escribe tu nombre (al menos 2 letras).'), findsOneWidget);
      expect(hermano.pedidos, isEmpty);
    });

    testWidgets('elegir foto la muestra enseguida desde el teléfono', (t) async {
      await entrar();
      // El archivo se crea fuera del reloj falso (es disco de verdad).
      final archivo = (await t.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('aienc_foto_');
        final f = File('${dir.path}${Platform.pathSeparator}yo.jpg');
        await f.writeAsBytes(const [1, 2, 3]);
        return f;
      }))!;
      EditProfileScreen.elegirFoto = (_) async => XFile(archivo.path);
      hermano.al('POST', '/m/me/photo', (_) => <String, dynamic>{}, demora: const Duration(seconds: 2));

      await t.pumpWidget(conEditor(const Scaffold(body: MeTab())));
      await abrirEditor(t);
      await t.tap(find.text('Cambiar foto'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Elegir de la galería'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(Locator.member.fotoLocal, archivo.path, reason: 'sin esperar la subida');
      expect(find.byKey(const ValueKey('foto-local')), findsOneWidget);
      expect(indicadorGirando(), isTrue);
    });

    testWidgets('al confirmar la subida se cambia por la foto del servidor', (t) async {
      await entrar();
      const nueva = 'https://res.cloudinary.com/demo/image/upload/v2/nueva.jpg';
      hermano.al('POST', '/m/me/photo', (_) => {'photoUrl': nueva}, demora: const Duration(milliseconds: 300));
      hermano.al('GET', '/m/me', (_) => yoDePrueba(photoUrl: nueva));
      await t.pumpWidget(envolver(const Scaffold(body: MeTab())));

      // Subir lee el archivo del disco: todo corre fuera del reloj falso.
      late Future<bool> subida;
      final ruta = (await t.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('aienc_foto_');
        final f = File('${dir.path}${Platform.pathSeparator}yo.jpg');
        await f.writeAsBytes(const [1, 2, 3]);
        subida = subirFotoPerfil(XFile(f.path));
        return f.path;
      }))!;
      await t.pump();
      expect(Locator.member.fotoLocal, ruta);
      expect(find.byKey(const ValueKey('foto-local')), findsOneWidget);

      final ok = await t.runAsync(() => subida.timeout(const Duration(seconds: 10)));
      await t.pump();
      expect(ok, isTrue);
      expect(Locator.member.yo!.photoUrl, nueva);
      expect(Locator.member.fotoLocal, isNull, reason: 'confirmada, se ve la del servidor');
      expect(find.byKey(const ValueKey('foto-local')), findsNothing);
      expect(hermano.de('POST', '/m/me/photo'), hasLength(1));
      Locator.member.pararSondeo();
    });

    testWidgets('quitar la foto es instantáneo y vuelve si el servidor falla', (t) async {
      await entrar();
      const url = 'https://res.cloudinary.com/demo/image/upload/v1/yo.jpg';
      Locator.member.fijarParaPrueba(yoDePrueba(photoUrl: url));
      hermano.falla('DELETE', '/m/me/photo', status: 500, mensaje: 'Falló el servidor', demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      final r = quitarFotoPerfil();
      expect(Locator.member.yo!.photoUrl, isNull);
      await avanzar(t, const Duration(milliseconds: 1200));
      expect(await r, isFalse);
      expect(Locator.member.yo!.photoUrl, url);
      expect(find.textContaining('No se quitó la foto'), findsOneWidget);
      await dejarTerminar(t);
    });
  });

  group('Privacidad', () {
    testWidgets('cada control cambia al tocarlo, sin botón Guardar', (t) async {
      await entrar();
      hermano.al('PUT', '/m/me/settings', (_) => null, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const PrivacyScreen()));
      expect(find.text('Guardar'), findsNothing);

      await t.tap(find.text('Aparecer en el directorio'));
      await t.pump();
      expect(Locator.member.yo!.privacy.directory, isFalse);
      final sw = t.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Aparecer en el directorio'));
      expect(sw.value, isFalse);
      await t.pump(const Duration(milliseconds: 200));
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      final cuerpo = hermano.de('PUT', '/m/me/settings').single.data as Map;
      expect((cuerpo['privacy'] as Map)['directory'], isFalse);
      expect(Sincronia.I.fase, FaseSincronia.lista);
      await dejarTerminar(t);
    });

    testWidgets('si el servidor rechaza, vuelve solo el control que falló', (t) async {
      await entrar();
      hermano.al('PUT', '/m/me/settings', (_) => null, demora: const Duration(milliseconds: 300), veces: 1);
      await t.pumpWidget(envolver(const PrivacyScreen()));
      await t.tap(find.text('Aparecer en el directorio'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(Locator.member.yo!.privacy.directory, isFalse);

      hermano.falla('PUT', '/m/me/settings', status: 400, mensaje: 'Rechazado', demora: const Duration(seconds: 1));
      await t.tap(find.text('Todos'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Nadie nuevo').last);
      await avanzar(t, const Duration(milliseconds: 400));
      expect(Locator.member.yo!.privacy.messages, Audiencia.nobody, reason: 'cambia al tocar');

      await avanzar(t, const Duration(seconds: 1));
      expect(Locator.member.yo!.privacy.messages, Audiencia.everyone, reason: 'vuelve el que falló');
      expect(Locator.member.yo!.privacy.directory, isFalse, reason: 'el otro sigue como quedó');
      expect(find.text('No se cambió quién puede escribirte. Rechazado'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      await dejarTerminar(t);
    });
  });

  group('Notificaciones', () {
    testWidgets('se guardan solas al tocar y vuelven si falla', (t) async {
      await entrar();
      hermano.al('PUT', '/m/me/settings', (_) => null, demora: const Duration(seconds: 1), veces: 1);
      await t.pumpWidget(envolver(const NotificationSettingsScreen()));
      expect(find.text('Guardar'), findsNothing);

      await t.tap(find.text('Mensajes'));
      await t.pump();
      expect(Locator.member.yo!.prefs.categories['MESSAGES'], isFalse);
      await avanzar(t, const Duration(milliseconds: 1100));
      final cuerpo = hermano.de('PUT', '/m/me/settings').single.data as Map;
      expect(((cuerpo['notificationPrefs'] as Map)['categories'] as Map)['MESSAGES'], isFalse);

      hermano.falla('PUT', '/m/me/settings', status: 500, mensaje: 'Falló', demora: const Duration(milliseconds: 500));
      await t.scrollUntilVisible(find.text('No avisar en un horario'), 200, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text('No avisar en un horario'));
      await t.pump();
      expect(Locator.member.yo!.prefs.quietEnabled, isTrue);
      expect(find.text('Desde'), findsOneWidget, reason: 'aparecen las horas al instante');
      await avanzar(t, const Duration(milliseconds: 700));
      expect(Locator.member.yo!.prefs.quietEnabled, isFalse);
      expect(Locator.member.yo!.prefs.categories['MESSAGES'], isFalse, reason: 'lo confirmado se queda');
      expect(find.textContaining('No se guardó el horario de silencio'), findsOneWidget);
      await dejarTerminar(t);
    });
  });

  group('Cuenta', () {
    testWidgets('si la app se bloquea mientras cambia la contraseña, se cierra el diálogo al desbloquear', (t) async {
      await entrar();
      final original = BloqueoHermanos.I;
      final huella = Completer<ResultadoDesbloqueo>();
      final control = BloqueoHermanos(autenticador: _HuellaQueEspera(huella))
        ..modoHermano = (() => true)
        ..activado = (() => true)
        ..navegador = (() => t.state<NavigatorState>(find.byType(Navigator).first));
      BloqueoHermanos.I = control;
      addTearDown(() {
        control.reiniciar();
        BloqueoHermanos.I = original;
      });
      hermano.al('POST', '/m/me/password', (_) => null, demora: const Duration(seconds: 2));
      hermano.al('GET', '/m/me', (_) => yoDePrueba());

      await t.pumpWidget(envolver(const AccountScreen()));
      await t.tap(find.text('Cambiar contraseña'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.enterText(find.widgetWithText(TextField, 'Contraseña actual'), 'clave-vieja-2025');
      await t.enterText(find.widgetWithText(TextField, 'Nueva'), 'clave-nueva-2026');
      await t.tap(find.text('Cambiar'));
      await t.pump();

      // La persona sale y vuelve mientras el servidor responde: el bloqueo
      // queda encima del diálogo.
      control.bloquear();
      await avanzar(t, const Duration(milliseconds: 100));
      expect(find.byType(PantallaBloqueoHermanos), findsOneWidget);

      await avanzar(t, const Duration(seconds: 2));
      expect(control.bloqueado.value, isTrue);
      expect(find.byType(PantallaBloqueoHermanos), findsOneWidget, reason: 'el bloqueo sigue encima');
      expect(find.byType(AlertDialog, skipOffstage: false), findsOneWidget, reason: 'espera a que desbloquee');

      huella.complete(ResultadoDesbloqueo.listo);
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.byType(PantallaBloqueoHermanos), findsNothing);
      expect(find.byType(AlertDialog, skipOffstage: false), findsNothing, reason: 'se cerró el diálogo, no el bloqueo');
      expect(find.text('Listo. Cerramos tus otras sesiones por seguridad.'), findsOneWidget);
      expect(hermano.de('POST', '/m/me/password'), hasLength(1));
      Locator.member.pararSondeo();
      await dejarTerminar(t);
    });
  });

  group('Pestaña Yo', () {
    testWidgets('los ajustes están agrupados y llevan a cada pantalla', (t) async {
      await entrar();
      await t.pumpWidget(envolver(const Scaffold(body: MeTab())));
      for (final s in [
        'Apariencia',
        'Notificaciones',
        'Chats',
        'Datos y almacenamiento',
        'Privacidad',
        'Seguridad',
        'Personas bloqueadas',
        'Personas silenciadas',
        'Copia de seguridad del chat',
        'Cuenta',
        'Restablecer ajustes de la app',
      ]) {
        await t.scrollUntilVisible(find.text(s), 200, scrollable: find.byType(Scrollable).first);
        expect(find.text(s), findsOneWidget, reason: s);
      }
    });
  });
}
