import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show PredictiveBackEvent;

/// Qué pantalla de bloqueo hay que mostrar.
enum BloqueoVisible {
  ninguno,

  /// PIN o huella del modo administración.
  administracion,

  /// Bloqueo del modo hermano (huella o bloqueo del teléfono).
  hermano,
}

/// Pone las pantallas de bloqueo ENCIMA del navegador de toda la app.
///
/// Antes los bloqueos eran rutas comunes: cualquier diálogo, hoja o pantalla
/// que se abriera después de bloquear (el aviso "¿Eres tú?" que llega al
/// volver, el enlace de una invitación que terminó de crearse, el botón
/// "Revisar" de un aviso de error) quedaba por encima del bloqueo, a la vista
/// de quien tuviera el teléfono. Aquí el bloqueo va fuera del navegador: nada
/// de lo que se abra en él puede taparlo.
///
/// Lo de abajo sigue montado (no se pierde lo que estaba escrito), pero no se
/// pinta, no recibe toques ni el foco, no se anuncia en el lector de pantalla
/// y sus animaciones se detienen.
class CapaDeBloqueo extends StatefulWidget {
  const CapaDeBloqueo({
    super.key,
    required this.child,
    required this.escuchar,
    required this.cual,
    required this.pantalla,
  });

  /// La app (el navegador con todo lo demás).
  final Widget child;

  /// Lo que puede poner o quitar un bloqueo (sesión, modo, bloqueo del
  /// hermano).
  final List<Listenable> escuchar;

  /// Qué bloqueo corresponde ahora.
  final BloqueoVisible Function() cual;

  /// La pantalla de cada bloqueo.
  final Widget Function(BloqueoVisible cual) pantalla;

  @override
  State<CapaDeBloqueo> createState() => _CapaDeBloqueoState();
}

class _CapaDeBloqueoState extends State<CapaDeBloqueo> {
  Listenable? _fuente;
  BloqueoVisible _cual = BloqueoVisible.ninguno;
  bool _programado = false;

  @override
  void initState() {
    super.initState();
    _suscribir();
    _cual = _leer();
  }

  @override
  void didUpdateWidget(covariant CapaDeBloqueo old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.escuchar, widget.escuchar)) {
      _fuente?.removeListener(_alCambiar);
      _suscribir();
    }
    // Lo que diga ahora la condición manda (por ejemplo, tras reconstruir
    // toda la app al cambiar el tema).
    _cual = _leer();
  }

  @override
  void dispose() {
    _fuente?.removeListener(_alCambiar);
    super.dispose();
  }

  void _suscribir() {
    final f = Listenable.merge(widget.escuchar);
    f.addListener(_alCambiar);
    _fuente = f;
  }

  BloqueoVisible _leer() {
    try {
      return widget.cual();
    } catch (_) {
      // Sin poder saberlo (la app aún arranca): no se tapa nada que no exista.
      return BloqueoVisible.ninguno;
    }
  }

  void _alCambiar() {
    final fase = SchedulerBinding.instance.schedulerPhase;
    final construyendo =
        fase == SchedulerPhase.persistentCallbacks ||
        fase == SchedulerPhase.midFrameMicrotasks;
    if (!construyendo) {
      _aplicar();
      return;
    }
    // Un bloqueo puesto mientras se construye la pantalla (por ejemplo, al
    // abrir el modo hermano con una sesión guardada) se aplica al terminar
    // ese cuadro; la pantalla del hermano ya va tapada por su cubierta.
    if (_programado) return;
    _programado = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _programado = false;
      _aplicar();
    });
    SchedulerBinding.instance.scheduleFrame();
  }

  void _aplicar() {
    if (!mounted) return;
    final cual = _leer();
    if (cual != _cual) setState(() => _cual = cual);
  }

  @override
  Widget build(BuildContext context) {
    final tapado = _cual != BloqueoVisible.ninguno;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Siempre los mismos envoltorios (solo cambian sus banderas), para
        // que lo de abajo no se vuelva a crear al bloquear y desbloquear.
        Offstage(
          offstage: tapado,
          child: ExcludeFocus(
            excluding: tapado,
            child: TickerMode(enabled: !tapado, child: widget.child),
          ),
        ),
        if (tapado)
          Positioned.fill(
            child: _Capa(
              key: ValueKey<BloqueoVisible>(_cual),
              child: widget.pantalla(_cual),
            ),
          ),
      ],
    );
  }
}

/// La pantalla de bloqueo con su propio navegador (sus diálogos, como
/// "¿Cerrar sesión?", se abren dentro de la capa) y sus propios avisos: los
/// avisos de la app se quedan debajo y no se pueden tocar desde el bloqueo.
class _Capa extends StatelessWidget {
  const _Capa({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ScaffoldMessenger(
      child: HeroControllerScope.none(
        child: Navigator(
          pages: [
            MaterialPage<void>(
              key: const ValueKey('pantalla-de-bloqueo'),
              child: child,
            ),
          ],
          onDidRemovePage: (_) {},
        ),
      ),
    );
  }
}

/// Con un bloqueo puesto, "atrás" no hace nada: no cierra el bloqueo ni
/// cambia en silencio la pantalla de debajo. Se registra antes que la app
/// (en main) para que el sistema le pregunte primero.
class GuardiaAtras with WidgetsBindingObserver {
  GuardiaAtras(this.hayBloqueo);

  final bool Function() hayBloqueo;

  bool _bloqueado() {
    try {
      return hayBloqueo();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> didPopRoute() async => _bloqueado();

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) => _bloqueado();
}
