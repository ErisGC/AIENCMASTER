import 'package:flutter/material.dart';

import '../ajustes/ajustes_app.dart';
import '../theme/gem_palette.dart';

/// Piezas para que la app se sienta inmediata: esqueletos en lugar de ruedas
/// de carga, elementos que aparecen y se van con suavidad, y la marca de lo
/// que todavía se está guardando.

/// ¿Se pueden animar cosas aquí? (ajuste de la app o del teléfono).
bool animacionesActivas(BuildContext context) =>
    !Ajustes.I.reducirAnimaciones &&
    !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);

Duration duracionSuave(BuildContext context, [int ms = 220]) =>
    animacionesActivas(context) ? Duration(milliseconds: ms) : Duration.zero;

/// Silueta de una lista mientras llega lo primero. Aparece con un pequeño
/// retraso: si la memoria del teléfono responde al instante, ni se ve.
class Esqueleto extends StatefulWidget {
  const Esqueleto({
    super.key,
    this.filas = 6,
    this.alto = 72,
    this.conAvatar = true,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 12),
  });

  final int filas;
  final double alto;
  final bool conAvatar;
  final EdgeInsets padding;

  @override
  State<Esqueleto> createState() => _EsqueletoState();
}

class _EsqueletoState extends State<Esqueleto> with SingleTickerProviderStateMixin {
  late final AnimationController _pulso = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      setState(() => _visible = true);
      if (animacionesActivas(context)) _pulso.repeat(reverse: true);
    });
  }

  @override
  void dispose() {
    _pulso.dispose();
    super.dispose();
  }

  Widget _bloque(double ancho, double alto, {double radio = 8}) => Container(
        width: ancho,
        height: alto,
        decoration: BoxDecoration(
          color: GemPalette.chip,
          borderRadius: BorderRadius.circular(radio),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Cargando',
      child: AnimatedOpacity(
        opacity: _visible ? 1 : 0,
        duration: duracionSuave(context, 180),
        child: FadeTransition(
          opacity: Tween<double>(begin: 1, end: 0.55).animate(_pulso),
          child: ListView.builder(
            physics: const NeverScrollableScrollPhysics(),
            padding: widget.padding,
            itemCount: widget.filas,
            itemBuilder: (context, i) => SizedBox(
              height: widget.alto,
              child: Row(
                children: [
                  if (widget.conAvatar) ...[
                    _bloque(42, 42, radio: 21),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, c) => Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _bloque(c.maxWidth * (0.55 + (i % 3) * 0.12), 13),
                          const SizedBox(height: 9),
                          _bloque(c.maxWidth * (0.8 - (i % 2) * 0.2), 11),
                        ],
                      ),
                    ),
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

/// Lo que todavía se está guardando se ve un poco más tenue; al confirmarse
/// recupera su color. Con [borrando], se pliega y desaparece.
class MarcaPendiente extends StatelessWidget {
  const MarcaPendiente({
    super.key,
    required this.child,
    this.pendiente = false,
    this.borrando = false,
  });

  final Widget child;
  final bool pendiente;
  final bool borrando;

  @override
  Widget build(BuildContext context) {
    final d = duracionSuave(context);
    return AnimatedSize(
      duration: d,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: borrando
          ? const SizedBox(width: double.infinity, height: 0)
          : AnimatedOpacity(
              opacity: pendiente ? 0.6 : 1,
              duration: d,
              child: child,
            ),
    );
  }
}

/// Un elemento nuevo entra con un fundido y un leve desplazamiento.
class AparecerSuave extends StatefulWidget {
  const AparecerSuave({super.key, required this.child, this.retraso = Duration.zero});

  final Widget child;
  final Duration retraso;

  @override
  State<AparecerSuave> createState() => _AparecerSuaveState();
}

class _AparecerSuaveState extends State<AparecerSuave> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!animacionesActivas(context)) {
        _c.value = 1;
        return;
      }
      Future<void>.delayed(widget.retraso, () {
        if (mounted) _c.forward();
      });
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(a),
        child: widget.child,
      ),
    );
  }
}

/// Aviso discreto arriba de una lista cuando lo que se ve viene de la memoria
/// del teléfono porque no hubo conexión.
class AvisoSinConexion extends StatelessWidget {
  const AvisoSinConexion({super.key, this.texto = 'Sin conexión. Ves lo último que se cargó.'});

  final String texto;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: GemPalette.topazWeak,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, size: 18, color: GemPalette.topazText),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              texto,
              style: TextStyle(color: GemPalette.topazText, fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
