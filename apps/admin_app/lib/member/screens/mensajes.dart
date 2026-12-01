import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import '../chat/chat_engine.dart';
import '../member_api.dart';
import '../member_models.dart';
import '../member_widgets.dart';
import 'muro.dart';

const _azulLeido = Color(0xFF2E9BE6);

/* ───────────────────────── Lista de chats ───────────────────────── */

class ChatsTab extends StatelessWidget {
  const ChatsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final motor = Locator.chat;
    return ListenableBuilder(
      listenable: motor,
      builder: (context, _) {
        if (motor.error != null && !motor.listo) {
          return Vacio(
            icon: Icons.lock_reset_rounded,
            titulo: 'El chat no está listo',
            texto: motor.error,
            accion: 'Reintentar',
            onAccion: () => motor.iniciar(Locator.member.yo!.id),
          );
        }
        if (!motor.listo) {
          return const Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(),
              SizedBox(height: 14),
              Text('Preparando el cifrado de tus mensajes…'),
            ]),
          );
        }
        final yo = Locator.member.yo!.id;
        final chats = motor.chats;
        return RefreshIndicator(
          onRefresh: motor.cargarChats,
          child: chats.isEmpty
              ? ListView(children: [
                  Vacio(
                    icon: Icons.lock_outline_rounded,
                    titulo: 'Tus mensajes',
                    texto: 'Escríbele a un hermano o crea un grupo. Los mensajes van cifrados de punta a punta: solo ustedes los pueden leer.',
                    accion: 'Nuevo mensaje',
                    onAccion: () => nuevoChat(context),
                  ),
                ])
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 90),
                  itemCount: chats.length,
                  separatorBuilder: (_, _) => Divider(height: 1, indent: 76, color: GemPalette.borderSoft),
                  itemBuilder: (_, i) => _ChatTile(c: chats[i], yo: yo),
                ),
        );
      },
    );
  }
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({required this.c, required this.yo});
  final ChatResumen c;
  final String yo;

  @override
  Widget build(BuildContext context) {
    final otro = c.otro(yo);
    final u = c.ultimo;
    final hora = u?.creado ?? c.actividad;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: c.directo
          ? Avatar(name: otro?.displayName ?? '', url: otro?.photoUrl, size: 50)
          : CircleAvatar(
              radius: 25,
              backgroundColor: GemPalette.sapphireWeak,
              child: Icon(c.kind == 'CHANNEL' ? Icons.campaign_rounded : Icons.groups_rounded, color: GemPalette.sapphire),
            ),
      title: Text(c.nombre(yo), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Row(
        children: [
          if (u != null && u.mio) ...[Chulitos(estado: u.estado, tam: 16), const SizedBox(width: 3)],
          Expanded(
            child: Text(
              u == null
                  ? (c.directo ? 'Toca para escribir' : '${c.miembros.length} miembros')
                  : (!c.directo && !u.mio && u.tipo != 'sistema'
                      ? '${_nombreDe(c, u.autorId).split(' ').first}: ${u.vistaPrevia}'
                      : u.vistaPrevia),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (hora != null)
            Text(
              _horaCorta(hora),
              style: TextStyle(fontSize: 12, color: c.noLeidos > 0 ? GemPalette.emerald : GemPalette.textMuted),
            ),
          if (c.noLeidos > 0) ...[
            const SizedBox(height: 4),
            CircleAvatar(
              radius: 11,
              backgroundColor: GemPalette.emerald,
              child: Text('${c.noLeidos}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
            ),
          ],
        ],
      ),
      onTap: () => context.push('/m/chat/${c.id}'),
    );
  }
}

String _nombreDe(ChatResumen c, String id) =>
    c.miembros.where((m) => m.id == id).firstOrNull?.displayName ?? 'Alguien';

String _horaCorta(DateTime t) {
  final hoy = DateTime.now();
  if (t.year == hoy.year && t.month == hoy.month && t.day == hoy.day) return DateFormat('h:mm a', 'es').format(t);
  if (hoy.difference(t).inDays < 7) return DateFormat('EEE', 'es').format(t);
  return DateFormat('d/MM/yy').format(t);
}

/// Los chulitos: reloj, uno gris, dos grises, dos azules (o error).
class Chulitos extends StatelessWidget {
  const Chulitos({super.key, required this.estado, this.tam = 15});
  final EstadoMensaje estado;
  final double tam;

  @override
  Widget build(BuildContext context) {
    final gris = GemPalette.textMuted;
    return switch (estado) {
      EstadoMensaje.enviando => Icon(Icons.schedule_rounded, size: tam - 1, color: gris, semanticLabel: 'Enviando'),
      EstadoMensaje.enviado => Icon(Icons.done_rounded, size: tam, color: gris, semanticLabel: 'Enviado'),
      EstadoMensaje.entregado => Icon(Icons.done_all_rounded, size: tam, color: gris, semanticLabel: 'Entregado'),
      EstadoMensaje.leido => Icon(Icons.done_all_rounded, size: tam, color: _azulLeido, semanticLabel: 'Leído'),
      EstadoMensaje.fallido => Icon(Icons.error_outline_rounded, size: tam, color: GemPalette.danger, semanticLabel: 'No se envió'),
    };
  }
}

/* ───────────────────────── Nuevo chat / grupo ───────────────────────── */

Future<void> nuevoChat(BuildContext context) async {
  final r = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.person_rounded)),
          title: const Text('Mensaje a un hermano'),
          onTap: () => Navigator.pop(c, 'directo'),
        ),
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.groups_rounded)),
          title: const Text('Nuevo grupo'),
          subtitle: const Text('Todos escriben'),
          onTap: () => Navigator.pop(c, 'grupo'),
        ),
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.campaign_rounded)),
          title: const Text('Nuevo canal'),
          subtitle: const Text('Solo los administradores publican; los demás leen'),
          onTap: () => Navigator.pop(c, 'canal'),
        ),
      ]),
    ),
  );
  if (r == null || !context.mounted) return;
  if (r == 'directo') {
    final h = await Navigator.of(context).push<Hermano>(
      MaterialPageRoute(builder: (_) => const ElegirHermanos(unoSolo: true)),
    );
    if (h == null || !context.mounted) return;
    await abrirChatCon(context, h.id);
  } else {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => NuevoGrupoScreen(canal: r == 'canal')),
    );
  }
}

Future<void> abrirChatCon(BuildContext context, String memberId) async {
  try {
    final id = await Locator.chat.abrirDirecto(memberId);
    if (context.mounted) unawaited(context.push('/m/chat/$id'));
  } catch (e) {
    if (context.mounted) avisar(context, mensajeDe(e));
  }
}

/// Buscar y elegir hermanos (uno o varios).
class ElegirHermanos extends StatefulWidget {
  const ElegirHermanos({super.key, this.unoSolo = false, this.excluir = const {}});
  final bool unoSolo;
  final Set<String> excluir;

  @override
  State<ElegirHermanos> createState() => _ElegirHermanosState();
}

class _ElegirHermanosState extends State<ElegirHermanos> {
  final _q = TextEditingController();
  List<Hermano> _l = const [];
  final Map<String, Hermano> _elegidos = {};
  Timer? _espera;

  @override
  void initState() {
    super.initState();
    _buscar();
  }

  @override
  void dispose() {
    _espera?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _buscar() async {
    try {
      final p = await Locator.m.directory(q: _q.text);
      final yo = Locator.member.yo?.id;
      if (mounted) {
        setState(() => _l = p.items.where((h) => h.id != yo && !widget.excluir.contains(h.id)).toList());
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.unoSolo ? 'Escribirle a…' : 'Elegir hermanos'),
        actions: [
          if (!widget.unoSolo)
            TextButton(
              onPressed: _elegidos.isEmpty ? null : () => Navigator.pop(context, _elegidos.values.toList()),
              child: Text('Listo (${_elegidos.length})'),
            ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _q,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Buscar por nombre', prefixIcon: Icon(Icons.search_rounded)),
            onChanged: (_) {
              _espera?.cancel();
              _espera = Timer(const Duration(milliseconds: 300), _buscar);
            },
          ),
        ),
        Expanded(
          child: ListView(children: [
            for (final h in _l)
              widget.unoSolo
                  ? ListTile(
                      leading: Avatar(name: h.displayName, url: h.photoUrl),
                      title: Text(h.displayName),
                      subtitle: Text(h.churchName ?? ''),
                      onTap: () => Navigator.pop(context, h),
                    )
                  : CheckboxListTile(
                      secondary: Avatar(name: h.displayName, url: h.photoUrl),
                      title: Text(h.displayName),
                      subtitle: Text(h.churchName ?? ''),
                      value: _elegidos.containsKey(h.id),
                      onChanged: (v) => setState(() => v == true ? _elegidos[h.id] = h : _elegidos.remove(h.id)),
                    ),
          ]),
        ),
      ]),
    );
  }
}

class NuevoGrupoScreen extends StatefulWidget {
  const NuevoGrupoScreen({super.key, this.canal = false});
  final bool canal;

  @override
  State<NuevoGrupoScreen> createState() => _NuevoGrupoScreenState();
}

class _NuevoGrupoScreenState extends State<NuevoGrupoScreen> {
  final _titulo = TextEditingController();
  List<Hermano> _miembros = const [];
  bool _creando = false;

  @override
  void dispose() {
    _titulo.dispose();
    super.dispose();
  }

  Future<void> _crear() async {
    if (_titulo.text.trim().length < 2) {
      avisar(context, 'Ponle un nombre.');
      return;
    }
    setState(() => _creando = true);
    try {
      final id = await Locator.chat.crearGrupo(_titulo.text.trim(), _miembros.map((h) => h.id).toList(), canal: widget.canal);
      if (!mounted) return;
      Navigator.pop(context);
      unawaited(context.push('/m/chat/$id'));
    } catch (e) {
      if (mounted) avisar(context, mensajeDe(e));
    } finally {
      if (mounted) setState(() => _creando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.canal ? 'Nuevo canal' : 'Nuevo grupo'),
        actions: [TextButton(onPressed: _creando ? null : _crear, child: const Text('Crear'))],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          controller: _titulo,
          maxLength: 80,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: widget.canal ? 'Nombre del canal' : 'Nombre del grupo', hintText: 'Ej: Jóvenes Betania'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () async {
            final l = await Navigator.of(context).push<List<Hermano>>(
              MaterialPageRoute(builder: (_) => const ElegirHermanos()),
            );
            if (l != null) setState(() => _miembros = l);
          },
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: Text(_miembros.isEmpty ? 'Agregar hermanos' : 'Cambiar (${_miembros.length})'),
        ),
        const SizedBox(height: 8),
        for (final h in _miembros)
          ListTile(leading: Avatar(name: h.displayName, url: h.photoUrl, size: 36), title: Text(h.displayName)),
      ]),
    );
  }
}

/* ───────────────────────── Conversación ───────────────────────── */

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.chatId});
  final String chatId;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _texto = TextEditingController();
  final _scroll = ScrollController();
  final _grabadora = AudioRecorder();
  bool _hayTexto = false;
  DateTime? _grabandoDesde;
  Timer? _reloj;

  ChatEngine get _m => Locator.chat;

  @override
  void initState() {
    super.initState();
    _m.chatAbierto = widget.chatId;
    _m.mensajes(widget.chatId).then((_) {
      if (mounted) setState(() {});
      _m.marcarLeido(widget.chatId);
    });
    _texto.addListener(() {
      final hay = _texto.text.trim().isNotEmpty;
      if (hay != _hayTexto) setState(() => _hayTexto = hay);
    });
  }

  @override
  void dispose() {
    if (_m.chatAbierto == widget.chatId) _m.chatAbierto = null;
    _reloj?.cancel();
    _grabadora.dispose();
    _texto.dispose();
    _scroll.dispose();
    super.dispose();
  }

  ChatResumen? get _chat => _m.chat(widget.chatId);
  String get _yo => Locator.member.yo!.id;

  bool get _puedoEscribir {
    final c = _chat;
    if (c == null) return true;
    return c.kind != 'CHANNEL' || c.soyAdmin;
  }

  void _enviarTexto() {
    final t = _texto.text.trim();
    if (t.isEmpty) return;
    _texto.clear();
    HapticFeedback.selectionClick();
    _m.enviar(widget.chatId, tipo: 'texto', texto: t);
  }

  Future<void> _adjuntar() async {
    final op = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Wrap(children: [
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Foto de la galería'), onTap: () => Navigator.pop(c, 'g')),
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Tomar una foto'), onTap: () => Navigator.pop(c, 'c')),
          ListTile(leading: const Icon(Icons.insert_drive_file_outlined), title: const Text('Documento'), onTap: () => Navigator.pop(c, 'd')),
        ]),
      ),
    );
    if (op == null) return;
    if (op == 'd') {
      final r = await FilePicker.platform.pickFiles(withData: false);
      final f = r?.files.single;
      if (f?.path == null) return;
      if ((f!.size) > 24 * 1024 * 1024) {
        if (mounted) avisar(context, 'El documento puede pesar hasta 24 MB.');
        return;
      }
      await _m.enviar(widget.chatId, tipo: 'archivo', media: {'local': f.path, 'name': f.name, 'size': f.size});
      return;
    }
    final foto = await ImagePicker().pickImage(
      source: op == 'c' ? ImageSource.camera : ImageSource.gallery,
      imageQuality: 80,
      maxWidth: 1800,
    );
    if (foto == null) return;
    await _m.enviar(widget.chatId, tipo: 'foto', media: {'local': foto.path, 'name': foto.name});
  }

  Future<void> _grabar() async {
    if (!await _grabadora.hasPermission()) {
      if (mounted) avisar(context, 'Permite el micrófono para enviar notas de voz.');
      return;
    }
    final dir = await getTemporaryDirectory();
    final ruta = '${dir.path}${Platform.pathSeparator}nota_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _grabadora.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000), path: ruta);
    HapticFeedback.mediumImpact();
    setState(() => _grabandoDesde = DateTime.now());
    _reloj = Timer.periodic(const Duration(milliseconds: 500), (_) => setState(() {}));
  }

  Future<void> _terminarGrabacion({required bool enviar}) async {
    _reloj?.cancel();
    final desde = _grabandoDesde;
    final ruta = await _grabadora.stop();
    setState(() => _grabandoDesde = null);
    if (!enviar || ruta == null || desde == null) {
      if (ruta != null) unawaited(File(ruta).delete().then((_) {}, onError: (_) {}));
      return;
    }
    final ms = DateTime.now().difference(desde).inMilliseconds;
    if (ms < 800) return;
    await _m.enviar(widget.chatId, tipo: 'audio', media: {'local': ruta, 'name': 'nota.m4a', 'duracion': ms});
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _m,
      builder: (context, _) {
        final c = _chat;
        final otro = c?.otro(_yo);
        final l = _m.mensajesCargados(widget.chatId).reversed.toList();
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: InkWell(
              onTap: () => context.push('/m/chat/${widget.chatId}/info'),
              child: Row(children: [
                if (c?.directo == true)
                  Avatar(name: otro?.displayName ?? '', url: otro?.photoUrl, size: 38)
                else
                  CircleAvatar(radius: 19, backgroundColor: GemPalette.sapphireWeak, child: Icon(Icons.groups_rounded, color: GemPalette.sapphire, size: 20)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c?.nombre(_yo) ?? 'Chat', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                    Text(
                      c == null ? '' : (c.directo ? 'Toca para ver información' : '${c.miembros.length} miembros'),
                      style: TextStyle(fontSize: 12, color: GemPalette.textMuted),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
          body: Column(children: [
            if (!_m.conectado)
              Container(
                width: double.infinity,
                color: GemPalette.topazWeak,
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text('Conectando… lo que escribas sale apenas haya señal', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: GemPalette.topazText)),
              ),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                reverse: true,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                itemCount: l.length + 1,
                itemBuilder: (context, i) {
                  if (i == l.length) return const _AvisoCifrado();
                  final m = l[i];
                  final anterior = i + 1 < l.length ? l[i + 1] : null;
                  final cambiaDia = anterior == null || !_mismoDia(anterior.creado, m.creado);
                  return Column(children: [
                    if (cambiaDia) _SeparadorDia(m.creado),
                    _Burbuja(
                      m: m,
                      grupo: c?.directo == false,
                      nombre: c == null ? '' : _nombreDe(c, m.autorId),
                      mismoAutorQueAntes: !cambiaDia && anterior.autorId == m.autorId,
                    ),
                  ]);
                },
              ),
            ),
            if (_puedoEscribir) _barra() else Padding(
              padding: const EdgeInsets.all(14),
              child: Text('Solo los administradores publican en este canal.', style: TextStyle(color: GemPalette.textMuted)),
            ),
          ]),
        );
      },
    );
  }

  Widget _barra() {
    final grabando = _grabandoDesde != null;
    final seg = grabando ? DateTime.now().difference(_grabandoDesde!).inSeconds : 0;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(color: GemPalette.surface, borderRadius: BorderRadius.circular(26), border: Border.all(color: GemPalette.borderSoft)),
              child: grabando
                  ? SizedBox(
                      height: 50,
                      child: Row(children: [
                        IconButton(tooltip: 'Cancelar', icon: Icon(Icons.delete_outline_rounded, color: GemPalette.danger), onPressed: () => _terminarGrabacion(enviar: false)),
                        Icon(Icons.fiber_manual_record_rounded, color: GemPalette.danger, size: 14),
                        const SizedBox(width: 6),
                        Text('Grabando ${seg ~/ 60}:${(seg % 60).toString().padLeft(2, '0')}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      ]),
                    )
                  : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      IconButton(tooltip: 'Adjuntar', icon: const Icon(Icons.attach_file_rounded), onPressed: _adjuntar),
                      Expanded(
                        child: TextField(
                          controller: _texto,
                          minLines: 1,
                          maxLines: 6,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            hintText: 'Mensaje',
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Cámara',
                        icon: const Icon(Icons.photo_camera_outlined),
                        onPressed: () async {
                          final f = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 80, maxWidth: 1800);
                          if (f != null) await _m.enviar(widget.chatId, tipo: 'foto', media: {'local': f.path, 'name': f.name});
                        },
                      ),
                    ]),
            ),
          ),
          const SizedBox(width: 6),
          FloatingActionButton.small(
            heroTag: null,
            tooltip: grabando ? 'Enviar nota de voz' : (_hayTexto ? 'Enviar' : 'Grabar nota de voz'),
            onPressed: grabando ? () => _terminarGrabacion(enviar: true) : (_hayTexto ? _enviarTexto : _grabar),
            child: Icon(grabando || _hayTexto ? Icons.send_rounded : Icons.mic_rounded),
          ),
        ]),
      ),
    );
  }
}

bool _mismoDia(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

class _SeparadorDia extends StatelessWidget {
  const _SeparadorDia(this.t);
  final DateTime t;

  @override
  Widget build(BuildContext context) {
    final hoy = DateTime.now();
    final ayer = hoy.subtract(const Duration(days: 1));
    final texto = _mismoDia(t, hoy)
        ? 'Hoy'
        : _mismoDia(t, ayer)
            ? 'Ayer'
            : DateFormat("EEEE d 'de' MMMM", 'es').format(t);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(color: GemPalette.chip, borderRadius: BorderRadius.circular(12)),
        child: Text(texto, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: GemPalette.textMuted)),
      ),
    );
  }
}

class _AvisoCifrado extends StatelessWidget {
  const _AvisoCifrado();

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(24, 8, 24, 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: GemPalette.topazWeak, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Icon(Icons.lock_rounded, size: 16, color: GemPalette.topazText),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Los mensajes de este chat están cifrados de punta a punta. Nadie fuera de él, ni siquiera la AIENC, puede leerlos ni escucharlos.',
              style: TextStyle(fontSize: 12.5, color: GemPalette.topazText, height: 1.35),
            ),
          ),
        ]),
      );
}

class _Burbuja extends StatelessWidget {
  const _Burbuja({required this.m, required this.grupo, required this.nombre, required this.mismoAutorQueAntes});
  final MensajeLocal m;
  final bool grupo;
  final String nombre;
  final bool mismoAutorQueAntes;

  static const _colores = [Color(0xFF2A6BB5), Color(0xFF0E7C70), Color(0xFF7656AE), Color(0xFFB23A54), Color(0xFF8A6512)];

  @override
  Widget build(BuildContext context) {
    if (m.tipo == 'sistema') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(m.texto ?? '', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: GemPalette.textMuted)),
      );
    }
    final mio = m.mio;
    final fondo = mio ? GemPalette.sapphire.withValues(alpha: 0.14) : GemPalette.surface;
    final contenido = switch (m.tipo) {
      'foto' => _Foto(m: m),
      'audio' => _NotaDeVoz(m: m),
      'archivo' => _Archivo(m: m),
      'error' => Text(m.texto ?? '', style: TextStyle(fontStyle: FontStyle.italic, color: GemPalette.textMuted)),
      _ => Text(m.texto ?? '', style: TextStyle(fontSize: 15.5, color: GemPalette.textPrimary, height: 1.35)),
    };
    return Align(
      alignment: mio ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onTap: m.estado == EstadoMensaje.fallido ? () => Locator.chat.reintentar(m) : null,
        onLongPress: () => _opciones(context),
        child: Container(
          margin: EdgeInsets.only(top: mismoAutorQueAntes ? 2 : 8, left: mio ? 54 : 0, right: mio ? 0 : 54),
          padding: const EdgeInsets.fromLTRB(11, 7, 9, 6),
          decoration: BoxDecoration(
            color: fondo,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(mio ? 18 : 4),
              bottomRight: Radius.circular(mio ? 4 : 18),
            ),
            border: Border.all(color: GemPalette.borderSoft),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (grupo && !mio && !mismoAutorQueAntes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(nombre, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: _colores[nombre.hashCode.abs() % _colores.length])),
                ),
              contenido,
              const SizedBox(height: 3),
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (m.estado == EstadoMensaje.fallido && mio)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text('No se envió. Toca para reintentar', style: TextStyle(fontSize: 11, color: GemPalette.danger)),
                  ),
                Text(DateFormat('h:mm a', 'es').format(m.creado), style: TextStyle(fontSize: 11, color: GemPalette.textMuted)),
                if (mio) ...[const SizedBox(width: 4), Chulitos(estado: m.estado)],
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _opciones(BuildContext context) async {
    final op = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Wrap(children: [
          if (m.texto != null && m.tipo == 'texto')
            ListTile(leading: const Icon(Icons.copy_rounded), title: const Text('Copiar'), onTap: () => Navigator.pop(c, 'copiar')),
          if (m.mio && grupo && m.leidoPor.isNotEmpty)
            ListTile(leading: const Icon(Icons.done_all_rounded), title: Text('Leído por ${m.leidoPor.length}'), onTap: () => Navigator.pop(c)),
          if (!m.mio)
            ListTile(leading: const Icon(Icons.flag_outlined), title: const Text('Denunciar este mensaje'), onTap: () => Navigator.pop(c, 'denunciar')),
        ]),
      ),
    );
    if (!context.mounted) return;
    if (op == 'copiar') {
      await Clipboard.setData(ClipboardData(text: m.texto ?? ''));
      if (context.mounted) avisar(context, 'Copiado.');
    } else if (op == 'denunciar') {
      // El servidor no puede leer el mensaje: quien denuncia decide mostrarlo.
      if (!await confirmar(context, titulo: 'Denunciar', texto: 'El texto de este mensaje se enviará al pastor para que lo revise. ¿Continuar?', si: 'Denunciar')) return;
      try {
        await Locator.memberApi.post<void>('/m/reports', {
          'targetType': 'MESSAGE',
          'targetId': m.autorId,
          'reason': 'OFENSIVO',
          'evidence': m.vistaPrevia,
        });
        if (context.mounted) avisar(context, 'Gracias. El pastor lo revisará.');
      } catch (e) {
        if (context.mounted) avisar(context, mensajeDe(e));
      }
    }
  }
}

/// Bytes descifrados de un adjunto (se piden una vez por burbuja).
class _Descifrado extends StatefulWidget {
  const _Descifrado({required this.m, required this.builder});
  final MensajeLocal m;
  final Widget Function(BuildContext, Uint8List?) builder;

  @override
  State<_Descifrado> createState() => _DescifradoState();
}

class _DescifradoState extends State<_Descifrado> {
  Uint8List? _b;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    final media = widget.m.media;
    if (media == null) return;
    Locator.chat.archivo(media, widget.m.id).then((b) {
      if (mounted) setState(() => _b = b);
    }).catchError((Object _) {
      if (mounted) setState(() => _error = true);
    });
  }

  @override
  Widget build(BuildContext context) => _error
      ? Text('No se pudo abrir el archivo.', style: TextStyle(color: GemPalette.textMuted))
      : widget.builder(context, _b);
}

class _Foto extends StatelessWidget {
  const _Foto({required this.m});
  final MensajeLocal m;

  @override
  Widget build(BuildContext context) => _Descifrado(
        m: m,
        builder: (context, b) => ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: b == null
              ? Container(width: 220, height: 180, color: GemPalette.chip, child: const Center(child: CircularProgressIndicator(strokeWidth: 2)))
              : GestureDetector(
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    fullscreenDialog: true,
                    builder: (_) => Scaffold(
                      backgroundColor: Colors.black,
                      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
                      body: Center(child: InteractiveViewer(maxScale: 4, child: Image.memory(b))),
                    ),
                  )),
                  child: Image.memory(b, width: 230, fit: BoxFit.cover),
                ),
        ),
      );
}

class _Archivo extends StatelessWidget {
  const _Archivo({required this.m});
  final MensajeLocal m;

  @override
  Widget build(BuildContext context) {
    final nombre = m.media?['name'] as String? ?? 'Documento';
    final tam = (m.media?['size'] as num?)?.toInt() ?? 0;
    return InkWell(
      onTap: () async {
        try {
          final b = await Locator.chat.archivo(m.media!, m.id);
          await FilePicker.platform.saveFile(fileName: nombre, bytes: b);
        } catch (e) {
          if (context.mounted) avisar(context, 'No se pudo guardar el documento.');
        }
      },
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.insert_drive_file_rounded, color: GemPalette.sapphire, size: 34),
        const SizedBox(width: 8),
        Flexible(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(nombre, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (tam > 0) Text('${(tam / 1024).toStringAsFixed(0)} KB · toca para guardar', style: TextStyle(fontSize: 12, color: GemPalette.textMuted)),
          ]),
        ),
      ]),
    );
  }
}

/// Reproduce la nota de voz desde la memoria: el audio descifrado no queda en el disco.
// StreamAudioSource sigue marcada como experimental en just_audio 0.10, pero
// es la forma de reproducir sin escribir el audio descifrado en un archivo.
// ignore: experimental_member_use
class _FuenteEnMemoria extends StreamAudioSource {
  _FuenteEnMemoria(this.bytes);
  final Uint8List bytes;

  @override
  // ignore: experimental_member_use
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final s = start ?? 0;
    final e = end ?? bytes.length;
    // ignore: experimental_member_use
    return StreamAudioResponse(
      sourceLength: bytes.length,
      contentLength: e - s,
      offset: s,
      stream: Stream.value(bytes.sublist(s, e)),
      contentType: 'audio/mp4',
    );
  }
}

class _NotaDeVoz extends StatefulWidget {
  const _NotaDeVoz({required this.m});
  final MensajeLocal m;

  @override
  State<_NotaDeVoz> createState() => _NotaDeVozState();
}

class _NotaDeVozState extends State<_NotaDeVoz> {
  AudioPlayer? _p;
  bool _cargando = false;

  @override
  void dispose() {
    _p?.dispose();
    super.dispose();
  }

  Future<void> _tocar() async {
    if (_p == null) {
      setState(() => _cargando = true);
      try {
        final b = await Locator.chat.archivo(widget.m.media!, widget.m.id);
        final p = AudioPlayer();
        await p.setAudioSource(_FuenteEnMemoria(b));
        p.playerStateStream.listen((_) {
          if (mounted) setState(() {});
        });
        p.positionStream.listen((_) {
          if (mounted) setState(() {});
        });
        _p = p;
      } catch (_) {
        if (mounted) avisar(context, 'No se pudo reproducir.');
        return;
      } finally {
        if (mounted) setState(() => _cargando = false);
      }
    }
    final p = _p!;
    if (p.playing) {
      await p.pause();
    } else {
      if (p.processingState == ProcessingState.completed) await p.seek(Duration.zero);
      await p.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = Duration(milliseconds: (widget.m.media?['duracion'] as num?)?.toInt() ?? 0);
    final pos = _p?.position ?? Duration.zero;
    final prog = total.inMilliseconds == 0 ? 0.0 : (pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    String t(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    return SizedBox(
      width: 220,
      child: Row(children: [
        IconButton(
          tooltip: _p?.playing == true ? 'Pausar' : 'Reproducir',
          onPressed: _cargando ? null : _tocar,
          icon: _cargando
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(_p?.playing == true ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            LinearProgressIndicator(value: prog, minHeight: 4, borderRadius: BorderRadius.circular(4)),
            const SizedBox(height: 4),
            Text(_p?.playing == true ? t(pos) : t(total), style: TextStyle(fontSize: 11.5, color: GemPalette.textMuted)),
          ]),
        ),
      ]),
    );
  }
}

/* ───────────────────────── Información del chat ───────────────────────── */

class ChatInfoScreen extends StatelessWidget {
  const ChatInfoScreen({super.key, required this.chatId});
  final String chatId;

  @override
  Widget build(BuildContext context) {
    final m = Locator.chat;
    final yo = Locator.member.yo!.id;
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) {
        final c = m.chat(chatId);
        if (c == null) return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));
        final otro = c.otro(yo);
        return Scaffold(
          appBar: AppBar(title: Text(c.directo ? 'Información' : (c.kind == 'CHANNEL' ? 'Canal' : 'Grupo'))),
          body: ListView(children: [
            const SizedBox(height: 16),
            Center(
              child: c.directo
                  ? Avatar(name: otro?.displayName ?? '', url: otro?.photoUrl, size: 90)
                  : CircleAvatar(radius: 45, backgroundColor: GemPalette.sapphireWeak, child: Icon(Icons.groups_rounded, size: 44, color: GemPalette.sapphire)),
            ),
            const SizedBox(height: 10),
            Text(c.nombre(yo), textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
            const SizedBox(height: 14),
            if (c.directo && otro != null) ...[
              ListTile(leading: const Icon(Icons.person_outline_rounded), title: const Text('Ver perfil'), onTap: () => context.push('/m/hermano/${otro.id}')),
              ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: const Text('Verificar el cifrado'),
                subtitle: const Text('Compara el número de seguridad en persona'),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NumeroSeguridadScreen(miembro: otro))),
              ),
              ListTile(
                leading: Icon(Icons.block_rounded, color: GemPalette.danger),
                title: Text('Bloquear a ${otro.displayName}', style: TextStyle(color: GemPalette.danger)),
                onTap: () async {
                  if (!await confirmar(context, titulo: 'Bloquear', texto: 'No podrán escribirse ni ver lo del otro.', si: 'Bloquear')) return;
                  await Locator.m.block(otro.id, true);
                  if (context.mounted) context.go('/m?tab=mensajes');
                },
              ),
            ] else ...[
              if (c.soyAdmin) ...[
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Cambiar el nombre'),
                  onTap: () async {
                    final t = await pedirTexto(context, titulo: 'Nombre', inicial: c.title ?? '');
                    if (t == null) return;
                    try {
                      await Locator.memberApi.patch<void>('/m/chat/$chatId', {'title': t.split('\n').first});
                      await m.refrescarChat(chatId);
                    } catch (e) {
                      if (context.mounted) avisar(context, mensajeDe(e));
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.person_add_alt_1_rounded),
                  title: const Text('Agregar hermanos'),
                  onTap: () async {
                    final l = await Navigator.of(context).push<List<Hermano>>(MaterialPageRoute(
                      builder: (_) => ElegirHermanos(excluir: c.miembros.map((x) => x.id).toSet()),
                    ));
                    if (l == null || l.isEmpty) return;
                    try {
                      await Locator.memberApi.post<void>('/m/chat/$chatId/members', {'memberIds': l.map((h) => h.id).toList()});
                      await m.refrescarChat(chatId);
                    } catch (e) {
                      if (context.mounted) avisar(context, mensajeDe(e));
                    }
                  },
                ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text('${c.miembros.length} miembros', style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textMuted)),
              ),
              for (final x in c.miembros)
                ListTile(
                  leading: Avatar(name: x.displayName, url: x.photoUrl, size: 40),
                  title: Text(x.id == yo ? '${x.displayName} (tú)' : x.displayName),
                  subtitle: x.admin ? const Text('Administrador') : null,
                  trailing: c.soyAdmin && x.id != yo
                      ? PopupMenuButton<String>(
                          tooltip: 'Opciones',
                          onSelected: (v) async {
                            try {
                              if (v == 'sacar') {
                                await Locator.memberApi.delete<void>('/m/chat/$chatId/members/${x.id}');
                              } else {
                                await Locator.memberApi.put<void>('/m/chat/$chatId/members/${x.id}/role', {'role': x.admin ? 'MEMBER' : 'ADMIN'});
                              }
                              await m.refrescarChat(chatId);
                            } catch (e) {
                              if (context.mounted) avisar(context, mensajeDe(e));
                            }
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(value: 'rol', child: Text(x.admin ? 'Quitar de administradores' : 'Hacer administrador')),
                            const PopupMenuItem(value: 'sacar', child: Text('Sacar del grupo')),
                          ],
                        )
                      : null,
                  onTap: x.id == yo ? null : () => context.push('/m/hermano/${x.id}'),
                ),
              const Divider(),
              ListTile(
                leading: Icon(Icons.logout_rounded, color: GemPalette.danger),
                title: Text('Salir del grupo', style: TextStyle(color: GemPalette.danger)),
                onTap: () async {
                  if (!await confirmar(context, titulo: 'Salir', texto: '¿Salir de "${c.nombre(yo)}"?', si: 'Salir', peligroso: true)) return;
                  try {
                    await Locator.memberApi.delete<void>('/m/chat/$chatId/members/$yo');
                    m.chats.removeWhere((x) => x.id == chatId);
                    if (context.mounted) context.go('/m?tab=mensajes');
                  } catch (e) {
                    if (context.mounted) avisar(context, mensajeDe(e));
                  }
                },
              ),
            ],
          ]),
        );
      },
    );
  }
}

class NumeroSeguridadScreen extends StatelessWidget {
  const NumeroSeguridadScreen({super.key, required this.miembro});
  final MiembroChat miembro;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Verificar el cifrado')),
      body: FutureBuilder<String?>(
        future: Locator.chat.numeroDeSeguridadCon(miembro.id),
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          final n = s.data;
          if (n == null) {
            return const Vacio(icon: Icons.info_outline_rounded, titulo: 'Todavía no hay sesión', texto: 'Escríbanse al menos un mensaje y vuelve aquí.');
          }
          final grupos = n.split(' ');
          return ListView(padding: const EdgeInsets.all(24), children: [
            Text(
              'Si en el teléfono de ${miembro.displayName} aparecen los mismos números, nadie se metió en medio de su conversación.',
              textAlign: TextAlign.center,
              style: TextStyle(color: GemPalette.textMuted, height: 1.45),
            ),
            const SizedBox(height: 24),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 18,
              runSpacing: 12,
              children: [
                for (final g in grupos)
                  Text(g, style: TextStyle(fontSize: 22, fontFamily: 'monospace', fontWeight: FontWeight.w700, letterSpacing: 2, color: GemPalette.textPrimary)),
              ],
            ),
          ]);
        },
      ),
    );
  }
}

/// Abre (o crea) el chat directo con un hermano y lleva a él.
class EscribirAScreen extends StatefulWidget {
  const EscribirAScreen({super.key, required this.memberId});
  final String memberId;

  @override
  State<EscribirAScreen> createState() => _EscribirAScreenState();
}

class _EscribirAScreenState extends State<EscribirAScreen> {
  String? _error;

  @override
  void initState() {
    super.initState();
    Locator.chat.abrirDirecto(widget.memberId).then((id) {
      if (mounted) context.pushReplacement('/m/chat/$id');
    }).catchError((Object e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: _error == null
            ? const Center(child: CircularProgressIndicator())
            : Vacio(icon: Icons.chat_bubble_outline_rounded, titulo: 'No se pudo abrir el chat', texto: _error),
      );
}
