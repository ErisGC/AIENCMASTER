import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:local_auth/local_auth.dart';

import '../core/ajustes/ajustes_app.dart';
import '../core/router.dart';
import '../core/state/locator.dart';
import '../core/sync/sincronia.dart';
import '../core/theme/gem_palette.dart';
import 'member_session.dart';

/// Cómo terminó un intento de desbloqueo.
enum ResultadoDesbloqueo {
  /// La persona se identificó.
  listo,

  /// Canceló, falló la huella o el sistema interrumpió el diálogo.
  cancelado,

  /// El teléfono no tiene huella, rostro, PIN, patrón ni contraseña.
  sinBloqueo,

  /// Demasiados intentos: el teléfono pide esperar.
  esperar,

  /// Otro problema del teléfono.
  error,
}

/// Quien pide la huella o el bloqueo del teléfono. Las pruebas ponen uno
/// falso.
abstract class Autenticador {
  /// ¿El teléfono tiene algún bloqueo (huella, rostro, PIN, patrón)?
  Future<bool> disponible();

  Future<ResultadoDesbloqueo> autenticar(String motivo);
}

/// La huella, el rostro o, si no hay, el PIN o patrón del propio teléfono.
class AutenticadorDelTelefono implements Autenticador {
  final _la = LocalAuthentication();

  @override
  Future<bool> disponible() async {
    try {
      return await _la.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<ResultadoDesbloqueo> autenticar(String motivo) async {
    try {
      final ok = await _la.authenticate(
        localizedReason: motivo,
        // Sin huella sirve el PIN o el patrón del teléfono: así nadie queda
        // por fuera si la huella falla o no está configurada.
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );
      return ok ? ResultadoDesbloqueo.listo : ResultadoDesbloqueo.cancelado;
    } on LocalAuthException catch (e) {
      return switch (e.code) {
        LocalAuthExceptionCode.noCredentialsSet => ResultadoDesbloqueo.sinBloqueo,
        LocalAuthExceptionCode.temporaryLockout ||
        LocalAuthExceptionCode.biometricLockout =>
          ResultadoDesbloqueo.esperar,
        LocalAuthExceptionCode.userCanceled ||
        LocalAuthExceptionCode.systemCanceled ||
        LocalAuthExceptionCode.timeout ||
        LocalAuthExceptionCode.userRequestedFallback ||
        LocalAuthExceptionCode.authInProgress =>
          ResultadoDesbloqueo.cancelado,
        _ => ResultadoDesbloqueo.error,
      };
    } catch (_) {
      return ResultadoDesbloqueo.error;
    }
  }
}

bool _modoHermanoActivo() =>
    Locator.modo.mode == AppMode.member && Locator.member.phase == MemberPhase.active;

/// Bloqueo del modo hermano con la huella o el bloqueo del teléfono.
///
/// Observa por sí mismo cuándo la app sale a segundo plano y, al volver, si
/// pasó el tiempo elegido en Seguridad, pone encima de todo una pantalla de
/// bloqueo que no se puede cerrar sin identificarse. Nunca bloquea el modo
/// administración (ese tiene su propio PIN o huella). En un arranque con una
/// sesión guardada bloquea antes de mostrar nada.
class BloqueoHermanos with WidgetsBindingObserver {
  BloqueoHermanos({Autenticador? autenticador, DateTime Function()? reloj})
      : autenticador = autenticador ?? AutenticadorDelTelefono(),
        reloj = reloj ?? DateTime.now;

  /// Instancia de la app. Las pruebas pueden poner una propia.
  static BloqueoHermanos I = BloqueoHermanos();

  Autenticador autenticador;
  DateTime Function() reloj;

  // Condiciones del entorno. Las pruebas las pueden cambiar.
  bool Function() modoHermano = _modoHermanoActivo;
  bool Function() activado = () => Ajustes.I.bloqueoHermanos;
  Duration Function() tras = () => Duration(seconds: Ajustes.I.bloqueoHermanosTras);
  NavigatorState? Function() navegador = () => navegadorRaiz.currentState;
  Future<void> Function() apagar = () => Ajustes.I.setBloqueoHermanos(false);
  Listenable? Function() sesion = () => Locator.member;

  /// Si está bloqueado ahora. La pantalla principal se tapa mientras sea así.
  final ValueNotifier<bool> bloqueado = ValueNotifier(false);

  bool _iniciado = false;
  Listenable? _escuchada;
  DateTime? _salioA;

  /// Cosas fuera de la app que la persona abrió desde ella (la cámara, la
  /// galería, el propio diálogo de la huella): no cuentan como salir.
  int _fuera = 0;
  bool _autenticando = false;
  Route<void>? _ruta;
  bool _programado = false;
  int _esperasNavegador = 0;

  bool get autenticando => _autenticando;

  /// Se llama al abrir la pantalla principal del hermano (una sola vez por
  /// apertura de la app). Con [arranqueEnFrio] (sesión restaurada, no recién
  /// entrada con contraseña) y el bloqueo encendido, bloquea de una vez.
  void iniciar({required bool arranqueEnFrio}) {
    if (_iniciado) return;
    _iniciado = true;
    WidgetsBinding.instance.addObserver(this);
    final s = sesion();
    _escuchada = s;
    s?.addListener(_alCambiarSesion);
    if (arranqueEnFrio && activado() && modoHermano()) bloquear();
  }

  /// Si la sesión del hermano termina (o se cambia a administración)
  /// estando bloqueado, se suelta: no hay nada que proteger y no debe quedar
  /// la pantalla encima de la entrada.
  void _alCambiarSesion() {
    if (bloqueado.value && !modoHermano()) _soltar();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        if (_fuera > 0 || bloqueado.value) return;
        // Solo la primera salida: al volver, Android pasa otra vez por
        // "hidden" antes de "resumed" y eso no debe reiniciar la cuenta.
        _salioA ??= reloj();
      case AppLifecycleState.resumed:
        final salio = _salioA;
        _salioA = null;
        if (salio == null || _fuera > 0 || bloqueado.value) return;
        if (!activado() || !modoHermano()) return;
        if (reloj().difference(salio) >= tras()) bloquear();
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Bloquea ya (si está en el modo hermano).
  void bloquear() {
    if (!modoHermano()) return;
    if (!bloqueado.value) bloqueado.value = true;
    _mostrar();
  }

  /// Pone la pantalla de bloqueo encima de todo. Nunca dos.
  void _mostrar() {
    if (_ruta != null || !bloqueado.value) return;
    final fase = SchedulerBinding.instance.schedulerPhase;
    final construyendo = fase == SchedulerPhase.persistentCallbacks ||
        fase == SchedulerPhase.transientCallbacks ||
        fase == SchedulerPhase.midFrameMicrotasks;
    final nav = navegador();
    if (nav == null || construyendo) {
      if (_programado) return;
      // Sin navegador todavía (la app está arrancando): se reintenta en los
      // cuadros siguientes. Mientras tanto la pantalla principal va tapada.
      if (nav == null && ++_esperasNavegador > 30) return;
      _programado = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _programado = false;
        _mostrar();
      });
      SchedulerBinding.instance.scheduleFrame();
      return;
    }
    _esperasNavegador = 0;
    final r = PageRouteBuilder<void>(
      opaque: true,
      settings: const RouteSettings(name: 'bloqueo-hermanos'),
      transitionDuration: Duration.zero,
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, _, _) => PantallaBloqueoHermanos(control: this),
      transitionsBuilder: (context, a, _, child) => FadeTransition(opacity: a, child: child),
    );
    _ruta = r;
    nav.push(r).whenComplete(() {
      if (!identical(_ruta, r)) return;
      _ruta = null;
      // La quitó otra navegación sin desbloquear: si sigue haciendo falta,
      // vuelve a ponerse.
      if (bloqueado.value && modoHermano()) {
        _mostrar();
      } else if (bloqueado.value) {
        bloqueado.value = false;
      }
    });
  }

  /// Pide la huella o el bloqueo del teléfono. Mientras el diálogo esté
  /// abierto, salir y volver a la app no cuenta (con el PIN del teléfono,
  /// Android abre otra pantalla y la app pasa a segundo plano).
  Future<ResultadoDesbloqueo> autenticar(String motivo) async {
    _fuera++;
    _autenticando = true;
    try {
      return await autenticador.autenticar(motivo);
    } finally {
      _fuera--;
      _autenticando = false;
      _salioA = null;
    }
  }

  /// Para abrir algo fuera de la app (cámara, galería, un enlace) sin que al
  /// volver se pida el desbloqueo.
  Future<T> sinBloquear<T>(Future<T> Function() trabajo) async {
    _fuera++;
    try {
      return await trabajo();
    } finally {
      _fuera--;
      _salioA = null;
    }
  }

  /// Intento de desbloqueo desde la pantalla de bloqueo.
  Future<ResultadoDesbloqueo> desbloquear() async {
    if (_autenticando) return ResultadoDesbloqueo.cancelado;
    final r = await autenticar('Desbloquea AIENC para seguir');
    switch (r) {
      case ResultadoDesbloqueo.listo:
        _soltar();
      case ResultadoDesbloqueo.sinBloqueo:
        // Le quitaron el bloqueo al teléfono: exigirlo dejaría a la persona
        // por fuera para siempre. Se apaga y se le explica.
        await apagar();
        _soltar();
        Sincronia.avisos.currentState?.showSnackBar(
          const SnackBar(
            content: Text(
              'Tu teléfono ya no tiene bloqueo de pantalla, así que quitamos el de la app. '
              'Puedes volver a ponerlo en Seguridad.',
            ),
            duration: Duration(seconds: 6),
          ),
        );
      case ResultadoDesbloqueo.cancelado:
      case ResultadoDesbloqueo.esperar:
      case ResultadoDesbloqueo.error:
        break;
    }
    return r;
  }

  void _soltar() {
    final r = _ruta;
    _ruta = null;
    _salioA = null;
    if (bloqueado.value) bloqueado.value = false;
    if (r == null || !r.isActive) return;
    final nav = r.navigator;
    if (nav == null) return;
    if (r.isCurrent) {
      nav.pop();
    } else {
      nav.removeRoute(r);
    }
  }

  /// Para pruebas: vuelve al estado inicial y deja de observar.
  @visibleForTesting
  void reiniciar() {
    if (_iniciado) WidgetsBinding.instance.removeObserver(this);
    _escuchada?.removeListener(_alCambiarSesion);
    _escuchada = null;
    _iniciado = false;
    _salioA = null;
    _fuera = 0;
    _autenticando = false;
    _ruta = null;
    _programado = false;
    _esperasNavegador = 0;
    bloqueado.value = false;
  }

  @visibleForTesting
  bool get mostrandoPantalla => _ruta != null;
}

/// Tapa lo que haya debajo mientras el modo hermano está bloqueado. Lo usa la
/// pantalla principal para que, al arrancar con el bloqueo puesto, no se vea
/// nada antes de que aparezca la pantalla de bloqueo.
class CubiertaBloqueo extends StatelessWidget {
  const CubiertaBloqueo({super.key, required this.child, this.control});

  final Widget child;
  final BloqueoHermanos? control;

  @override
  Widget build(BuildContext context) {
    final c = control ?? BloqueoHermanos.I;
    return ValueListenableBuilder<bool>(
      valueListenable: c.bloqueado,
      builder: (context, bloqueado, _) => Stack(
        fit: StackFit.expand,
        children: [
          // El contenido sigue montado (no pierde lo que tenía abierto), pero
          // no se anuncia ni se anima mientras esté tapado.
          ExcludeSemantics(
            excluding: bloqueado,
            child: TickerMode(enabled: !bloqueado, child: child),
          ),
          if (bloqueado)
            Positioned.fill(
              child: ColoredBox(
                key: const ValueKey('cubierta-bloqueo'),
                color: GemPalette.background,
              ),
            ),
        ],
      ),
    );
  }
}

/// Pantalla de bloqueo: ocupa todo y no se cierra con "atrás".
class PantallaBloqueoHermanos extends StatefulWidget {
  const PantallaBloqueoHermanos({super.key, required this.control});

  final BloqueoHermanos control;

  @override
  State<PantallaBloqueoHermanos> createState() => _PantallaBloqueoHermanosState();
}

class _PantallaBloqueoHermanosState extends State<PantallaBloqueoHermanos> {
  bool _esperando = false;
  String? _mensaje;
  Timer? _primero;

  @override
  void initState() {
    super.initState();
    // Se pide la huella sola, con un respiro para que la app termine de
    // volver al frente (si no, Android a veces no muestra el diálogo).
    _primero = Timer(const Duration(milliseconds: 350), _intentar);
  }

  @override
  void dispose() {
    _primero?.cancel();
    super.dispose();
  }

  Future<void> _intentar() async {
    if (_esperando || !mounted) return;
    setState(() {
      _esperando = true;
      _mensaje = null;
    });
    final r = await widget.control.desbloquear();
    if (!mounted) return;
    setState(() {
      _esperando = false;
      _mensaje = switch (r) {
        ResultadoDesbloqueo.listo || ResultadoDesbloqueo.sinBloqueo => null,
        ResultadoDesbloqueo.cancelado => 'No se confirmó. Toca Desbloquear para intentarlo otra vez.',
        ResultadoDesbloqueo.esperar => 'Hubo varios intentos fallidos. Espera un momento y vuelve a intentarlo.',
        ResultadoDesbloqueo.error => 'No pudimos usar el bloqueo del teléfono. Intenta de nuevo.',
      };
    });
  }

  String get _saludo {
    try {
      final nombre = Locator.member.yo?.displayName.trim() ?? '';
      if (nombre.isEmpty) return 'Hola';
      return 'Hola, ${nombre.split(RegExp(r'\s+')).first}';
    } catch (_) {
      return 'Hola';
    }
  }

  @override
  Widget build(BuildContext context) {
    // Sin Scaffold a propósito: los avisos de abajo se quedan en la pantalla
    // de debajo y no se ven (ni se tocan) mientras esté bloqueado.
    return PopScope(
      canPop: false,
      child: Material(
        color: GemPalette.background,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 76,
                    height: 76,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: GemPalette.primaryGradient,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: const Icon(Icons.lock_rounded, color: Colors.white, size: 34),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    _saludo,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: GemPalette.textPrimary),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Para seguir, usa tu huella, tu rostro o el bloqueo de tu teléfono.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: GemPalette.textMuted, height: 1.45),
                  ),
                  if (_mensaje != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      _mensaje!,
                      key: const ValueKey('bloqueo-mensaje'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: GemPalette.danger, fontWeight: FontWeight.w600, height: 1.4),
                    ),
                  ],
                  const SizedBox(height: 26),
                  FilledButton.icon(
                    onPressed: _esperando ? null : _intentar,
                    style: FilledButton.styleFrom(minimumSize: const Size(220, 50)),
                    icon: _esperando
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2))
                        : const Icon(Icons.fingerprint_rounded),
                    label: Text(_esperando ? 'Esperando' : 'Desbloquear'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
