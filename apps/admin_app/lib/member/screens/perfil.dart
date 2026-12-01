import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import '../member_api.dart';
import '../member_models.dart';
import '../member_session.dart';
import '../member_widgets.dart';
import 'hermanos.dart';

/* ───────────────────────── Pestaña "Yo" ───────────────────────── */

class MeTab extends StatelessWidget {
  const MeTab({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Locator.member,
      builder: (context, _) {
        final yo = Locator.member.yo;
        if (yo == null) return const SizedBox.shrink();
        return ListView(
          padding: const EdgeInsets.only(bottom: 90),
          children: [
            const SizedBox(height: 20),
            Center(
              child: GestureDetector(
                onTap: () => context.push('/m/perfil/editar'),
                child: Stack(
                  children: [
                    Avatar(name: yo.displayName, url: yo.photoUrl, size: 104),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: CircleAvatar(
                        radius: 16,
                        backgroundColor: GemPalette.sapphire,
                        child: const Icon(Icons.edit_rounded, size: 16, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              yo.displayName,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: GemPalette.textPrimary),
            ),
            Text(yo.churchName, textAlign: TextAlign.center, style: TextStyle(color: GemPalette.textMuted)),
            if (yo.bio != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 10, 32, 0),
                child: Text(yo.bio!, textAlign: TextAlign.center, style: TextStyle(color: GemPalette.textPrimary, height: 1.4)),
              ),
            const SizedBox(height: 14),
            Center(
              child: OutlinedButton.icon(
                onPressed: () => context.push('/m/hermano/${yo.id}'),
                icon: const Icon(Icons.grid_view_rounded),
                label: const Text('Ver mis publicaciones'),
              ),
            ),
            const SizedBox(height: 12),
            _Grupo('Ajustes', [
              _Fila(Icons.palette_outlined, 'Apariencia', 'Colores de fondo, tema y tamaño de letra', '/m/ajustes/apariencia'),
              _Fila(Icons.notifications_none_rounded, 'Notificaciones', 'Qué te avisamos y en qué horario', '/m/ajustes/notificaciones'),
              _Fila(Icons.shield_outlined, 'Privacidad', 'Quién ve tu teléfono, correo y cumpleaños', '/m/ajustes/privacidad'),
              _Fila(Icons.block_rounded, 'Personas bloqueadas', null, '/m/ajustes/bloqueados'),
              _Fila(Icons.cloud_sync_outlined, 'Copia de seguridad del chat', 'Guardada con un PIN que solo tú sabes', '/m/ajustes/respaldo'),
              _Fila(Icons.manage_accounts_outlined, 'Cuenta', 'Contraseña, cerrar sesión, borrar la cuenta', '/m/ajustes/cuenta'),
            ]),
            _Grupo('AIENC', [
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('Quiénes somos y canales oficiales'),
                onTap: () => launchUrl(Uri.parse('${AppConfig.webBaseUrl}/quienes-somos'), mode: LaunchMode.externalApplication),
              ),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Política de tratamiento de datos'),
                onTap: () => launchUrl(Uri.parse('${AppConfig.webBaseUrl}/politica-de-datos'), mode: LaunchMode.externalApplication),
              ),
              ListTile(
                leading: const Icon(Icons.admin_panel_settings_outlined),
                title: const Text('Entrar como administrador'),
                subtitle: const Text('Para pastores y encargados autorizados'),
                onTap: () async {
                  await Locator.modo.set(AppMode.admin);
                  await Locator.authState.bootstrap();
                },
              ),
            ]),
          ],
        );
      },
    );
  }
}

class _Grupo extends StatelessWidget {
  const _Grupo(this.titulo, this.hijos);
  final String titulo;
  final List<Widget> hijos;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: Text(titulo, style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textMuted)),
            ),
            Card(margin: EdgeInsets.zero, child: Column(children: hijos)),
          ],
        ),
      );
}

class _Fila extends StatelessWidget {
  const _Fila(this.icon, this.titulo, this.sub, this.ruta);
  final IconData icon;
  final String titulo;
  final String? sub;
  final String ruta;

  @override
  Widget build(BuildContext context) => ListTile(
        leading: Icon(icon),
        title: Text(titulo),
        subtitle: sub == null ? null : Text(sub!),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.push(ruta),
      );
}

/* ───────────────────────── Editar perfil ───────────────────────── */

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final yo = Locator.member.yo!;
  late final _nombre = TextEditingController(text: yo.displayName);
  late final _bio = TextEditingController(text: yo.bio ?? '');
  late final _tel = TextEditingController(text: yo.phone ?? '');
  late String? _cumple = yo.birthday;
  bool _guardando = false;

  @override
  void dispose() {
    _nombre.dispose();
    _bio.dispose();
    _tel.dispose();
    super.dispose();
  }

  Future<void> _foto() async {
    final opcion = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Elegir de la galería'), onTap: () => Navigator.pop(c, 'g')),
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Tomar una foto'), onTap: () => Navigator.pop(c, 'c')),
          if (yo.photoUrl != null)
            ListTile(leading: const Icon(Icons.delete_outline_rounded), title: const Text('Quitar la foto'), onTap: () => Navigator.pop(c, 'q')),
        ]),
      ),
    );
    if (opcion == null) return;
    try {
      if (opcion == 'q') {
        await Locator.m.removePhoto();
      } else {
        final f = await ImagePicker().pickImage(
          source: opcion == 'c' ? ImageSource.camera : ImageSource.gallery,
          imageQuality: 85,
          maxWidth: 1080,
        );
        if (f == null) return;
        await Locator.m.uploadPhoto(f);
      }
      await Locator.member.refresh();
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) avisar(context, mensajeDe(e));
    }
  }

  Future<void> _elegirCumple() async {
    final inicial = DateTime.tryParse(_cumple ?? '') ?? DateTime(1990, 1, 1);
    final d = await showDatePicker(
      context: context,
      initialDate: inicial,
      firstDate: DateTime(1920),
      lastDate: DateTime.now(),
      helpText: 'Tu cumpleaños (el año no se muestra)',
    );
    if (d != null) {
      setState(() => _cumple = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}');
    }
  }

  Future<void> _guardar() async {
    setState(() => _guardando = true);
    try {
      await Locator.m.updateProfile({
        'displayName': _nombre.text.trim(),
        'bio': _bio.text.trim().isEmpty ? null : _bio.text.trim(),
        'phone': _tel.text.trim().isEmpty ? null : _tel.text.trim(),
        'birthday': _cumple,
      });
      await Locator.member.refresh();
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) avisar(context, mensajeDe(e));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final actual = Locator.member.yo ?? yo;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Editar perfil'),
        actions: [TextButton(onPressed: _guardando ? null : _guardar, child: const Text('Guardar'))],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: GestureDetector(
              onTap: _foto,
              child: Column(children: [
                Avatar(name: actual.displayName, url: actual.photoUrl, size: 96),
                const SizedBox(height: 8),
                Text('Cambiar foto', style: TextStyle(color: GemPalette.sapphire, fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
          const SizedBox(height: 20),
          TextField(controller: _nombre, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Nombre')),
          const SizedBox(height: 14),
          TextField(
            controller: _bio,
            maxLength: 300,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Presentación', hintText: 'Un poco de ti: ministerio, familia, lo que quieras.'),
          ),
          const SizedBox(height: 6),
          TextField(controller: _tel, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Celular')),
          const SizedBox(height: 14),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.cake_outlined),
            title: const Text('Cumpleaños'),
            subtitle: Text(_cumple == null ? 'Sin fecha' : cumpleTexto(_cumple!.substring(5))),
            trailing: _cumple == null
                ? null
                : IconButton(tooltip: 'Quitar', icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _cumple = null)),
            onTap: _elegirCumple,
          ),
        ],
      ),
    );
  }
}

/* ───────────────────────── Apariencia ───────────────────────── */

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

  @override
  Widget build(BuildContext context) {
    final t = Locator.theme;
    return ListenableBuilder(
      listenable: t,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Apariencia')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const _Subtitulo('Tema'),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Claro'), icon: Icon(Icons.light_mode_rounded)),
                ButtonSegment(value: true, label: Text('Oscuro'), icon: Icon(Icons.dark_mode_rounded)),
              ],
              selected: {t.isDark},
              onSelectionChanged: (s) => t.setMode(s.first ? ThemeMode.dark : ThemeMode.light),
            ),
            const SizedBox(height: 22),
            _Subtitulo(t.isDark ? 'Fondo (tema oscuro)' : 'Fondo (tema claro)'),
            _Paleta(
              colores: t.isDark ? _fondosOscuros : _fondosClaros,
              actual: t.isDark ? t.fondoOscuro : t.fondoClaro,
              onElegir: (c) => t.isDark ? t.personalizar(fondoOscuro: c) : t.personalizar(fondoClaro: c),
              onLimpiar: () => t.isDark ? t.personalizar(limpiarFondoOscuro: true) : t.personalizar(limpiarFondoClaro: true),
            ),
            const SizedBox(height: 22),
            const _Subtitulo('Color principal'),
            _Paleta(
              colores: _acentos,
              actual: t.acento,
              onElegir: (c) => t.personalizar(acento: c),
              onLimpiar: () => t.personalizar(limpiarAcento: true),
            ),
            const SizedBox(height: 22),
            const _Subtitulo('Tamaño de letra'),
            Row(
              children: [
                const Text('A', style: TextStyle(fontSize: 14)),
                Expanded(
                  child: Slider(
                    value: t.escalaTexto,
                    min: 0.9,
                    max: 1.3,
                    divisions: 4,
                    label: '${(t.escalaTexto * 100).round()} %',
                    onChanged: (v) => t.personalizar(escalaTexto: v),
                  ),
                ),
                const Text('A', style: TextStyle(fontSize: 24)),
              ],
            ),
            const SizedBox(height: 18),
            Card(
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
            TextButton(
              onPressed: () => t.personalizar(
                limpiarAcento: true,
                limpiarFondoClaro: true,
                limpiarFondoOscuro: true,
                escalaTexto: 1.0,
              ),
              child: const Text('Volver a los colores de la AIENC'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Subtitulo extends StatelessWidget {
  const _Subtitulo(this.t);
  final String t;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(t, style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
      );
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

/* ───────────────────────── Notificaciones ───────────────────────── */

class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() => _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends State<NotificationSettingsScreen> {
  late final PreferenciasNotif _p = PreferenciasNotif.fromJson(Locator.member.yo!.prefs.toJson());
  bool _guardando = false;

  static const _dias = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];

  Future<void> _guardar() async {
    setState(() => _guardando = true);
    try {
      await Locator.m.updateSettings(prefs: _p);
      await Locator.member.refresh();
      if (mounted) avisar(context, 'Guardado.');
    } catch (e) {
      if (mounted) avisar(context, mensajeDe(e));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _hora(bool inicio) async {
    final actual = (inicio ? _p.quietStart : _p.quietEnd).split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(actual[0]), minute: int.parse(actual[1])),
    );
    if (t == null) return;
    final s = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() => inicio ? _p.quietStart = s : _p.quietEnd = s);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notificaciones'),
        actions: [TextButton(onPressed: _guardando ? null : _guardar, child: const Text('Guardar'))],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const _Seccion('Qué quieres que te avisemos'),
          for (final c in categoriasNotificacion.entries)
            SwitchListTile(
              title: Text(c.value),
              value: _p.categories[c.key] ?? true,
              onChanged: (v) => setState(() => _p.categories[c.key] = v),
            ),
          const _Seccion('Horario de silencio'),
          SwitchListTile(
            title: const Text('No avisar en un horario'),
            subtitle: const Text('Lo que llegue queda en la campanita y lo ves después.'),
            value: _p.quietEnabled,
            onChanged: (v) => setState(() => _p.quietEnabled = v),
          ),
          if (_p.quietEnabled) ...[
            ListTile(
              title: const Text('Desde'),
              trailing: Text(_p.quietStart, style: const TextStyle(fontWeight: FontWeight.w800)),
              onTap: () => _hora(true),
            ),
            ListTile(
              title: const Text('Hasta'),
              trailing: Text(_p.quietEnd, style: const TextStyle(fontWeight: FontWeight.w800)),
              onTap: () => _hora(false),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Wrap(
                spacing: 6,
                children: [
                  for (var d = 1; d <= 7; d++)
                    FilterChip(
                      label: Text(_dias[d - 1]),
                      selected: _p.quietDays.contains(d),
                      onSelected: (v) => setState(() => v ? _p.quietDays.add(d) : _p.quietDays.remove(d)),
                    ),
                ],
              ),
            ),
            SwitchListTile(
              title: const Text('Lo urgente sí me puede avisar'),
              subtitle: const Text('Oración urgente aprobada por un pastor y avisos urgentes de la AIENC.'),
              value: _p.urgentBypassesQuiet,
              onChanged: (v) => setState(() => _p.urgentBypassesQuiet = v),
            ),
          ],
          const _Seccion('En la pantalla bloqueada'),
          SwitchListTile(
            title: const Text('Mostrar el contenido'),
            subtitle: const Text('Si lo apagas, solo dirá "Tienes una notificación nueva".'),
            value: _p.showPreview,
            onChanged: (v) => setState(() => _p.showPreview = v),
          ),
        ],
      ),
    );
  }
}

class _Seccion extends StatelessWidget {
  const _Seccion(this.t);
  final String t;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 6),
        child: Text(t, style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.sapphire)),
      );
}

/* ───────────────────────── Privacidad ───────────────────────── */

class PrivacyScreen extends StatefulWidget {
  const PrivacyScreen({super.key});

  @override
  State<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends State<PrivacyScreen> {
  late final Privacidad _p = Privacidad.fromJson(Locator.member.yo!.privacy.toJson());

  Future<void> _guardar() async {
    try {
      await Locator.m.updateSettings(privacy: _p);
      await Locator.member.refresh();
      if (mounted) avisar(context, 'Guardado.');
    } catch (e) {
      if (mounted) avisar(context, mensajeDe(e));
    }
  }

  Widget _audiencia(String titulo, Audiencia valor, ValueChanged<Audiencia> cambio) => ListTile(
        title: Text(titulo),
        trailing: DropdownButton<Audiencia>(
          value: valor,
          underline: const SizedBox.shrink(),
          items: const [
            DropdownMenuItem(value: Audiencia.nobody, child: Text('Nadie')),
            DropdownMenuItem(value: Audiencia.church, child: Text('Mi iglesia')),
            DropdownMenuItem(value: Audiencia.everyone, child: Text('Todos')),
          ],
          onChanged: (v) {
            if (v == null) return;
            setState(() => cambio(v));
            _guardar();
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacidad')),
      body: ListView(
        children: [
          const _Seccion('En el directorio de hermanos'),
          _audiencia('Mi celular', _p.phone, (v) => _p.phone = v),
          _audiencia('Mi correo', _p.email, (v) => _p.email = v),
          SwitchListTile(
            title: const Text('Mostrar mi cumpleaños'),
            subtitle: const Text('Solo día y mes, nunca el año.'),
            value: _p.birthday,
            onChanged: (v) {
              setState(() => _p.birthday = v);
              _guardar();
            },
          ),
          const _Seccion('Mensajes'),
          SwitchListTile(
            title: const Text('Confirmaciones de lectura'),
            subtitle: const Text('Si las apagas, los demás no ven cuándo lees y tú tampoco ves cuándo leen lo tuyo.'),
            value: _p.readReceipts,
            onChanged: (v) {
              setState(() => _p.readReceipts = v);
              _guardar();
            },
          ),
        ],
      ),
    );
  }
}

/* ───────────────────────── Bloqueados ───────────────────────── */

class BlockedScreen extends StatefulWidget {
  const BlockedScreen({super.key});

  @override
  State<BlockedScreen> createState() => _BlockedScreenState();
}

class _BlockedScreenState extends State<BlockedScreen> {
  List<Hermano>? _l;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final l = await Locator.m.blocked();
      if (mounted) setState(() => _l = l);
    } catch (e) {
      if (mounted) avisar(context, mensajeDe(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    return Scaffold(
      appBar: AppBar(title: const Text('Personas bloqueadas')),
      body: l == null
          ? const Center(child: CircularProgressIndicator())
          : l.isEmpty
              ? const Vacio(icon: Icons.check_circle_outline_rounded, titulo: 'No has bloqueado a nadie')
              : ListView(children: [
                  for (final h in l)
                    ListTile(
                      leading: Avatar(name: h.displayName, url: h.photoUrl),
                      title: Text(h.displayName),
                      subtitle: Text(h.churchName ?? ''),
                      trailing: TextButton(
                        onPressed: () async {
                          await Locator.m.block(h.id, false);
                          await _cargar();
                        },
                        child: const Text('Desbloquear'),
                      ),
                    ),
                ]),
    );
  }
}

/* ───────────────────────── Cuenta ───────────────────────── */

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  Future<void> _cambiarClave(BuildContext context) async {
    final actual = TextEditingController();
    final nueva = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cambiar contraseña'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: actual, obscureText: true, decoration: const InputDecoration(labelText: 'Contraseña actual')),
          TextField(
            controller: nueva,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Nueva', helperText: '10 caracteres o más, con letras y números'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cambiar')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await Locator.member.changePassword(actual.text, nueva.text);
      if (context.mounted) avisar(context, 'Listo. Cerramos tus otras sesiones por seguridad.');
    } catch (e) {
      if (context.mounted) avisar(context, mensajeDe(e));
    }
  }

  Future<void> _borrar(BuildContext context) async {
    if (!await confirmar(
      context,
      titulo: 'Borrar mi cuenta',
      texto: 'Se borran tu perfil, tus publicaciones, comentarios y oraciones. No se puede deshacer.',
      si: 'Continuar',
      peligroso: true,
    )) {
      return;
    }
    if (!context.mounted) return;
    final clave = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Confirma con tu contraseña'),
        content: TextField(controller: clave, obscureText: true, decoration: const InputDecoration(labelText: 'Contraseña')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: GemPalette.danger),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Borrar todo'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await Locator.member.deleteAccount(clave.text);
    } catch (e) {
      if (context.mounted) avisar(context, mensajeDe(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final yo = Locator.member.yo;
    return Scaffold(
      appBar: AppBar(title: const Text('Cuenta')),
      body: ListView(
        children: [
          ListTile(leading: const Icon(Icons.mail_outline_rounded), title: const Text('Correo'), subtitle: Text(yo?.email ?? '')),
          ListTile(leading: const Icon(Icons.church_outlined), title: const Text('Iglesia'), subtitle: Text(yo?.churchName ?? '')),
          ListTile(
            leading: const Icon(Icons.password_rounded),
            title: const Text('Cambiar contraseña'),
            onTap: () => _cambiarClave(context),
          ),
          ListTile(
            leading: const Icon(Icons.logout_rounded),
            title: const Text('Cerrar sesión'),
            onTap: () => Locator.member.logout(),
          ),
          const Divider(),
          ListTile(
            leading: Icon(Icons.delete_forever_outlined, color: GemPalette.danger),
            title: Text('Borrar mi cuenta', style: TextStyle(color: GemPalette.danger)),
            onTap: () => _borrar(context),
          ),
        ],
      ),
    );
  }
}

/* ───────────────────────── Copia de seguridad del chat ───────────────────────── */

class RespaldoScreen extends StatefulWidget {
  const RespaldoScreen({super.key});

  @override
  State<RespaldoScreen> createState() => _RespaldoScreenState();
}

class _RespaldoScreenState extends State<RespaldoScreen> {
  final _pin = TextEditingController();
  bool _trabajando = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _hacer(bool guardar) async {
    final pin = _pin.text.trim();
    if (pin.length < 6 || !RegExp(r'^\d+$').hasMatch(pin)) {
      avisar(context, 'El PIN debe tener al menos 6 números.');
      return;
    }
    setState(() => _trabajando = true);
    try {
      if (guardar) {
        await Locator.chat.respaldar(pin);
        if (mounted) avisar(context, 'Copia guardada. Sin este PIN nadie la puede abrir, ni la AIENC.');
      } else {
        final n = await Locator.chat.restaurar(pin);
        if (mounted) avisar(context, n == 0 ? 'Todo estaba al día.' : 'Se recuperaron $n mensajes.');
      }
    } on MemberApiException catch (e) {
      if (mounted) avisar(context, e.status == 404 ? 'No tienes copia guardada.' : e.message);
    } catch (_) {
      if (mounted) avisar(context, guardar ? 'No se pudo guardar la copia.' : 'El PIN no es el correcto.');
    } finally {
      if (mounted) setState(() => _trabajando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Copia de seguridad del chat')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Text(
          'Tus mensajes solo existen en tu teléfono. Si lo pierdes o cambias de teléfono, '
          'puedes recuperarlos con esta copia, que se guarda cifrada con un PIN que solo tú sabes. '
          'Si olvidas el PIN, la copia no se puede abrir: así funciona el cifrado de punta a punta.',
          style: TextStyle(color: GemPalette.textMuted, height: 1.5),
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _pin,
          keyboardType: TextInputType.number,
          obscureText: true,
          maxLength: 12,
          decoration: const InputDecoration(labelText: 'PIN de la copia (6 números o más)'),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _trabajando ? null : () => _hacer(true),
          icon: const Icon(Icons.cloud_upload_outlined),
          label: const Text('Guardar copia ahora'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _trabajando ? null : () => _hacer(false),
          icon: const Icon(Icons.cloud_download_outlined),
          label: const Text('Recuperar mensajes de la copia'),
        ),
        if (_trabajando) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
      ]),
    );
  }
}

