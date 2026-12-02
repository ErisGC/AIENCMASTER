import 'dart:async';

import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/member/bloqueo_hermanos.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';

/// Huella falsa: responde lo que se le pida, en orden, y cuenta las veces.
class _HuellaFalsa implements Autenticador {
  final respuestas = <ResultadoDesbloqueo>[];
  bool hayBloqueo = true;
  int veces = 0;

  /// Si se pone, el siguiente intento espera a que se complete.
  Completer<ResultadoDesbloqueo>? pendiente;

  @override
  Future<bool> disponible() async => hayBloqueo;

  @override
  Future<ResultadoDesbloqueo> autenticar(String motivo) {
    veces++;
    final p = pendiente;
    if (p != null) {
      pendiente = null;
      return p.future;
    }
    return Future.value(respuestas.isEmpty ? ResultadoDesbloqueo.listo : respuestas.removeAt(0));
  }
}

void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();
  setUpAll(() => prepararApp(admin: admin, hermano: hermano));

  late BloqueoHermanos control;
  late _HuellaFalsa huella;
  late DateTime ahora;
  late bool activado;
  late bool modoHermano;
  late int tras;
  late ValueNotifier<int> sesion;
  late ValueNotifier<int> modo;
  late bool enModo;
  late bool sesionCerrada;
  late int apagado;
  final nav = GlobalKey<NavigatorState>();

  setUp(() {
    Sincronia.I.reiniciar();
    huella = _HuellaFalsa();
    ahora = DateTime(2026, 12, 1, 9);
    activado = true;
    modoHermano = true;
    tras = 60;
    apagado = 0;
    sesion = ValueNotifier(0);
    modo = ValueNotifier(0);
    enModo = true;
    sesionCerrada = false;
    control = BloqueoHermanos(autenticador: huella, reloj: () => ahora)
      ..activado = (() => activado)
      ..modoHermano = (() => modoHermano)
      ..tras = (() => Duration(seconds: tras))
      ..navegador = (() => nav.currentState)
      ..apagar = () async {
        apagado++;
        activado = false;
      }
      ..sesion = (() => sesion)
      ..modo = (() => modo)
      ..enModoHermano = (() => enModo)
      ..sesionCerrada = (() => sesionCerrada);
  });

  tearDown(() => control.reiniciar());

  /// La pantalla principal de mentira, tapada mientras esté bloqueado.
  Widget app({bool arranqueEnFrio = false}) => MaterialApp(
        navigatorKey: nav,
        scaffoldMessengerKey: Sincronia.avisos,
        home: _Principal(control: control, arranqueEnFrio: arranqueEnFrio),
      );

  final pantalla = find.byType(PantallaBloqueoHermanos);
  final cubierta = find.byKey(const ValueKey('cubierta-bloqueo'));

  void salir() => control.didChangeAppLifecycleState(AppLifecycleState.paused);
  void volver() => control.didChangeAppLifecycleState(AppLifecycleState.resumed);

  testWidgets('apagado, nunca bloquea', (t) async {
    activado = false;
    await t.pumpWidget(app());
    salir();
    ahora = ahora.add(const Duration(hours: 3));
    volver();
    await t.pump();
    expect(control.bloqueado.value, isFalse);
    expect(pantalla, findsNothing);
  });

  testWidgets('pide el desbloqueo solo si estuvo fuera el tiempo elegido', (t) async {
    huella.pendiente = Completer();
    await t.pumpWidget(app());
    salir();
    ahora = ahora.add(const Duration(seconds: 30));
    volver();
    await t.pump();
    expect(control.bloqueado.value, isFalse, reason: '30 s es menos que el minuto elegido');

    salir();
    ahora = ahora.add(const Duration(seconds: 61));
    volver();
    await t.pump();
    expect(control.bloqueado.value, isTrue);
    expect(pantalla, findsOneWidget);
    expect(find.text('Secreto'), findsNothing, reason: 'la pantalla de bloqueo tapa todo');
    huella.pendiente = null;
  });

  testWidgets('"Al salir" bloquea en cada vuelta', (t) async {
    tras = 0;
    huella.pendiente = Completer();
    await t.pumpWidget(app());
    salir();
    ahora = ahora.add(const Duration(seconds: 5));
    volver();
    await t.pump();
    expect(control.bloqueado.value, isTrue);
    huella.pendiente = null;
  });

  testWidgets('Android pasa otra vez por "hidden" al volver: cuenta desde la primera salida', (t) async {
    huella.pendiente = Completer();
    await t.pumpWidget(app());
    control.didChangeAppLifecycleState(AppLifecycleState.hidden);
    control.didChangeAppLifecycleState(AppLifecycleState.paused);
    ahora = ahora.add(const Duration(seconds: 70));
    control.didChangeAppLifecycleState(AppLifecycleState.hidden);
    control.didChangeAppLifecycleState(AppLifecycleState.inactive);
    volver();
    await t.pump();
    expect(control.bloqueado.value, isTrue);
    huella.pendiente = null;
  });

  testWidgets('nunca bloquea el modo administración', (t) async {
    modoHermano = false;
    await t.pumpWidget(app());
    salir();
    ahora = ahora.add(const Duration(hours: 1));
    volver();
    control.bloquear();
    await t.pump();
    expect(control.bloqueado.value, isFalse);
    expect(pantalla, findsNothing);
  });

  testWidgets('no apila dos pantallas de bloqueo', (t) async {
    huella.pendiente = Completer();
    await t.pumpWidget(app());
    control.bloquear();
    control.bloquear();
    salir();
    ahora = ahora.add(const Duration(hours: 1));
    volver();
    await t.pump();
    control.bloquear();
    await t.pump();
    expect(pantalla, findsOneWidget);
    expect(find.byType(PantallaBloqueoHermanos, skipOffstage: false), findsOneWidget);
    expect(control.mostrandoPantalla, isTrue);
    huella.pendiente = null;
  });

  testWidgets('si se cancela o falla la huella sigue bloqueado y deja reintentar', (t) async {
    huella.respuestas.addAll([ResultadoDesbloqueo.cancelado, ResultadoDesbloqueo.listo]);
    await t.pumpWidget(app());
    control.bloquear();
    await t.pump();
    // La huella se pide sola al aparecer.
    await avanzar(t, const Duration(milliseconds: 400));
    expect(huella.veces, 1);
    expect(control.bloqueado.value, isTrue);
    expect(pantalla, findsOneWidget);
    expect(find.byKey(const ValueKey('bloqueo-mensaje')), findsOneWidget);

    // "atrás" no la cierra.
    await nav.currentState!.maybePop();
    await t.pump();
    expect(pantalla, findsOneWidget);

    await t.tap(find.text('Desbloquear'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(huella.veces, 2);
    expect(control.bloqueado.value, isFalse);
    expect(pantalla, findsNothing);
    expect(find.text('Secreto'), findsOneWidget);
  });

  testWidgets('arranque en frío con el bloqueo puesto: tapa antes del primer cuadro', (t) async {
    huella.pendiente = Completer();
    await t.pumpWidget(app(arranqueEnFrio: true));
    // Desde el primer cuadro: la cubierta está encima del contenido.
    expect(control.bloqueado.value, isTrue);
    expect(cubierta, findsOneWidget);
    final excluida = t.widget<ExcludeSemantics>(
      find.descendant(of: find.byType(CubiertaBloqueo), matching: find.byType(ExcludeSemantics)).first,
    );
    expect(excluida.excluding, isTrue);
    await t.pump();
    expect(pantalla, findsOneWidget, reason: 'la pantalla de bloqueo llega en el cuadro siguiente');

    // La huella se pide sola (a los 350 ms) y la pantalla se desvanece.
    huella.pendiente!.complete(ResultadoDesbloqueo.listo);
    await avanzar(t, const Duration(milliseconds: 800));
    expect(cubierta, findsNothing);
    expect(pantalla, findsNothing);
  });

  testWidgets('recién entrado con contraseña no se bloquea al arrancar', (t) async {
    await t.pumpWidget(app(arranqueEnFrio: false));
    await t.pump();
    expect(control.bloqueado.value, isFalse);
    expect(cubierta, findsNothing);
  });

  testWidgets('salir mientras se pide la huella o se usa la cámara no cuenta', (t) async {
    tras = 0;
    await t.pumpWidget(app());
    huella.pendiente = Completer();
    final r = control.autenticar('probar');
    salir();
    ahora = ahora.add(const Duration(minutes: 2));
    volver();
    huella.pendiente = null;
    expect(control.bloqueado.value, isFalse);

    final camara = Completer<String>();
    final foto = control.sinBloquear(() => camara.future);
    salir();
    ahora = ahora.add(const Duration(minutes: 2));
    camara.complete('foto.jpg');
    expect(await foto, 'foto.jpg');
    volver();
    await t.pump();
    expect(control.bloqueado.value, isFalse);
    // El primer intento sigue esperando: se deja terminar.
    control.reiniciar();
    expect(r, isA<Future<ResultadoDesbloqueo>>());
  });

  testWidgets('si al teléfono le quitaron el bloqueo, se suelta y se apaga', (t) async {
    huella.respuestas.add(ResultadoDesbloqueo.sinBloqueo);
    await t.pumpWidget(app());
    control.bloquear();
    await t.pump();
    await avanzar(t, const Duration(milliseconds: 600));
    expect(apagado, 1);
    expect(control.bloqueado.value, isFalse);
    expect(pantalla, findsNothing);
    expect(find.textContaining('ya no tiene bloqueo de pantalla'), findsOneWidget);
  });

  group('al volver desde administración', () {
    /// Pasa al modo administración y vuelve, con la sesión del hermano
    /// guardada (como "Cambiar al modo hermano").
    void irYVolver() {
      enModo = false;
      modoHermano = false;
      modo.value++;
      enModo = true;
      modoHermano = true;
      modo.value++;
    }

    testWidgets('con la sesión guardada se vuelve a pedir el desbloqueo', (t) async {
      huella.pendiente = Completer();
      // Entró con su contraseña: al abrir no se bloquea.
      await t.pumpWidget(app(arranqueEnFrio: false));
      expect(control.bloqueado.value, isFalse);

      irYVolver();
      expect(control.rearmado, isTrue);
      // La pantalla del hermano se vuelve a abrir (sigue marcada como "entró
      // con contraseña", porque fue en esta misma apertura de la app).
      control.iniciar(arranqueEnFrio: false);
      await t.pump();
      expect(control.bloqueado.value, isTrue);
      expect(pantalla, findsOneWidget);
      expect(find.text('Secreto'), findsNothing);
      huella.pendiente = null;
    });

    testWidgets('sin pasar por administración no se vuelve a pedir', (t) async {
      await t.pumpWidget(app(arranqueEnFrio: false));
      control.iniciar(arranqueEnFrio: false);
      await t.pump();
      expect(control.bloqueado.value, isFalse);
    });

    testWidgets('si la sesión se cerró entre medio, tras escribir la contraseña no se pide además', (t) async {
      await t.pumpWidget(app(arranqueEnFrio: false));
      irYVolver();
      sesionCerrada = true;
      sesion.value++;
      sesionCerrada = false;
      control.iniciar(arranqueEnFrio: false);
      await t.pump();
      expect(control.bloqueado.value, isFalse);
    });

    testWidgets('con el bloqueo apagado no se pide', (t) async {
      activado = false;
      await t.pumpWidget(app(arranqueEnFrio: false));
      irYVolver();
      control.iniciar(arranqueEnFrio: false);
      await t.pump();
      expect(control.bloqueado.value, isFalse);
    });
  });

  testWidgets('con la capa de la app, la ruta solo tapa (una sola pantalla de bloqueo)', (t) async {
    control.pantallaEnCapa = true;
    await t.pumpWidget(app());
    control.bloquear();
    await t.pump();
    expect(control.mostrandoPantalla, isTrue);
    expect(find.byKey(const ValueKey('tapa-bloqueo-hermanos')), findsOneWidget);
    expect(pantalla, findsNothing, reason: 'la pantalla de verdad la pinta la capa de main.dart');
    expect(find.text('Secreto'), findsNothing);
    // "atrás" tampoco quita la tapa.
    await nav.currentState!.maybePop();
    await t.pump();
    expect(find.byKey(const ValueKey('tapa-bloqueo-hermanos')), findsOneWidget);
  });

  testWidgets('si la sesión se cierra estando bloqueado, se suelta', (t) async {
    huella.pendiente = Completer();
    await t.pumpWidget(app());
    control.iniciar(arranqueEnFrio: false);
    control.bloquear();
    await t.pump();
    expect(pantalla, findsOneWidget);
    modoHermano = false;
    sesion.value++;
    await avanzar(t, const Duration(milliseconds: 400));
    expect(control.bloqueado.value, isFalse);
    expect(pantalla, findsNothing);
    huella.pendiente = null;
  });
}

class _Principal extends StatefulWidget {
  const _Principal({required this.control, required this.arranqueEnFrio});
  final BloqueoHermanos control;
  final bool arranqueEnFrio;

  @override
  State<_Principal> createState() => _PrincipalState();
}

class _PrincipalState extends State<_Principal> {
  @override
  void initState() {
    super.initState();
    widget.control.iniciar(arranqueEnFrio: widget.arranqueEnFrio);
  }

  @override
  Widget build(BuildContext context) => CubiertaBloqueo(
        control: widget.control,
        child: const Scaffold(body: Center(child: Text('Secreto'))),
      );
}
