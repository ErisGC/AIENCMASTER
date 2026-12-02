import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/config/app_config.dart';
import '../../core/router.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../ajustes_cuenta.dart';
import '../bloqueo_hermanos.dart';
import '../chat/chat_engine.dart' show ChatEngine, ClaveDeRespaldoIncorrecta, RespaldoAntiguo;
import '../member_api.dart';
import '../member_models.dart';
import '../member_session.dart';
import '../member_widgets.dart';
import 'ajustes_comunes.dart';
import 'entrada.dart' show problemaDeClave;
import 'hermanos.dart';

/* ───────────────────────── Pestaña "Yo" ───────────────────────── */

class MeTab extends StatelessWidget {
  const MeTab({super.key});

  Future<void> _restablecer(BuildContext context) async {
    final ok = await confirmar(
      context,
      titulo: 'Restablecer ajustes de la app',
      texto: 'Vuelven como venían el tema, los colores, la letra, las animaciones, la vibración, '
          'la pestaña de inicio y los ajustes del chat en este teléfono. '
          'No cambian tu cuenta, tu privacidad, tus mensajes ni el bloqueo de la app.',
      si: 'Restablecer',
    );
    if (!ok) return;
    await Ajustes.I.restablecer();
    await Locator.theme.setMode(ThemeMode.light);
    await Locator.theme.personalizar(
      limpiarAcento: true,
      limpiarFondoClaro: true,
      limpiarFondoOscuro: true,
      escalaTexto: 1.0,
    );
    Ajustes.I.tocar();
    if (context.mounted) avisar(context, 'Listo. Los ajustes quedaron como venían.');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Locator.member, Ajustes.I]),
      builder: (context, _) {
        final yo = Locator.member.yo;
        if (yo == null) return const SizedBox.shrink();
        return ListView(
          padding: const EdgeInsets.only(bottom: 90),
          children: [
            const SizedBox(height: 20),
            Center(
              child: Semantics(
                button: true,
                label: 'Editar perfil',
                child: GestureDetector(
                  onTap: () => context.push('/m/perfil/editar'),
                  child: Stack(
                    children: [
                      // Mientras la foto nueva sube se ve un poco más tenue.
                      MarcaPendiente(
                        pendiente: Locator.member.fotoLocal != null,
                        child: const AvatarYo(size: 104),
                      ),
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
              _Fila(Icons.palette_outlined, 'Apariencia', 'Tema, colores, letra y con qué pestaña abre', '/m/ajustes/apariencia'),
              _Fila(Icons.notifications_none_rounded, 'Notificaciones', 'Qué te avisamos y en qué horario', '/m/ajustes/notificaciones'),
              _Fila(Icons.forum_outlined, 'Chats', 'Enter, sonidos, fotos, notas de voz y fondo', '/m/ajustes/chats'),
              _Fila(Icons.data_usage_rounded, 'Datos y almacenamiento', 'Ahorro de datos y espacio usado', '/m/ajustes/datos'),
            ]),
            _Grupo('Privacidad y seguridad', [
              _Fila(Icons.shield_outlined, 'Privacidad', 'Quién ve tus datos, quién te escribe y te añade a grupos', '/m/ajustes/privacidad'),
              _Fila(
                Icons.lock_outline_rounded,
                'Seguridad',
                Ajustes.I.bloqueoHermanos ? 'Bloqueo activado y sesiones abiertas' : 'Bloqueo de la app y sesiones abiertas',
                '/m/ajustes/seguridad',
              ),
              _Fila(Icons.block_rounded, 'Personas bloqueadas', null, '/m/ajustes/bloqueados'),
              _Fila(Icons.volume_off_outlined, 'Personas silenciadas', 'No ves sus publicaciones en el muro', '/m/ajustes/silenciados'),
            ]),
            _Grupo('Tu cuenta', [
              _Fila(Icons.cloud_sync_outlined, 'Copia de seguridad del chat', 'Cifrada con una clave que solo tú sabes', '/m/ajustes/respaldo'),
              _Fila(Icons.manage_accounts_outlined, 'Cuenta', 'Contraseña, cerrar sesión, borrar la cuenta', '/m/ajustes/cuenta'),
              ListTile(
                leading: const Icon(Icons.restart_alt_rounded),
                title: const Text('Restablecer ajustes de la app'),
                subtitle: const Text('Deja como venían las preferencias de este teléfono'),
                onTap: () => _restablecer(context),
              ),
            ]),
            _Grupo('AIENC', [
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('Quiénes somos y canales oficiales'),
                onTap: () => BloqueoHermanos.I.sinBloquear(
                  () => launchUrl(Uri.parse('${AppConfig.webBaseUrl}/quienes-somos'), mode: LaunchMode.externalApplication),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Política de tratamiento de datos'),
                onTap: () => BloqueoHermanos.I.sinBloquear(
                  () => launchUrl(Uri.parse('${AppConfig.webBaseUrl}/politica-de-datos'), mode: LaunchMode.externalApplication),
                ),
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

Future<XFile?> _elegirDelTelefono(ImageSource origen) => ImagePicker().pickImage(
      source: origen,
      imageQuality: 85,
      maxWidth: 1080,
    );

/// Guarda cambios del perfil: se ven al instante (en la pestaña Yo y en el
/// resto de la app) y el servidor confirma por detrás. Si los rechaza, el
/// perfil vuelve a como estaba y "Revisar" reabre el editor con lo escrito.
///
/// [cambios] son solo los campos que cambiaron; [borrador], todo lo escrito.
Future<bool> guardarPerfil(
  Map<String, dynamic> cambios, {
  Map<String, dynamic>? borrador,
  NavigatorState? navegador,
}) {
  CambioLocal? cambio;
  return optimista<void>(
    aplicar: () => cambio = Locator.member.cambiarLocal(cambios),
    tarea: () => Locator.m.updateProfile(cambios),
    confirmar: (_) => Locator.member.confirmarCambio(cambio),
    // Vuelve a lo que el servidor tiene, no a otra edición que tampoco se
    // guardó (ver MemberSession.deshacerCambio).
    revertir: (_) => Locator.member.deshacerCambio(cambio),
    queFallo: 'No se guardó tu perfil',
    accion: 'Revisar',
    alAccion: () {
      final n = navegadorRaiz.currentState ?? (navegador != null && navegador.mounted ? navegador : null);
      if (n == null) return;
      GoRouter.of(n.context).push('/m/perfil/editar', extra: borrador ?? cambios);
    },
  );
}

/// Sube una foto de perfil nueva. Se ve enseguida el archivo elegido; cuando
/// el servidor confirma (y la foto nueva ya está descargada) se cambia por la
/// definitiva sin parpadeo.
Future<bool> subirFotoPerfil(XFile f) {
  final antes = Locator.member.yo?.photoUrl;
  return optimista<bool>(
    aplicar: () => Locator.member.ponerFotoLocal(f.path),
    tarea: () async {
      await Locator.m.uploadPhoto(f);
      try {
        await Locator.member.refresh();
        return true;
      } catch (_) {
        // Quedó subida; la dirección nueva llega en el próximo refresco.
        return false;
      }
    },
    confirmar: (refrescado) {
      final url = Locator.member.yo?.photoUrl;
      // Sin la dirección nueva se sigue mostrando el archivo (es la foto real).
      if (!refrescado || url == null || url == antes) return;
      unawaited(_precargar(urlAvatar(url, 120)).whenComplete(() {
        if (Locator.member.fotoLocal == f.path) Locator.member.ponerFotoLocal(null);
      }));
    },
    revertir: (_) {
      if (Locator.member.fotoLocal == f.path) Locator.member.ponerFotoLocal(null);
    },
    queFallo: 'No se subió tu foto nueva',
  );
}

/// Quita la foto de perfil (al instante; vuelve si el servidor no acepta).
Future<bool> quitarFotoPerfil() {
  CambioLocal? cambio;
  return optimista<void>(
    aplicar: () {
      Locator.member.ponerFotoLocal(null);
      cambio = Locator.member.cambiarLocal(const {'photoUrl': null});
    },
    tarea: () => Locator.m.removePhoto(),
    confirmar: (_) => Locator.member.confirmarCambio(cambio),
    revertir: (_) => Locator.member.deshacerCambio(cambio),
    queFallo: 'No se quitó la foto',
  );
}

/// Descarga una foto antes de mostrarla (máximo unos segundos).
Future<void> _precargar(String url) async {
  final ctx = navegadorRaiz.currentContext;
  if (ctx == null) return;
  final listo = Completer<void>();
  final limite = Timer(const Duration(seconds: 8), () {
    if (!listo.isCompleted) listo.complete();
  });
  unawaited(precacheImage(NetworkImage(url), ctx, onError: (_, _) {}).whenComplete(() {
    if (!listo.isCompleted) listo.complete();
  }));
  await listo.future;
  limite.cancel();
}

final _telefonoValido = RegExp(r'^[+\d][\d\s-]{6,19}$');

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key, this.borrador});

  /// Lo que la persona había escrito (cuando el servidor no aceptó el
  /// cambio y se vuelve a abrir con "Revisar").
  final Map<String, dynamic>? borrador;

  /// Cómo se elige la foto (las pruebas ponen una falsa).
  @visibleForTesting
  static Future<XFile?> Function(ImageSource origen) elegirFoto = _elegirDelTelefono;

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final Yo? _yo = Locator.member.yo;
  late final Map<String, dynamic> _inicial = widget.borrador ??
      {
        'displayName': _yo?.displayName ?? '',
        'bio': _yo?.bio,
        'phone': _yo?.phone,
        'birthday': _yo?.birthday,
      };
  late final _nombre = TextEditingController(text: _inicial['displayName'] as String? ?? '');
  late final _bio = TextEditingController(text: _inicial['bio'] as String? ?? '');
  late final _tel = TextEditingController(text: _inicial['phone'] as String? ?? '');
  late String? _cumple = _inicial['birthday'] as String?;
  String? _errNombre;
  String? _errTel;

  @override
  void dispose() {
    _nombre.dispose();
    _bio.dispose();
    _tel.dispose();
    super.dispose();
  }

  Future<void> _foto() async {
    final yo = Locator.member.yo;
    if (yo == null) return;
    final tieneFoto = yo.photoUrl != null || Locator.member.fotoLocal != null;
    final opcion = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Elegir de la galería'), onTap: () => Navigator.pop(c, 'g')),
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Tomar una foto'), onTap: () => Navigator.pop(c, 'c')),
          if (tieneFoto)
            ListTile(leading: const Icon(Icons.delete_outline_rounded), title: const Text('Quitar la foto'), onTap: () => Navigator.pop(c, 'q')),
        ]),
      ),
    );
    if (opcion == null) return;
    if (opcion == 'q') {
      unawaited(quitarFotoPerfil());
      return;
    }
    XFile? f;
    try {
      // La cámara y la galería sacan a la persona de la app: al volver no se
      // pide el desbloqueo.
      f = await BloqueoHermanos.I.sinBloquear(
        () => EditProfileScreen.elegirFoto(opcion == 'c' ? ImageSource.camera : ImageSource.gallery),
      );
    } catch (_) {
      if (mounted) avisar(context, 'No se pudo abrir la ${opcion == 'c' ? 'cámara' : 'galería'}.');
      return;
    }
    if (f == null) return;
    unawaited(subirFotoPerfil(f));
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
    if (d != null && mounted) {
      setState(() => _cumple = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}');
    }
  }

  /// Validación local (la misma que hace el servidor), para no cerrar el
  /// editor con algo que de seguro va a rechazar.
  bool _validar() {
    final nombre = _nombre.text.trim();
    final tel = _tel.text.trim();
    setState(() {
      _errNombre = nombre.length < 2
          ? 'Escribe tu nombre (al menos 2 letras).'
          : nombre.length > 80
              ? 'El nombre es muy largo.'
              : null;
      _errTel = tel.isNotEmpty && !_telefonoValido.hasMatch(tel) ? 'Revisa el número: solo dígitos, espacios o guiones.' : null;
    });
    return _errNombre == null && _errTel == null;
  }

  void _guardar() {
    if (!_validar()) return;
    final escrito = <String, dynamic>{
      'displayName': _nombre.text.trim(),
      'bio': _bio.text.trim().isEmpty ? null : _bio.text.trim(),
      'phone': _tel.text.trim().isEmpty ? null : _tel.text.trim(),
      'birthday': _cumple,
    };
    final actual = Locator.member.yoJson ?? const <String, dynamic>{};
    final cambios = <String, dynamic>{
      for (final e in escrito.entries)
        if (jsonEncode(actual[e.key]) != jsonEncode(e.value)) e.key: e.value,
    };
    // El editor se cierra de una vez: el perfil ya se ve cambiado.
    final nav = Navigator.of(context, rootNavigator: true);
    context.pop();
    if (cambios.isEmpty) return;
    unawaited(guardarPerfil(cambios, borrador: escrito, navegador: nav));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Editar perfil'),
        actions: [TextButton(onPressed: _guardar, child: const Text('Guardar'))],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: Semantics(
              button: true,
              label: 'Cambiar foto',
              child: GestureDetector(
                onTap: _foto,
                child: Column(children: [
                  ListenableBuilder(
                    listenable: Locator.member,
                    builder: (context, _) => MarcaPendiente(
                      pendiente: Locator.member.fotoLocal != null,
                      child: const AvatarYo(size: 96),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text('Cambiar foto', style: TextStyle(color: GemPalette.sapphire, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _nombre,
            textCapitalization: TextCapitalization.words,
            maxLength: 80,
            decoration: InputDecoration(labelText: 'Nombre', errorText: _errNombre, counterText: ''),
            onChanged: (_) {
              if (_errNombre != null) setState(() => _errNombre = null);
            },
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _bio,
            maxLength: 300,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Presentación', hintText: 'Un poco de ti: ministerio, familia, lo que quieras.'),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _tel,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: 'Celular', errorText: _errTel),
            onChanged: (_) {
              if (_errTel != null) setState(() => _errTel = null);
            },
          ),
          const SizedBox(height: 14),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.cake_outlined),
            title: const Text('Cumpleaños'),
            subtitle: Text(_cumple == null || _cumple!.length < 10 ? 'Sin fecha' : cumpleTexto(_cumple!.substring(5))),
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

/* ───────────────────────── Notificaciones ───────────────────────── */

/// Qué avisa la app y en qué horario. Cada control se guarda al tocarlo.
class NotificationSettingsScreen extends StatelessWidget {
  const NotificationSettingsScreen({super.key});

  static const _dias = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
  static const _diasNombre = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];

  Future<void> _hora(BuildContext context, PreferenciasNotif p, bool inicio) async {
    final actual = (inicio ? p.quietStart : p.quietEnd).split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.tryParse(actual.first) ?? 22, minute: int.tryParse(actual.last) ?? 0),
    );
    if (t == null) return;
    final s = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    unawaited(AjustesCuenta.I.avisos.cambiar(
      ['quietHours', inicio ? 'start' : 'end'],
      s,
      queFallo: 'No se guardó la hora del silencio',
    ));
  }

  @override
  Widget build(BuildContext context) {
    final f = AjustesCuenta.I.avisos;
    return ListenableBuilder(
      listenable: Locator.member,
      builder: (context, _) {
        final p = Locator.member.yo?.prefs;
        return Scaffold(
          appBar: AppBar(title: const Text('Notificaciones')),
          body: p == null
              ? const SizedBox.shrink()
              : ListView(
                  padding: const EdgeInsets.only(bottom: 40),
                  children: [
                    const AyudaAjuste('Los cambios se guardan solos.'),
                    const SeccionAjustes('Qué quieres que te avisemos'),
                    for (final c in categoriasNotificacion.entries)
                      SwitchListTile(
                        title: Text(c.value),
                        value: p.categories[c.key] ?? true,
                        onChanged: (v) => f.cambiar(['categories', c.key], v, queFallo: 'No se guardó el cambio en "${c.value}"'),
                      ),
                    const SeccionAjustes('Horario de silencio'),
                    SwitchListTile(
                      title: const Text('No avisar en un horario'),
                      subtitle: const Text('Lo que llegue queda en la campanita y lo ves después.'),
                      value: p.quietEnabled,
                      onChanged: (v) => f.cambiar(['quietHours', 'enabled'], v, queFallo: 'No se guardó el horario de silencio'),
                    ),
                    if (p.quietEnabled) ...[
                      ListTile(
                        title: const Text('Desde'),
                        trailing: Text(p.quietStart, style: const TextStyle(fontWeight: FontWeight.w800)),
                        onTap: () => _hora(context, p, true),
                      ),
                      ListTile(
                        title: const Text('Hasta'),
                        trailing: Text(p.quietEnd, style: const TextStyle(fontWeight: FontWeight.w800)),
                        onTap: () => _hora(context, p, false),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Wrap(
                          spacing: 6,
                          children: [
                            for (var d = 1; d <= 7; d++)
                              Semantics(
                                label: _diasNombre[d - 1],
                                child: FilterChip(
                                  label: Text(_dias[d - 1]),
                                  selected: p.quietDays.contains(d),
                                  onSelected: (v) {
                                    final dias = {...p.quietDays};
                                    v ? dias.add(d) : dias.remove(d);
                                    f.cambiar(
                                      ['quietHours', 'days'],
                                      dias.toList()..sort(),
                                      queFallo: 'No se guardaron los días del silencio',
                                    );
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                      SwitchListTile(
                        title: const Text('Lo urgente sí me puede avisar'),
                        subtitle: const Text('Oración urgente aprobada por un pastor y avisos urgentes de la AIENC.'),
                        value: p.urgentBypassesQuiet,
                        onChanged: (v) => f.cambiar(['urgentBypassesQuiet'], v, queFallo: 'No se guardó el cambio en lo urgente'),
                      ),
                    ],
                    const SeccionAjustes('En la pantalla bloqueada'),
                    SwitchListTile(
                      title: const Text('Mostrar el contenido'),
                      subtitle: const Text('Si lo apagas, solo dirá "Tienes una notificación nueva".'),
                      value: p.showPreview,
                      onChanged: (v) => f.cambiar(['showPreview'], v, queFallo: 'No se guardó el cambio en la pantalla bloqueada'),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

/* ───────────────────────── Privacidad ───────────────────────── */

/// Quién ve mis datos y quién me puede escribir. Cada control se guarda al
/// tocarlo; si el servidor no lo acepta, vuelve a como estaba y se avisa.
class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});

  static const _ver = {
    Audiencia.everyone: 'Todos',
    Audiencia.church: 'Mi iglesia',
    Audiencia.nobody: 'Nadie',
  };
  static const _escribir = {
    Audiencia.everyone: 'Todos',
    Audiencia.church: 'Mi iglesia',
    Audiencia.nobody: 'Nadie nuevo',
  };

  Widget _audiencia(
    String titulo,
    Audiencia valor,
    String campo, {
    required String queFallo,
    Map<Audiencia, String> textos = _ver,
    String? ayuda,
  }) =>
      ListTile(
        title: Text(titulo),
        subtitle: ayuda == null ? null : Text(ayuda),
        trailing: DropdownButton<Audiencia>(
          value: valor,
          underline: const SizedBox.shrink(),
          items: [
            for (final o in textos.entries) DropdownMenuItem(value: o.key, child: Text(o.value)),
          ],
          onChanged: (v) {
            if (v == null || v == valor) return;
            AjustesCuenta.I.privacidad.cambiar([campo], audienciaApi(v), queFallo: queFallo);
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final f = AjustesCuenta.I.privacidad;
    return ListenableBuilder(
      listenable: Locator.member,
      builder: (context, _) {
        final p = Locator.member.yo?.privacy;
        return Scaffold(
          appBar: AppBar(title: const Text('Privacidad')),
          body: p == null
              ? const SizedBox.shrink()
              : ListView(
                  padding: const EdgeInsets.only(bottom: 40),
                  children: [
                    const SeccionAjustes('En el directorio de hermanos'),
                    SwitchListTile(
                      title: const Text('Aparecer en el directorio'),
                      subtitle: const Text(
                        'Si lo apagas, no sales en la lista de hermanos ni en los cumpleaños. '
                        'Quien ya habla contigo puede seguir viendo tu perfil.',
                      ),
                      value: p.directory,
                      onChanged: (v) => f.cambiar(['directory'], v, queFallo: 'No se cambió si apareces en el directorio'),
                    ),
                    _audiencia('Mi celular', p.phone, 'phone', queFallo: 'No se cambió quién ve tu celular'),
                    _audiencia('Mi correo', p.email, 'email', queFallo: 'No se cambió quién ve tu correo'),
                    SwitchListTile(
                      title: const Text('Mostrar mi cumpleaños'),
                      subtitle: const Text('Solo día y mes, nunca el año.'),
                      value: p.birthday,
                      onChanged: (v) => f.cambiar(['birthday'], v, queFallo: 'No se cambió si se ve tu cumpleaños'),
                    ),
                    const SeccionAjustes('Mensajes y grupos'),
                    _audiencia(
                      'Quién puede escribirme',
                      p.messages,
                      'messages',
                      textos: _escribir,
                      ayuda: 'Las conversaciones que ya tienes siguen igual.',
                      queFallo: 'No se cambió quién puede escribirte',
                    ),
                    _audiencia(
                      'Quién puede añadirme a grupos',
                      p.groupAdd,
                      'groupAdd',
                      queFallo: 'No se cambió quién puede añadirte a grupos',
                    ),
                    SwitchListTile(
                      title: const Text('Confirmaciones de lectura'),
                      subtitle: const Text('Si las apagas, los demás no ven cuándo lees y tú tampoco ves cuándo leen lo tuyo.'),
                      value: p.readReceipts,
                      onChanged: (v) => f.cambiar(['readReceipts'], v, queFallo: 'No se cambiaron las confirmaciones de lectura'),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

/* ───────────────────────── Cuenta ───────────────────────── */

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  Future<void> _cambiarClave(BuildContext context) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => const _CambiarClaveDialogo());
    if (ok == true && context.mounted) {
      avisar(context, 'Listo. Cerramos tus otras sesiones por seguridad.');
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
    // El diálogo espera al servidor (es irreversible): si la contraseña no
    // sirve, el error sale ahí mismo y se puede corregir.
    await showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const _BorrarCuentaDialogo());
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Locator.member,
      builder: (context, _) {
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
                subtitle: const Text('Tus mensajes se borran de este teléfono'),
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
      },
    );
  }
}

/// Cierra el diálogo de [context] con [resultado] después de esperar al
/// servidor.
///
/// `Navigator.pop` quitaría lo que esté encima, no necesariamente el
/// diálogo: si la persona salió de la app y al volver se puso la pantalla de
/// bloqueo, se cerraría el bloqueo (que se vuelve a poner) y el diálogo
/// quedaría girando para siempre. Aquí se quita la ruta del propio diálogo.
/// Si lo que hay encima es el bloqueo, se espera a que la persona
/// desbloquee, para que vea el resultado.
void _cerrarDialogo<T>(BuildContext context, T resultado) {
  final ruta = ModalRoute.of(context);
  final nav = ruta?.navigator;
  if (ruta == null || nav == null || !ruta.isActive) return;
  if (ruta.isCurrent) {
    nav.pop(resultado);
    return;
  }
  final bloqueo = BloqueoHermanos.I.bloqueado;
  if (!bloqueo.value) {
    nav.removeRoute(ruta, resultado);
    return;
  }
  void alDesbloquear() {
    if (bloqueo.value) return;
    bloqueo.removeListener(alDesbloquear);
    // El bloqueo se avisa suelto justo antes de quitarse: el diálogo todavía
    // está debajo, por eso se quita la ruta y no se usa pop.
    if (ruta.isActive) nav.removeRoute(ruta, resultado);
  }

  bloqueo.addListener(alDesbloquear);
}

/// Cambiar la contraseña: espera al servidor (verifica la actual y cierra
/// las demás sesiones), con el progreso en el botón y el error en el diálogo.
class _CambiarClaveDialogo extends StatefulWidget {
  const _CambiarClaveDialogo();

  @override
  State<_CambiarClaveDialogo> createState() => _CambiarClaveDialogoState();
}

class _CambiarClaveDialogoState extends State<_CambiarClaveDialogo> {
  final _actual = TextEditingController();
  final _nueva = TextEditingController();
  bool _enviando = false;
  String? _error;

  @override
  void dispose() {
    _actual.dispose();
    _nueva.dispose();
    super.dispose();
  }

  Future<void> _cambiar() async {
    if (_enviando) return;
    if (_actual.text.isEmpty) {
      setState(() => _error = 'Escribe tu contraseña actual.');
      return;
    }
    final problema = problemaDeClave(_nueva.text);
    if (problema != null) {
      setState(() => _error = problema);
      return;
    }
    setState(() {
      _enviando = true;
      _error = null;
    });
    try {
      await Sincronia.I.seguir(Locator.member.changePassword(_actual.text, _nueva.text), silencioso: true);
      if (mounted) _cerrarDialogo(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _enviando = false;
          _error = mensajeDe(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Cambiar contraseña'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          controller: _actual,
          obscureText: true,
          enabled: !_enviando,
          decoration: const InputDecoration(labelText: 'Contraseña actual'),
        ),
        TextField(
          controller: _nueva,
          obscureText: true,
          enabled: !_enviando,
          onSubmitted: (_) => _cambiar(),
          decoration: const InputDecoration(labelText: 'Nueva', helperText: '10 caracteres o más, con letras y números'),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: GemPalette.danger, fontWeight: FontWeight.w600)),
        ],
      ]),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context, false), child: const Text('Cancelar')),
        FilledButton(
          onPressed: _enviando ? null : _cambiar,
          child: _enviando
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Cambiar'),
        ),
      ],
    );
  }
}

class _BorrarCuentaDialogo extends StatefulWidget {
  const _BorrarCuentaDialogo();

  @override
  State<_BorrarCuentaDialogo> createState() => _BorrarCuentaDialogoState();
}

class _BorrarCuentaDialogoState extends State<_BorrarCuentaDialogo> {
  final _clave = TextEditingController();
  bool _borrando = false;
  String? _error;

  @override
  void dispose() {
    _clave.dispose();
    super.dispose();
  }

  Future<void> _borrar() async {
    if (_borrando) return;
    if (_clave.text.isEmpty) {
      setState(() => _error = 'Escribe tu contraseña.');
      return;
    }
    setState(() {
      _borrando = true;
      _error = null;
    });
    try {
      // Al terminar, la sesión se cierra y la app vuelve a la entrada.
      await Sincronia.I.seguir(Locator.member.deleteAccount(_clave.text), silencioso: true);
      if (mounted) _cerrarDialogo<Object?>(context, null);
    } catch (e) {
      if (mounted) {
        setState(() {
          _borrando = false;
          _error = mensajeDe(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Confirma con tu contraseña'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          controller: _clave,
          obscureText: true,
          enabled: !_borrando,
          decoration: const InputDecoration(labelText: 'Contraseña'),
        ),
        if (_borrando) ...[
          const SizedBox(height: 14),
          Text('Borrando tu cuenta', style: TextStyle(color: GemPalette.textMuted)),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: GemPalette.danger, fontWeight: FontWeight.w600)),
        ],
      ]),
      actions: [
        TextButton(onPressed: _borrando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: GemPalette.danger),
          onPressed: _borrando ? null : _borrar,
          child: _borrando
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('Borrar todo'),
        ),
      ],
    );
  }
}

/* ───────────────────────── Copia de seguridad del chat ───────────────────────── */

/// Guardar y recuperar la copia cifrada del chat. Las dos esperan al
/// servidor: guardar, porque la persona necesita saber que la copia existe;
/// recuperar, porque necesita los datos y comprobar las claves.
///
/// Pide dos cosas: la contraseña de la cuenta, que el servidor comprueba
/// antes de entregar o reemplazar la copia (y limita los intentos), y la
/// clave de la copia, que nunca sale del teléfono y es la que de verdad la
/// cifra.
class RespaldoScreen extends StatefulWidget {
  const RespaldoScreen({super.key});

  @override
  State<RespaldoScreen> createState() => _RespaldoScreenState();
}

class _RespaldoScreenState extends State<RespaldoScreen> {
  final _contrasena = TextEditingController();
  final _clave = TextEditingController();
  final _repetir = TextEditingController();

  /// Qué se está haciendo: 'guardar', 'recuperar' o null.
  String? _trabajando;

  /// Lo que salió mal la última vez, bajo los campos.
  String? _error;

  @override
  void dispose() {
    _contrasena.dispose();
    _clave.dispose();
    _repetir.dispose();
    super.dispose();
  }

  String? _revisar(bool guardar) {
    if (_contrasena.text.isEmpty) return 'Escribe la contraseña de tu cuenta.';
    final clave = _clave.text.trim();
    if (clave.isEmpty) return 'Escribe la clave de la copia.';
    if (!guardar) return null;
    final problema = ChatEngine.problemaDeClaveRespaldo(clave);
    if (problema != null) return problema;
    if (_repetir.text.trim() != clave) return 'Las dos claves de la copia no coinciden.';
    return null;
  }

  Future<void> _hacer(bool guardar) async {
    if (_trabajando != null) return;
    final problema = _revisar(guardar);
    if (problema != null) {
      setState(() => _error = problema);
      return;
    }
    final contrasena = _contrasena.text;
    final clave = _clave.text.trim();
    setState(() {
      _error = null;
      _trabajando = guardar ? 'guardar' : 'recuperar';
    });
    try {
      if (guardar) {
        await Sincronia.I.seguir(Locator.chat.respaldar(contrasena: contrasena, clave: clave), silencioso: true);
        _limpiar();
        if (mounted) avisar(context, 'Copia guardada. Sin la clave de la copia nadie la puede abrir, ni la AIENC.');
      } else {
        final n = await Sincronia.I.seguir(Locator.chat.restaurar(contrasena: contrasena, clave: clave), silencioso: true);
        _limpiar();
        if (mounted) avisar(context, n == 0 ? 'Todo estaba al día.' : 'Se recuperaron $n mensajes.');
      }
    } on MemberApiException catch (e) {
      final texto = switch (e.status) {
        403 => 'La contraseña no es correcta.',
        429 => e.message,
        404 when !guardar => 'No tienes copia guardada.',
        _ => e.message,
      };
      if (mounted) setState(() => _error = texto);
    } on RespaldoAntiguo catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } on ClaveDeRespaldoIncorrecta catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } catch (_) {
      if (mounted) setState(() => _error = guardar ? 'No se pudo guardar la copia.' : 'No se pudo recuperar la copia.');
    } finally {
      if (mounted) setState(() => _trabajando = null);
    }
  }

  void _limpiar() {
    _contrasena.clear();
    _clave.clear();
    _repetir.clear();
  }

  Widget _progreso() => const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));

  @override
  Widget build(BuildContext context) {
    final ocupado = _trabajando != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Copia de seguridad del chat')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Text(
          'Tus mensajes solo existen en tu teléfono. Si lo pierdes o cambias de teléfono, '
          'puedes recuperarlos con esta copia.',
          style: TextStyle(color: GemPalette.textMuted, height: 1.5),
        ),
        const SizedBox(height: 10),
        Text(
          'La copia se cifra en tu teléfono con una clave que tú eliges y que nunca se envía. '
          'Sin esa clave la copia no se puede abrir: ni tú, ni la AIENC, ni nadie. Anótala en un lugar seguro.',
          style: TextStyle(color: GemPalette.textPrimary, fontWeight: FontWeight.w600, height: 1.5),
        ),
        const SizedBox(height: 10),
        Text(
          'Para guardar o recuperar la copia también te pedimos la contraseña de tu cuenta.',
          style: TextStyle(color: GemPalette.textMuted, height: 1.5),
        ),
        const SizedBox(height: 18),
        TextField(
          key: const ValueKey('respaldo-contrasena'),
          controller: _contrasena,
          obscureText: true,
          enabled: !ocupado,
          autofillHints: const [AutofillHints.password],
          decoration: const InputDecoration(labelText: 'Contraseña de tu cuenta'),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('respaldo-clave'),
          controller: _clave,
          obscureText: true,
          enabled: !ocupado,
          maxLength: 128,
          decoration: const InputDecoration(
            labelText: 'Clave de la copia',
            helperText: 'Al menos 8 caracteres: letras, números o ambos.',
            helperMaxLines: 2,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          key: const ValueKey('respaldo-repetir'),
          controller: _repetir,
          obscureText: true,
          enabled: !ocupado,
          maxLength: 128,
          decoration: const InputDecoration(
            labelText: 'Repite la clave de la copia',
            helperText: 'Solo al guardar una copia nueva.',
            helperMaxLines: 2,
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            key: const ValueKey('respaldo-error'),
            style: TextStyle(color: GemPalette.danger, fontWeight: FontWeight.w600),
          ),
        ],
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: ocupado ? null : () => _hacer(true),
          icon: _trabajando == 'guardar' ? _progreso() : const Icon(Icons.cloud_upload_outlined),
          label: Text(_trabajando == 'guardar' ? 'Guardando la copia' : 'Guardar copia ahora'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: ocupado ? null : () => _hacer(false),
          icon: _trabajando == 'recuperar' ? _progreso() : const Icon(Icons.cloud_download_outlined),
          label: Text(_trabajando == 'recuperar' ? 'Recuperando mensajes' : 'Recuperar mensajes de la copia'),
        ),
      ]),
    );
  }
}
