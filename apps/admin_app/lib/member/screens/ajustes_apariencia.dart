import 'package:flutter/material.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import 'ajustes_comunes.dart';

/// Apariencia y uso de la app en este teléfono: tema, colores, letra,
/// animaciones, vibración y la pestaña con que abre. Todo es local y se
/// aplica al tocar.
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  static const _fondosClaros = [
    Color(0xFFF3F7FC),
    Color(0xFFFFF8EC),
    Color(0xFFF1F8F4),
    Color(0xFFF7F2FB),
    Color(0xFFFDF1F3),
    Color(0xFFEEF2F5),
    Color(0xFFFFFFFF),
  ];
  static const _fondosOscuros = [
    Color(0xFF0B1220),
    Color(0xFF111111),
    Color(0xFF0E1A14),
    Color(0xFF17112A),
    Color(0xFF1E1212),
    Color(0xFF15191E),
  ];
  static const _acentos = [
    Color(0xFF2A6BB5),
    Color(0xFF0E7C70),
    Color(0xFF7656AE),
    Color(0xFFB23A54),
    Color(0xFFC46A12),
    Color(0xFF1F7A3A),
    Color(0xFF3C4A5C),
  ];

  static const pestanas = {
    'muro': 'Muro',
    'mensajes': 'Mensajes',
    'iglesia': 'Iglesia',
    'hermanos': 'Hermanos',
  };

  @override
  Widget build(BuildContext context) {
    final t = Locator.theme;
    final a = Ajustes.I;
    return ListenableBuilder(
      listenable: Listenable.merge([t, a]),
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Apariencia')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            const SeccionAjustes('Tema'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(value: ThemeMode.light, label: Text('Claro'), icon: Icon(Icons.light_mode_rounded)),
                  ButtonSegment(value: ThemeMode.dark, label: Text('Oscuro'), icon: Icon(Icons.dark_mode_rounded)),
                  ButtonSegment(value: ThemeMode.system, label: Text('Automático'), icon: Icon(Icons.brightness_auto_rounded)),
                ],
                selected: {t.mode},
                showSelectedIcon: false,
                onSelectionChanged: (s) => t.setMode(s.first),
              ),
            ),
            if (t.automatico) const AyudaAjuste('Sigue al teléfono: clara de día y oscura cuando el teléfono pase a oscuro.'),
            SeccionAjustes(t.isDark ? 'Fondo (tema oscuro)' : 'Fondo (tema claro)'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _Paleta(
                colores: t.isDark ? _fondosOscuros : _fondosClaros,
                actual: t.isDark ? t.fondoOscuro : t.fondoClaro,
                onElegir: (c) => t.isDark ? t.personalizar(fondoOscuro: c) : t.personalizar(fondoClaro: c),
                onLimpiar: () => t.isDark ? t.personalizar(limpiarFondoOscuro: true) : t.personalizar(limpiarFondoClaro: true),
              ),
            ),
            const SeccionAjustes('Color principal'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _Paleta(
                colores: _acentos,
                actual: t.acento,
                onElegir: (c) => t.personalizar(acento: c),
                onLimpiar: () => t.personalizar(limpiarAcento: true),
              ),
            ),
            const SeccionAjustes('Letra'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Text('A', style: TextStyle(fontSize: 14)),
                  Expanded(
                    child: Slider(
                      value: t.escalaTexto,
                      min: 0.9,
                      max: 1.3,
                      divisions: 4,
                      label: '${(t.escalaTexto * 100).round()} %',
                      semanticFormatterCallback: (v) => 'Tamaño de letra ${(v * 100).round()} por ciento',
                      onChanged: (v) => t.personalizar(escalaTexto: v),
                    ),
                  ),
                  const Text('A', style: TextStyle(fontSize: 24)),
                ],
              ),
            ),
            SwitchListTile(
              title: const Text('Letra en negrita'),
              subtitle: const Text('Más fácil de leer con poca luz o con letra pequeña.'),
              value: a.negrita,
              onChanged: a.setNegrita,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Así se verá', style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
                      const SizedBox(height: 8),
                      Text('El Señor es mi pastor; nada me faltará.', style: TextStyle(color: GemPalette.textPrimary)),
                      const SizedBox(height: 12),
                      FilledButton(onPressed: () {}, child: const Text('Botón de ejemplo')),
                    ],
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: TextButton(
                  onPressed: () => t.personalizar(
                    limpiarAcento: true,
                    limpiarFondoClaro: true,
                    limpiarFondoOscuro: true,
                    escalaTexto: 1.0,
                  ),
                  child: const Text('Volver a los colores de la AIENC'),
                ),
              ),
            ),
            const SeccionAjustes('Movimiento y tacto'),
            SwitchListTile(
              title: const Text('Reducir animaciones'),
              subtitle: const Text('Las pantallas cambian sin deslizarse ni desvanecerse.'),
              value: a.reducirAnimaciones,
              onChanged: a.setReducirAnimaciones,
            ),
            SwitchListTile(
              title: const Text('Vibración al confirmar'),
              subtitle: const Text('Una vibración corta cuando algo queda hecho.'),
              value: a.vibracion,
              onChanged: a.setVibracion,
            ),
            const SeccionAjustes('Al abrir la app'),
            OpcionesAjuste<String>(
              titulo: 'Empezar en',
              opciones: pestanas,
              valor: a.pestanaInicial,
              onCambio: a.setPestanaInicial,
            ),
          ],
        ),
      ),
    );
  }
}

class _Paleta extends StatelessWidget {
  const _Paleta({required this.colores, required this.actual, required this.onElegir, required this.onLimpiar});
  final List<Color> colores;
  final Color? actual;
  final ValueChanged<Color> onElegir;
  final VoidCallback onLimpiar;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        _Muestra(
          color: null,
          elegido: actual == null,
          onTap: onLimpiar,
        ),
        for (final c in colores)
          _Muestra(color: c, elegido: actual?.toARGB32() == c.toARGB32(), onTap: () => onElegir(c)),
      ],
    );
  }
}

class _Muestra extends StatelessWidget {
  const _Muestra({required this.color, required this.elegido, required this.onTap});
  final Color? color;
  final bool elegido;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: elegido,
      label: color == null ? 'Color de la AIENC' : 'Color',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            gradient: color == null ? GemPalette.primaryGradient : null,
            border: Border.all(color: elegido ? GemPalette.textPrimary : GemPalette.borderSoft, width: elegido ? 3 : 1),
          ),
          child: color == null ? const Icon(Icons.auto_awesome_rounded, size: 18, color: Colors.white) : null,
        ),
      ),
    );
  }
}
