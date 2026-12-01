// Pruebas del núcleo: memoria local por cuenta, indicador de la esquina y
// limpieza al cerrar sesión.
import 'dart:io';

import 'package:admin_app/core/api/api_client.dart';
import 'package:admin_app/core/state/auth_state.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/member/chat/chat_storage.dart';
import 'package:admin_app/member/member_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../soporte/arnes.dart';

final _sep = Platform.pathSeparator;

/// Memoria solo en RAM, como la del arnés.
CacheLocal _soloRam(String modo) {
  final c = CacheLocal(modo);
  c.carpetaRaiz = () async => throw const FileSystemException('sin disco (prueba)');
  c.abrirAlmacen = (_) async => throw const FileSystemException('sin disco (prueba)');
  return c;
}

/// Memoria con disco de verdad (cifrado) dentro de [raiz].
CacheLocal _conDisco(String modo, Directory raiz) {
  final c = CacheLocal(modo);
  c.carpetaRaiz = () async => raiz;
  c.abrirAlmacen = (partes) => ChatStorage.enCarpeta(
        Directory([raiz.path, ...partes].join(_sep)),
        List.filled(32, 7),
      );
  return c;
}

Future<int> _archivos(Directory raiz, String modo) async {
  final d = Directory([raiz.path, 'memoria', modo].join(_sep));
  if (!await d.exists()) return 0;
  return d.list(recursive: true).where((e) => e is File && e.path.endsWith('.bin')).length;
}

/// Espera a que las escrituras de fondo dejen [n] archivos en el disco.
Future<void> _esperarArchivos(Directory raiz, String modo, int n) async {
  for (var i = 0; i < 150; i++) {
    if (await _archivos(raiz, modo) == n) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('se esperaban $n archivos en el disco y hay ${await _archivos(raiz, modo)}');
}

/// Borra la carpeta temporal; en Windows puede seguir en uso un instante.
Future<void> _borrarRaiz(Directory raiz) async {
  for (var i = 0; i < 20; i++) {
    try {
      if (await raiz.exists()) await raiz.delete(recursive: true);
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

double _opacidadEsquina(WidgetTester t) => t
    .widget<AnimatedOpacity>(find.ancestor(of: indicador, matching: find.byType(AnimatedOpacity)).first)
    .opacity;

/// Ruta que, como "Escribir a" al abrir un chat nuevo, empieza a trabajar con
/// el servidor desde su initState.
class _EmpiezaAlAbrir extends StatefulWidget {
  const _EmpiezaAlAbrir({required this.conOptimista});
  final bool conOptimista;

  @override
  State<_EmpiezaAlAbrir> createState() => _EmpiezaAlAbrirState();
}

class _EmpiezaAlAbrirState extends State<_EmpiezaAlAbrir> {
  @override
  void initState() {
    super.initState();
    if (widget.conOptimista) {
      optimista<void>(
        aplicar: () {},
        tarea: () => Future<void>.delayed(const Duration(seconds: 1)),
        queFallo: 'No se pudo',
        vibrar: false,
      );
    } else {
      Sincronia.I.seguir(Future<void>.delayed(const Duration(seconds: 1)));
    }
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('Abriendo'));
}

void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();

  setUpAll(() => prepararApp(admin: admin, hermano: hermano));
  setUp(() {
    admin.limpiar();
    hermano.limpiar();
    Sincronia.I.reiniciar();
  });

  group('Respuestas que llegan después de cambiar de cuenta', () {
    test('lo guardado con el turno de otra cuenta se descarta', () async {
      final c = _soloRam('turnos');
      await c.usarCuenta('a');
      final deA = c.turno;
      await c.olvidar();
      await c.usarCuenta('b');
      c.guardar('k', 'de A', turno: deA);
      expect(c.enMemoria('k'), isNull);
      expect(await c.leer('k'), isNull, reason: 'B no ve lo que pidió A');

      c.guardar('k', 'de B', turno: c.turno);
      c.borrar('k', turno: deA);
      expect(await c.leer('k'), 'de B', reason: 'un aviso viejo tampoco borra lo de B');
    });

    test('una lectura del disco que termina después del cambio no se cuela', () async {
      final raiz = await Directory.systemTemp.createTemp('aienc_memoria_');
      addTearDown(() => _borrarRaiz(raiz));
      final c = _conDisco('lectura', raiz);
      await c.usarCuenta('a');
      c.guardar('k', 'de A');
      await _esperarArchivos(raiz, 'lectura', 1);

      // La app recién abierta (nada en memoria). Sin limpiar carpetas al
      // cambiar, para que el archivo de A siga ahí mientras se lee.
      final d = CacheLocal('lectura');
      d.carpetaRaiz = () async => throw const FileSystemException('sin limpiar');
      d.abrirAlmacen = c.abrirAlmacen;
      await d.usarCuenta('a');
      final lectura = d.leer('k');
      final cambio = d.usarCuenta('b');
      expect(await lectura, isNull, reason: 'lo leído era de A');
      await cambio;
      expect(d.enMemoria('k'), isNull);
      expect(await d.leer('k'), isNull);
    });

    testWidgets('panel: la lista de A no queda en la memoria de B', (t) async {
      await entrarComoAdmin();
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      admin.al('GET', '/admin/churches', (_) => [
            {'id': 'c1', 'name': 'Betania', 'city': 'Valledupar'},
          ], demora: const Duration(seconds: 2));
      final lista = Locator.churches.list(enCache: (_) {});
      await t.pump();
      // A sale y B entra mientras la respuesta viene en camino.
      await CacheLocal.admin.olvidar();
      await CacheLocal.admin.usarCuenta('cuenta-2');
      await avanzar(t, const Duration(milliseconds: 2100));
      expect((await lista).single.name, 'Betania');
      final clave = CacheLocal.claveDe('/admin/churches');
      expect(CacheLocal.admin.enMemoria(clave), isNull);
      expect(await CacheLocal.admin.leer(clave), isNull);
      await dejarTerminar(t);
    });

    testWidgets('hermano: las notificaciones de A no quedan en la memoria de B', (t) async {
      await CacheLocal.hermano.olvidar();
      await CacheLocal.hermano.usarCuenta('h-a');
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      hermano.al('GET', '/m/me/notifications', (_) => {
            'items': [
              {'id': 'n1', 'title': 'Solo para A'},
            ],
            'unread': 1,
          }, demora: const Duration(seconds: 2));
      hermano.al('GET', '/events', (_) => [], demora: const Duration(seconds: 2));
      hermano.al('GET', '/churches/ch1/events', (_) => [], demora: const Duration(seconds: 2));
      final notis = Locator.memberApi.get<Map<String, dynamic>>('/m/me/notifications', enCache: (_) {});
      final eventos = Locator.m.events('ch1');
      await t.pump();
      await CacheLocal.hermano.olvidar();
      await CacheLocal.hermano.usarCuenta('h-b');
      await avanzar(t, const Duration(milliseconds: 2100));
      expect((await notis)['unread'], 1);
      await eventos;
      for (final ruta in ['/m/me/notifications', '/events', '/churches/ch1/events']) {
        expect(await CacheLocal.hermano.leer(CacheLocal.claveDe(ruta)), isNull, reason: ruta);
      }
      await dejarTerminar(t);
    });
  });

  group('Esquina: fallos silenciosos', () {
    testWidgets('una contraseña equivocada no termina en "Guardado"', (t) async {
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      final r = Sincronia.I
          .seguir<void>(
            Future<void>.delayed(
              const Duration(milliseconds: 300),
              () => throw MemberApiException(401, 'La contraseña no coincide.'),
            ),
            silencioso: true,
          )
          .then<Object?>((_) => null, onError: (Object e) => e);
      await t.pump(const Duration(milliseconds: 100));
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(await r, isA<MemberApiException>());
      expect(Sincronia.I.fase, FaseSincronia.quieta, reason: 'ni chulito ni alerta');
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byIcon(Icons.check_rounded), findsNothing);
      expect(_opacidadEsquina(t), 0);
    });

    testWidgets('panel: un refresco rechazado por el servidor no cuenta como guardado', (t) async {
      await entrarComoAdmin();
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      admin.al('GET', '/admin/churches', (_) => [
            {'id': 'c1', 'name': 'Betania', 'city': 'Valledupar'},
          ], veces: 1);
      final primera = Locator.churches.list(enCache: (_) {});
      await avanzar(t, const Duration(milliseconds: 100));
      await primera;
      await dejarTerminar(t);

      admin.falla('GET', '/admin/churches', status: 500, demora: const Duration(milliseconds: 300));
      var vistos = 0;
      final r = Locator.churches
          .list(enCache: (_) => vistos++)
          .then<Object?>((_) => null, onError: (Object e) => e);
      await t.pump();
      await t.pump();
      expect(vistos, 1);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 400));
      expect(await r, isA<ApiException>());
      expect(Sincronia.I.fase, FaseSincronia.quieta, reason: 'un 500 no es "Guardado"');
      expect(
        await CacheLocal.admin.leer(CacheLocal.claveDe('/admin/churches')),
        isNotNull,
        reason: 'un fallo del servidor no borra lo guardado',
      );
      await dejarTerminar(t);
    });

    testWidgets('si en la misma tanda algo sí se guardó, sale el chulito', (t) async {
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      Sincronia.I
          .seguir<void>(
            Future<void>.delayed(const Duration(milliseconds: 200), () => throw StateError('sin señal')),
            silencioso: true,
          )
          .then((_) {}, onError: (Object _) {});
      final b = optimista<int>(
        tarea: () async {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          return 1;
        },
        queFallo: 'No se pudo',
        vibrar: false,
      );
      await avanzar(t, const Duration(milliseconds: 500));
      expect(await b, isTrue);
      expect(Sincronia.I.fase, FaseSincronia.lista);
      await dejarTerminar(t);
    });
  });

  group('Esquina: trabajo que empieza al abrir una pantalla', () {
    for (final conOptimista in [false, true]) {
      testWidgets(
        '${conOptimista ? 'optimista' : 'seguir'} desde initState no rompe la construcción',
        (t) async {
          await t.pumpWidget(
            envolver(
              Builder(
                builder: (c) => Scaffold(
                  body: TextButton(
                    onPressed: () => Navigator.of(c).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _EmpiezaAlAbrir(conOptimista: conOptimista),
                      ),
                    ),
                    child: const Text('Abrir'),
                  ),
                ),
              ),
            ),
          );
          expect(Sincronia.I.fase, FaseSincronia.quieta);
          await t.tap(find.text('Abrir'));
          await t.pump();
          expect(t.takeException(), isNull);
          expect(indicadorGirando(), isTrue);
          await t.pump(const Duration(milliseconds: 300));
          expect(_opacidadEsquina(t), 1, reason: 'la esquina se entera al terminar el cuadro');
          await avanzar(t, const Duration(seconds: 1));
          expect(Sincronia.I.fase, FaseSincronia.lista);
          await dejarTerminar(t);
          expect(t.takeException(), isNull);
        },
      );
    }
  });

  group('Lo que el servidor dice que ya no está', () {
    for (final status in [403, 404, 410]) {
      testWidgets('panel: un $status borra lo guardado y no vuelve a aparecer', (t) async {
        await entrarComoAdmin();
        await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
        const ruta = '/admin/churches/c9';
        admin.al('GET', ruta, (_) => {'id': 'c9', 'name': 'Betania', 'city': 'Valledupar'}, veces: 1);
        final p1 = ApiClient.I.getJson<Map<String, dynamic>>(ruta, enCache: (_) {});
        await avanzar(t, const Duration(milliseconds: 100));
        expect((await p1)['name'], 'Betania');

        admin.falla('GET', ruta, status: status, mensaje: 'No está');
        final vistos = <Object?>[];
        Future<Object?> abrir() => ApiClient.I
            .getJson<Map<String, dynamic>>(ruta, enCache: vistos.add)
            .then<Object?>((_) => null, onError: (Object e) => e);
        final p2 = abrir();
        await avanzar(t, const Duration(milliseconds: 100));
        expect(vistos, hasLength(1), reason: 'esta vez todavía se ve lo guardado');
        expect(await p2, isA<ApiException>());
        expect(await CacheLocal.admin.leer(CacheLocal.claveDe(ruta)), isNull);

        final p3 = abrir();
        await avanzar(t, const Duration(milliseconds: 100));
        await p3;
        expect(vistos, hasLength(1), reason: 'ya no vuelve a aparecer');
        await dejarTerminar(t);
      });
    }

    testWidgets('hermano: el perfil de una cuenta eliminada no vuelve a mostrarse', (t) async {
      await CacheLocal.hermano.olvidar();
      await CacheLocal.hermano.usarCuenta('h-b');
      await t.pumpWidget(envolver(const Scaffold(body: SizedBox())));
      const ruta = '/m/members/a1';
      hermano.al('GET', ruta, (_) => {'id': 'a1', 'displayName': 'Ana', 'phone': '3001234567'}, veces: 1);
      hermano.al('GET', '/events', (_) => [], veces: 1);
      hermano.al('GET', '/churches/ch1/events', (_) => [], veces: 1);
      final p1 = Locator.memberApi.get<Map<String, dynamic>>(ruta, enCache: (_) {});
      final e1 = Locator.m.events('ch1');
      await avanzar(t, const Duration(milliseconds: 100));
      await p1;
      await e1;
      final claveEventos = CacheLocal.claveDe('/churches/ch1/events');
      expect(await CacheLocal.hermano.leer(claveEventos), isNotNull);

      hermano.falla('GET', ruta, status: 404, mensaje: 'No lo encontramos.');
      hermano.al('GET', '/events', (_) => [], veces: 1);
      hermano.falla('GET', '/churches/ch1/events', status: 404, mensaje: 'No lo encontramos.');
      final vistos = <Object?>[];
      Future<Object?> abrir() => Locator.memberApi
          .get<Map<String, dynamic>>(ruta, enCache: vistos.add)
          .then<Object?>((_) => null, onError: (Object e) => e);
      final p2 = abrir();
      final e2 = Locator.m.events('ch1');
      await avanzar(t, const Duration(milliseconds: 100));
      expect(await p2, isA<MemberApiException>());
      await e2;
      expect(vistos, hasLength(1));
      expect(await CacheLocal.hermano.leer(CacheLocal.claveDe(ruta)), isNull);
      expect(await CacheLocal.hermano.leer(claveEventos), isNull);

      final p3 = abrir();
      await avanzar(t, const Duration(milliseconds: 100));
      await p3;
      expect(vistos, hasLength(1), reason: 'el teléfono y el correo de Ana ya no salen');
      await dejarTerminar(t);
    });

    test('borrar también quita el archivo cifrado del disco', () async {
      final raiz = await Directory.systemTemp.createTemp('aienc_memoria_');
      addTearDown(() => _borrarRaiz(raiz));
      final c = _conDisco('borrar', raiz);
      await c.usarCuenta('a');
      c.guardar('GET /m/members/a1', {'phone': '300'});
      c.guardar('GET /m/feed', [1]);
      await _esperarArchivos(raiz, 'borrar', 2);
      c.borrar('GET /m/members/a1');
      expect(await c.leer('GET /m/members/a1'), isNull);
      await _esperarArchivos(raiz, 'borrar', 1);

      // La app se vuelve a abrir con la misma cuenta.
      final d = _conDisco('borrar', raiz);
      await d.usarCuenta('a');
      expect(await d.leer('GET /m/members/a1'), isNull);
      expect(await d.leer('GET /m/feed'), [1]);
    });

    test('invalidar no deja que lo del disco vuelva a salir', () async {
      final raiz = await Directory.systemTemp.createTemp('aienc_memoria_');
      addTearDown(() => _borrarRaiz(raiz));
      final c = _conDisco('invalidar', raiz);
      await c.usarCuenta('a');
      c.guardar('GET /admin/churches/c1', {'n': 1});
      c.guardar('GET /admin/churches/c2', {'n': 2});
      c.guardar('GET /admin/reports', {'n': 9});
      await _esperarArchivos(raiz, 'invalidar', 3);

      final d = _conDisco('invalidar', raiz);
      await d.usarCuenta('a');
      expect(await d.leer('GET /admin/churches/c1'), {'n': 1});
      d.invalidar('GET /admin/churches/');
      expect(await d.leer('GET /admin/churches/c1'), isNull, reason: 'estaba en memoria');
      expect(await d.leer('GET /admin/churches/c2'), isNull, reason: 'solo estaba en el disco');
      expect(await d.leer('GET /admin/reports'), {'n': 9});
      await _esperarArchivos(raiz, 'invalidar', 1);
      d.guardar('GET /admin/churches/c2', {'n': 3});
      expect(await d.leer('GET /admin/churches/c2'), {'n': 3}, reason: 'lo nuevo sí se guarda');
      await _esperarArchivos(raiz, 'invalidar', 2);
    });
  });

  group('Cierres de sesión forzados', () {
    testWidgets('si la sesión del panel vence sin bloqueo, se borra la memoria', (t) async {
      await entrarComoAdmin();
      final clave = CacheLocal.claveDe('/admin/reports');
      CacheLocal.admin.guardar(clave, [1]);
      await Locator.authState.sessionExpired();
      expect(Locator.authState.phase, AuthPhase.signedOut);
      expect(CacheLocal.admin.cuenta, isNull);
      expect(await CacheLocal.admin.leer(clave), isNull);
    });

    testWidgets('al arrancar con la sesión revocada, se borra la memoria', (t) async {
      await entrarComoAdmin();
      final clave = CacheLocal.claveDe('/admin/audit');
      CacheLocal.admin.guardar(clave, [1]);
      admin.falla('GET', '/admin/auth/session', status: 401, mensaje: 'Sesión revocada');
      final b = Locator.authState.bootstrap();
      await avanzar(t, const Duration(milliseconds: 200));
      await b;
      expect(Locator.authState.phase, AuthPhase.signedOut);
      expect(CacheLocal.admin.cuenta, isNull);
      expect(await CacheLocal.admin.leer(clave), isNull);
    });

    testWidgets('si solo falta la contraseña, la memoria se conserva', (t) async {
      final p = await SharedPreferences.getInstance();
      await p.setString('local_lock_mode', 'bio');
      addTearDown(() => p.remove('local_lock_mode'));
      await entrarComoAdmin();
      final clave = CacheLocal.claveDe('/admin/reports');
      CacheLocal.admin.guardar(clave, [1]);
      await Locator.authState.sessionExpired();
      expect(Locator.authState.phase, AuthPhase.needsPassword);
      expect(await CacheLocal.admin.leer(clave), [1], reason: 'vuelve la misma persona');
    });

    test('olvidar sin una cuenta abierta borra lo que quedó en el disco', () async {
      final raiz = await Directory.systemTemp.createTemp('aienc_memoria_');
      addTearDown(() => _borrarRaiz(raiz));
      final vieja = Directory([raiz.path, 'memoria', 'restos', 'abc123'].join(_sep));
      await vieja.create(recursive: true);
      await File('${vieja.path}${_sep}x.bin').writeAsString('cifrado');
      final c = CacheLocal('restos');
      c.carpetaRaiz = () async => raiz;
      await c.olvidar();
      expect(await vieja.exists(), isFalse);
    });

    test('si borrar el chat falla, la memoria de las listas se borra igual', () async {
      final c = _soloRam('hermano-prueba');
      await c.usarCuenta('h1');
      c.guardar('k', 1);
      await expectLater(
        Locator.olvidarHermano(() async => throw const FileSystemException('en uso'), c),
        throwsA(isA<FileSystemException>()),
      );
      expect(c.cuenta, isNull);
      expect(await c.leer('k'), isNull);
    });
  });
}
