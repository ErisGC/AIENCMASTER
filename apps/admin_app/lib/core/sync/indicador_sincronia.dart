import 'package:flutter/material.dart';

import '../ajustes/ajustes_app.dart';
import '../theme/gem_palette.dart';
import 'sincronia.dart';

/// Círculo pequeño en la esquina de arriba a la derecha, justo debajo de la
/// barra de título: gira mientras algo se guarda, muestra un chulito breve
/// cuando todo quedó y desaparece. Si algo falla, una alerta breve (el aviso
/// de abajo dice qué pasó). No intercepta toques.
///
/// Va una sola vez, encima de todas las pantallas (ver `main.dart`).
class IndicadorSincronia extends StatelessWidget {
  const IndicadorSincronia({super.key, Sincronia? sincronia}) : _s = sincronia;

  final Sincronia? _s;

  @override
  Widget build(BuildContext context) {
    final s = _s ?? Sincronia.I;
    final mq = MediaQuery.of(context);
    return Positioned(
      top: mq.padding.top + kToolbarHeight + 6,
      right: 12 + mq.padding.right,
      child: IgnorePointer(
        child: ListenableBuilder(
          listenable: Listenable.merge([s, Ajustes.I]),
          builder: (context, _) {
            final fase = s.fase;
            final visible = fase != FaseSincronia.quieta;
            final sinAnimar = Ajustes.I.reducirAnimaciones || mq.disableAnimations;
            final dur = sinAnimar ? Duration.zero : const Duration(milliseconds: 220);
            return Semantics(
              liveRegion: true,
              label: switch (fase) {
                FaseSincronia.trabajando => 'Guardando',
                FaseSincronia.lista => 'Guardado',
                FaseSincronia.fallo => 'No se pudo guardar',
                FaseSincronia.quieta => '',
              },
              child: AnimatedOpacity(
                opacity: visible ? 1 : 0,
                duration: dur,
                curve: Curves.easeOut,
                child: AnimatedScale(
                  scale: visible ? 1 : 0.6,
                  duration: dur,
                  curve: Curves.easeOutBack,
                  child: Container(
                    key: const ValueKey('indicador-sincronia'),
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: GemPalette.surfaceElevated,
                      shape: BoxShape.circle,
                      border: Border.all(color: GemPalette.borderSoft),
                      boxShadow: [
                        BoxShadow(
                          color: GemPalette.shadow,
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: AnimatedSwitcher(
                      duration: dur,
                      transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                      child: switch (fase) {
                        FaseSincronia.lista => Icon(
                            Icons.check_rounded,
                            key: const ValueKey('listo'),
                            size: 18,
                            color: GemPalette.emerald,
                          ),
                        FaseSincronia.fallo => Icon(
                            Icons.priority_high_rounded,
                            key: const ValueKey('fallo'),
                            size: 18,
                            color: GemPalette.danger,
                          ),
                        _ => SizedBox(
                            key: const ValueKey('girando'),
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: GemPalette.sapphire,
                              // Con animaciones apagadas queda quieto pero visible.
                              value: sinAnimar ? 0.7 : null,
                            ),
                          ),
                      },
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
