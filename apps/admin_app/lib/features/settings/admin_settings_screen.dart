import 'package:flutter/material.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/gem_widgets.dart';
import '../events/preferencias_eventos.dart';

/// Ajustes de la app en el modo administración: apariencia, uso, cronograma,
/// bloqueo y la memoria que guarda este teléfono.
///
/// Todo se aplica en el momento en que se toca, sin botón de guardar: son
/// preferencias de este teléfono y no pasan por el servidor.
class AdminSettingsScreen extends StatefulWidget {
  const AdminSettingsScreen({super.key});

  @override
  State<AdminSettingsScreen> createState() => _AdminSettingsScreenState();
}

class _AdminSettingsScreenState extends State<AdminSettingsScreen> {
  /// Bytes que ocupa la memoria de las listas; null mientras se mide.
  int? _memoria;

  @override
  void initState() {
    super.initState();
    PreferenciasEventos.I.cargar();
    _medirMemoria();
  }

  Future<void> _medirMemoria() async {
    final bytes = await CacheLocal.admin.tamano();
    if (mounted) setState(() => _memoria = bytes);
  }

  static String duracionLegible(int minutos) {
    final h = minutos ~/ 60;
    final m = minutos % 60;
    if (m == 0) return h == 1 ? '1 hora' : '$h horas';
    if (h == 0) return '$m min';
    return '$h h $m min';
  }

  // ── Acciones ─────────────────────────────────────────────────────────────

  Future<bool> _confirmar({
    required String titulo,
    required String texto,
    required String accion,
  }) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titulo),
        content: Text(texto),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: GemPalette.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(accion),
          ),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _borrarMemoria() async {
    final ok = await _confirmar(
      titulo: '¿Borrar la memoria de este teléfono?',
      texto:
          'Las listas se volverán a cargar del servidor la próxima vez que '
          'las abras. Tu sesión y tus ajustes no cambian.',
      accion: 'Borrar memoria',
    );
    if (!ok || !mounted) return;
    // Se ve vacía enseguida; el indicador de la esquina acompaña el borrado.
    setState(() => _memoria = 0);
    Ajustes.I.tocar();
    try {
      await Sincronia.I.seguir(CacheLocal.admin.vaciar());
    } catch (_) {
      // Lo que no se pudo borrar se reemplaza en el siguiente refresco.
    }
    await _medirMemoria();
  }

  Future<void> _restablecer() async {
    final ok = await _confirmar(
      titulo: '¿Restablecer los ajustes de la app?',
      texto:
          'Vuelven a como venían el tema, el tamaño y el grosor de la letra, '
          'las animaciones, la vibración, las preferencias del cronograma y '
          'las del modo hermano en este teléfono. El tiempo de bloqueo, tu '
          'sesión y la memoria no cambian.',
      accion: 'Restablecer',
    );
    if (!ok || !mounted) return;
    await Future.wait([
      Ajustes.I.restablecer(),
      Locator.theme.setMode(ThemeMode.light),
      Locator.theme.personalizar(escalaTexto: 1.0),
      PreferenciasEventos.I.restablecer(),
    ]);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Los ajustes volvieron a como venían.')),
    );
  }

  Future<void> _elegirHora() async {
    final pref = PreferenciasEventos.I;
    final t = await showTimePicker(
      context: context,
      initialTime: pref.horaInicio,
      helpText: 'Hora de inicio de un evento nuevo',
    );
    if (t != null) await pref.setHoraInicio(t);
  }

  // ── UI ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final tema = Locator.theme;
    final ajustes = Ajustes.I;
    final eventos = PreferenciasEventos.I;
    return ListenableBuilder(
      listenable: Listenable.merge([tema, ajustes, eventos]),
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Ajustes de la app')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            const _Seccion('Apariencia'),
            GemCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Etiqueta('Tema'),
                  const SizedBox(height: 8),
                  SegmentedButton<ThemeMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.light,
                        label: Text('Claro'),
                        icon: Icon(Icons.light_mode_outlined),
                      ),
                      ButtonSegment(
                        value: ThemeMode.dark,
                        label: Text('Oscuro'),
                        icon: Icon(Icons.dark_mode_outlined),
                      ),
                      ButtonSegment(
                        value: ThemeMode.system,
                        label: Text('Automático'),
                        icon: Icon(Icons.brightness_auto_outlined),
                      ),
                    ],
                    selected: {tema.mode},
                    onSelectionChanged: (s) {
                      ajustes.tocar();
                      tema.setMode(s.first);
                    },
                  ),
                  const SizedBox(height: 6),
                  _Ayuda(
                    tema.automatico
                        ? 'Sigue al teléfono: ahora se ve '
                              '${tema.isDark ? 'oscuro' : 'claro'}.'
                        : 'Automático cambia solo cuando el teléfono pasa de '
                              'claro a oscuro.',
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(child: _Etiqueta('Tamaño de letra')),
                      Text(
                        tema.escalaTexto == 1.0
                            ? 'Normal'
                            : '${(tema.escalaTexto * 100).round()} %',
                        style: TextStyle(
                          color: GemPalette.textMuted,
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      ExcludeSemantics(
                        child: Text(
                          'A',
                          style: TextStyle(
                            color: GemPalette.textMuted,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          value: tema.escalaTexto.clamp(0.9, 1.3),
                          min: 0.9,
                          max: 1.3,
                          divisions: 4,
                          label: '${(tema.escalaTexto * 100).round()} %',
                          semanticFormatterCallback: (v) =>
                              'Tamaño de letra ${(v * 100).round()} por ciento',
                          onChanged: (v) {
                            // Los pasos son de 10 %: se redondea para que
                            // 1.0 quede exacto (y diga "Normal").
                            final paso = (v * 10).round() / 10;
                            if (paso != tema.escalaTexto) {
                              ajustes.tocar();
                              tema.personalizar(escalaTexto: paso);
                            }
                          },
                        ),
                      ),
                      ExcludeSemantics(
                        child: Text(
                          'A',
                          style: TextStyle(
                            color: GemPalette.textMuted,
                            fontSize: 22,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: GemPalette.emerald,
                    title: const Text('Letra en negrita'),
                    subtitle: const Text('Más gruesa y fácil de leer en toda la app'),
                    value: ajustes.negrita,
                    onChanged: ajustes.setNegrita,
                  ),
                  const SizedBox(height: 6),
                  const _VistaPrevia(),
                ],
              ),
            ),
            const _Seccion('Uso'),
            GemCard(
              padding: const EdgeInsets.fromLTRB(18, 6, 12, 6),
              child: Column(
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: GemPalette.emerald,
                    title: const Text('Reducir animaciones'),
                    subtitle: const Text(
                      'Las pantallas y los avisos aparecen sin movimiento',
                    ),
                    value: ajustes.reducirAnimaciones,
                    onChanged: ajustes.setReducirAnimaciones,
                  ),
                  Divider(height: 1, color: GemPalette.borderSoft),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: GemPalette.emerald,
                    title: const Text('Vibración al confirmar'),
                    subtitle: const Text(
                      'Una vibración corta cuando algo queda hecho',
                    ),
                    value: ajustes.vibracion,
                    onChanged: ajustes.setVibracion,
                  ),
                ],
              ),
            ),
            const _Seccion('Cronograma'),
            GemCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: GemPalette.emerald,
                    title: const Text('La semana empieza el lunes'),
                    subtitle: const Text(
                      'En el calendario de Eventos. Apagado, empieza el domingo.',
                    ),
                    value: eventos.semanaEnLunes,
                    onChanged: eventos.setSemanaEnLunes,
                  ),
                  Divider(height: 18, color: GemPalette.borderSoft),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.schedule, color: GemPalette.emerald),
                    title: const Text('Hora de un evento nuevo'),
                    subtitle: Text(
                      'Empieza a las ${eventos.horaInicio.format(context)}',
                    ),
                    trailing: Icon(
                      Icons.edit_outlined,
                      size: 20,
                      color: GemPalette.textMuted,
                    ),
                    onTap: _elegirHora,
                  ),
                  const SizedBox(height: 4),
                  const _Etiqueta('Duración'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final m in PreferenciasEventos.duraciones)
                        ChoiceChip(
                          label: Text(duracionLegible(m)),
                          selected: eventos.duracionMinutos == m,
                          onSelected: (_) {
                            ajustes.tocar();
                            eventos.setDuracion(m);
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const _Ayuda(
                    'Así abre el formulario de un evento nuevo. Siempre se '
                    'puede cambiar antes de programarlo.',
                  ),
                ],
              ),
            ),
            const _Seccion('Seguridad'),
            GemCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Etiqueta('Bloquear la app al salir después de'),
                  const SizedBox(height: 8),
                  SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 30, label: Text('30 s')),
                      ButtonSegment(value: 60, label: Text('1 min')),
                      ButtonSegment(value: 120, label: Text('2 min')),
                    ],
                    selected: {ajustes.adminBloqueoTras},
                    onSelectionChanged: (s) {
                      ajustes.tocar();
                      ajustes.setAdminBloqueoTras(s.first);
                    },
                  ),
                  const SizedBox(height: 8),
                  const _Ayuda(
                    'Si sales de la app y vuelves después de ese tiempo, se '
                    'pide el PIN o la huella. Dos minutos es el máximo: así '
                    'nadie más ve los datos de la Asociación si el teléfono '
                    'queda a la mano.',
                  ),
                ],
              ),
            ),
            const _Seccion('Memoria de este teléfono'),
            GemCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.sd_storage_outlined, color: GemPalette.sapphire),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _memoria == null
                              ? 'Midiendo…'
                              : _memoria! <= 0
                              ? 'Vacía'
                              : 'Ocupa ${tamanoLegible(_memoria!)}',
                          key: const ValueKey('tamano-memoria'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const _Ayuda(
                    'La app guarda cifradas las últimas listas que viste para '
                    'mostrarlas al instante, incluso sin señal. Se borra sola '
                    'al cerrar sesión.',
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      // Siempre disponible: además del disco hay una copia
                      // rápida en memoria que también se borra.
                      onPressed: _borrarMemoria,
                      icon: const Icon(Icons.delete_sweep_outlined),
                      label: const Text('Borrar memoria'),
                    ),
                  ),
                ],
              ),
            ),
            const _Seccion('Restablecer'),
            GemCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Ayuda(
                    'Devuelve la apariencia, el uso y el cronograma a como '
                    'venían. El tiempo de bloqueo no cambia.',
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: GemPalette.danger,
                      ),
                      onPressed: _restablecer,
                      icon: const Icon(Icons.restart_alt_rounded),
                      label: const Text('Restablecer ajustes de la app'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tamaño en palabras: "Vacía", "12 KB", "1,4 MB" (con coma decimal).
String tamanoLegible(int bytes) {
  if (bytes <= 0) return 'Vacía';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} KB';
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(1).replaceAll('.', ',')} MB';
}

/// Título pequeño de cada grupo de ajustes.
class _Seccion extends StatelessWidget {
  const _Seccion(this.texto);
  final String texto;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Semantics(
      header: true,
      child: Text(
        texto.toUpperCase(),
        style: TextStyle(
          color: GemPalette.textMuted,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
        ),
      ),
    ),
  );
}

class _Etiqueta extends StatelessWidget {
  const _Etiqueta(this.texto);
  final String texto;

  @override
  Widget build(BuildContext context) => Text(
    texto,
    style: TextStyle(
      color: GemPalette.textPrimary,
      fontWeight: FontWeight.w700,
      fontSize: 14,
    ),
  );
}

class _Ayuda extends StatelessWidget {
  const _Ayuda(this.texto);
  final String texto;

  @override
  Widget build(BuildContext context) => Text(
    texto,
    style: TextStyle(color: GemPalette.textMuted, fontSize: 12.5, height: 1.4),
  );
}

/// Muestra cómo queda la letra: es una tarjeta como las del cronograma, así
/// que el cambio se ve sobre algo conocido.
class _VistaPrevia extends StatelessWidget {
  const _VistaPrevia();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Vista previa',
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: GemPalette.chip,
          borderRadius: BorderRadius.circular(16),
          border: Border(left: BorderSide(color: GemPalette.sapphire, width: 4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'ASÍ SE VE',
              style: TextStyle(
                color: GemPalette.textMuted,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Culto de jóvenes',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            Text(
              'Sábado · 7:00 p. m. · Templo central',
              style: TextStyle(
                color: GemPalette.textMuted,
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'El Señor es mi pastor; nada me faltará.',
              style: TextStyle(color: GemPalette.textPrimary, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}
