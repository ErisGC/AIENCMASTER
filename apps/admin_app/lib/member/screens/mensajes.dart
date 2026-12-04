import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/router.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../chat/chat_engine.dart';
import '../chat/sonidos_chat.dart';
import '../fondos_chat.dart';
import '../member_api.dart';
import '../member_models.dart';
import '../member_widgets.dart';
import '../bloqueo_hermanos.dart';
import '../muro_almacen.dart';
import '../../core/security/pantalla_segura.dart';

const _azulLeido = Color(0xFF2E9BE6);

/* ───────────────────────── Lista de chats ───────────────────────── */

class ChatsTab extends StatelessWidget {
  const ChatsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final motor = Locator.chat;
    // La lista de chats no sale en capturas ni en la vista de Recientes.
    return ZonaSegura(child: _lista(context, motor));
  }

  Widget _lista(BuildContext context, ChatEngine motor) {
    return ListenableBuilder(
      listenable: motor,
      builder: (context, _) {
        if (motor.error != null && !motor.listo) {
          return Vacio(
            icon: Icons.lock_reset_rounded,
            titulo: 'El chat no está listo',
            texto: motor.error,
            accion: 'Reintentar',
            onAccion: motor.reintentarInicio,
          );
        }
        if (!motor.listo || !motor.chatsCargados) {
          // Solo la primera vez: la silueta de la lista mientras se preparan
          // las llaves y llega la lista. Las siguientes sale de la memoria.
          return Column(children: [
            if (!motor.listo)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Text('Preparando el cifrado de tus mensajes…', style: TextStyle(color: GemPalette.textMuted)),
              ),
            const Expanded(child: Esqueleto(filas: 7)),
          ]);
        }
        final yo = Locator.member.yo!.id;
        final visibles = _deLaLista(motor, archivados: false);
        final archivados = motor.chats.where((c) => c.archivado).toList();
        final cabecera = <Widget>[
          if (motor.sinRed) const AvisoSinConexion(texto: 'Sin conexión. Ves tus chats como estaban.'),
          if (motor.avisoCuenta != null)
            _AvisoChat(
              key: const ValueKey('aviso-telefono-nuevo'),
              icono: Icons.phonelink_lock_rounded,
              texto: motor.avisoCuenta!,
              accion: 'Revisar',
              alAccion: () {
                unawaited(motor.descartarAvisoCuenta());
                context.push('/m/ajustes/seguridad');
              },
              alCerrar: () => unawaited(motor.descartarAvisoCuenta()),
            ),
          if (motor.almacenVolatil)
            const _AvisoChat(
              key: ValueKey('aviso-sin-guardado-seguro'),
              icono: Icons.lock_open_rounded,
              texto: 'Este teléfono no permitió guardar tus mensajes de forma segura. '
                  'Los ves mientras la app esté abierta, pero al cerrarla no quedarán guardados.',
            ),
          if (archivados.isNotEmpty) _FilaArchivados(chats: archivados),
        ];
        return RefreshIndicator(
          onRefresh: motor.cargarChats,
          child: visibles.isEmpty && archivados.isEmpty
              ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                  ...cabecera,
                  Vacio(
                    icon: Icons.lock_outline_rounded,
                    titulo: 'Tus mensajes',
                    texto: 'Escríbele a un hermano o crea un grupo. Los mensajes van cifrados de punta a punta: solo ustedes los pueden leer.',
                    accion: 'Nuevo mensaje',
                    onAccion: () => nuevoChat(context),
                  ),
                ])
              : ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 90),
                  itemCount: cabecera.length + (visibles.isEmpty ? 1 : visibles.length),
                  itemBuilder: (_, i) {
                    if (i < cabecera.length) return cabecera[i];
                    if (visibles.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          'Todos tus chats están en Archivados.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: GemPalette.textMuted),
                        ),
                      );
                    }
                    final c = visibles[i - cabecera.length];
                    return _ChatTile(key: ValueKey(c.id), c: c, yo: yo);
                  },
                ),
        );
      },
    );
  }
}

/// Aviso arriba de la lista de chats (teléfono nuevo en la cuenta, chat que
/// no se puede guardar).
class _AvisoChat extends StatelessWidget {
  const _AvisoChat({super.key, required this.icono, required this.texto, this.accion, this.alAccion, this.alCerrar});
  final IconData icono;
  final String texto;
  final String? accion;
  final VoidCallback? alAccion;
  final VoidCallback? alCerrar;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(12, 10, 12, 2),
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        decoration: BoxDecoration(color: GemPalette.topazWeak, borderRadius: BorderRadius.circular(12)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icono, size: 18, color: GemPalette.topazText),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(texto, style: TextStyle(fontSize: 13, color: GemPalette.topazText, height: 1.35)),
              if (accion != null && alAccion != null)
                TextButton(
                  onPressed: alAccion,
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                  child: Text(accion!),
                ),
            ]),
          ),
          if (alCerrar != null)
            IconButton(
              tooltip: 'Cerrar el aviso',
              icon: Icon(Icons.close_rounded, size: 18, color: GemPalette.topazText),
              onPressed: alCerrar,
            ),
        ]),
      );
}

/// Los chats de la lista principal o de Archivados. El que se está pasando
/// de una a otra sigue en la de origen mientras se pliega.
List<ChatResumen> _deLaLista(ChatEngine motor, {required bool archivados}) =>
    motor.chats.where((c) => c.archivado == archivados || motor.enVuelo(c.id, 'archivo')).toList();

class _FilaArchivados extends StatelessWidget {
  const _FilaArchivados({required this.chats});
  final List<ChatResumen> chats;

  @override
  Widget build(BuildContext context) {
    final sinLeer = chats.where((c) => c.noLeidos > 0).length;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        leading: CircleAvatar(
          radius: 25,
          backgroundColor: GemPalette.chip,
          child: Icon(Icons.archive_outlined, color: GemPalette.textMuted),
        ),
        title: const Text('Archivados', style: TextStyle(fontWeight: FontWeight.w800)),
        trailing: Text(
          sinLeer > 0 ? '$sinLeer sin leer' : '${chats.length}',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: sinLeer > 0 ? GemPalette.emerald : GemPalette.textMuted,
          ),
        ),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ArchivadosScreen())),
      ),
      Divider(height: 1, indent: 76, color: GemPalette.borderSoft),
    ]);
  }
}

/// Los chats archivados. Si alguien escribe en uno, vuelve a la lista.
class ArchivadosScreen extends StatelessWidget {
  const ArchivadosScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final motor = Locator.chat;
    return Scaffold(
      appBar: AppBar(title: const Text('Archivados')),
      body: ListenableBuilder(
        listenable: motor,
        builder: (context, _) {
          final yo = Locator.member.yo?.id ?? '';
          final l = _deLaLista(motor, archivados: true);
          if (l.isEmpty) {
            return const Vacio(
              icon: Icons.archive_outlined,
              titulo: 'Nada archivado',
              texto: 'Los chats que archives quedan aquí, sin estorbar en tu lista.',
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: l.length + 1,
            itemBuilder: (_, i) {
              if (i == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                  child: Text(
                    'Si alguien te escribe en un chat archivado, vuelve a tu lista.',
                    style: TextStyle(fontSize: 13, color: GemPalette.textMuted),
                  ),
                );
              }
              final c = l[i - 1];
              return _ChatTile(key: ValueKey(c.id), c: c, yo: yo, enArchivados: true);
            },
          );
        },
      ),
    );
  }
}

/// Foto de la persona (directo) o ícono del grupo o canal.
class _AvatarChat extends StatelessWidget {
  const _AvatarChat({required this.c, required this.yo, required this.tam});
  final ChatResumen? c;
  final String yo;
  final double tam;

  @override
  Widget build(BuildContext context) {
    final c = this.c;
    if (c != null && c.directo) {
      final o = c.otro(yo);
      return Avatar(name: o?.displayName ?? '', url: o?.photoUrl, size: tam);
    }
    return CircleAvatar(
      radius: tam / 2,
      backgroundColor: GemPalette.sapphireWeak,
      child: Icon(
        c?.canal == true ? Icons.campaign_rounded : Icons.groups_rounded,
        color: GemPalette.sapphire,
        size: tam * 0.5,
      ),
    );
  }
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({super.key, required this.c, required this.yo, this.enArchivados = false});
  final ChatResumen c;
  final String yo;
  final bool enArchivados;

  @override
  Widget build(BuildContext context) {
    final motor = Locator.chat;
    final u = c.ultimo;
    final hora = u?.creado ?? c.actividad;
    final mudo = c.silenciadoAhora;
    return MarcaPendiente(
      pendiente: c.creando || motor.cambiando(c.id),
      // Se está pasando a la otra lista (archivar o sacar de Archivados).
      borrando: c.archivado != enArchivados,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: _AvatarChat(c: c, yo: yo, tam: 50),
          title: Text(c.nombre(yo), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: c.creando
              ? Text(c.canal ? 'Creando el canal…' : 'Creando el grupo…', maxLines: 1)
              : Row(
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
                  style: TextStyle(fontSize: 12, color: c.noLeidos > 0 && !mudo ? GemPalette.emerald : GemPalette.textMuted),
                ),
              const SizedBox(height: 4),
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (mudo)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(Icons.notifications_off_rounded, size: 17, color: GemPalette.textMuted, semanticLabel: 'Silenciado'),
                  ),
                if (c.fijado)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(Icons.push_pin_rounded, size: 17, color: GemPalette.textMuted, semanticLabel: 'Fijado'),
                  ),
                if (c.noLeidos > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: CircleAvatar(
                      radius: 11,
                      // Silenciado: el número se ve, pero sin llamar la atención.
                      backgroundColor: mudo ? GemPalette.textMuted : GemPalette.emerald,
                      child: Text('${c.noLeidos}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                  ),
              ]),
            ],
          ),
          onTap: () => context.push('/m/chat/${c.id}'),
          onLongPress: c.creando ? null : () => opcionesDeChat(context, c),
        ),
        Divider(height: 1, indent: 76, color: GemPalette.borderSoft),
      ]),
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

/// Hasta cuándo está silenciado: "Siempre", "Hasta hoy a las 9:30 p. m."…
String _hastaCuando(ChatResumen c) {
  final t = c.silenciadoHasta;
  if (t == null) return 'Siempre';
  final hoy = DateTime.now();
  final hora = DateFormat('h:mm a', 'es').format(t);
  if (_mismoDia(t, hoy)) return 'Hasta hoy a las $hora';
  if (_mismoDia(t, hoy.add(const Duration(days: 1)))) return 'Hasta mañana a las $hora';
  return 'Hasta el ${DateFormat("EEEE d 'de' MMMM", 'es').format(t)}';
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

/* ───────────────────────── Opciones de un chat ───────────────────────── */

/// Al mantener presionado un chat: fijar, silenciar y archivar. Todo se ve
/// en el acto; si el servidor no lo acepta, vuelve y se avisa.
Future<void> opcionesDeChat(BuildContext context, ChatResumen c) async {
  final yo = Locator.member.yo?.id ?? '';
  final mudo = c.silenciadoAhora;
  final op = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (s) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: Text(
            c.nombre(yo),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: GemPalette.textPrimary),
          ),
        ),
        ListTile(
          leading: Icon(c.fijado ? Icons.push_pin_rounded : Icons.push_pin_outlined),
          title: Text(c.fijado ? 'Desfijar' : 'Fijar'),
          onTap: () => Navigator.pop(s, 'fijar'),
        ),
        ListTile(
          leading: Icon(mudo ? Icons.notifications_active_outlined : Icons.notifications_off_outlined),
          title: Text(mudo ? 'Dejar de silenciar' : 'Silenciar'),
          subtitle: mudo ? Text(_hastaCuando(c)) : null,
          onTap: () => Navigator.pop(s, 'silencio'),
        ),
        ListTile(
          leading: Icon(c.archivado ? Icons.unarchive_outlined : Icons.archive_outlined),
          title: Text(c.archivado ? 'Desarchivar' : 'Archivar'),
          onTap: () => Navigator.pop(s, 'archivo'),
        ),
      ]),
    ),
  );
  if (op == null || !context.mounted) return;
  switch (op) {
    case 'fijar':
      alternarFijado(context, c);
    case 'silencio':
      if (mudo) {
        unawaited(Locator.chat.dejarDeSilenciar(c.id));
      } else {
        await elegirSilencio(context, c);
      }
    case 'archivo':
      alternarArchivado(context, c);
  }
}

/// Por cuánto tiempo silenciar: 8 horas, 1 semana o siempre.
Future<void> elegirSilencio(BuildContext context, ChatResumen c) async {
  final d = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (s) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text('Silenciar avisos', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: GemPalette.textPrimary)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('Los mensajes siguen llegando, solo que sin avisarte.', style: TextStyle(color: GemPalette.textMuted)),
        ),
        for (final (v, t) in const [('8h', '8 horas'), ('1w', '1 semana'), ('always', 'Siempre')])
          ListTile(title: Text(t), onTap: () => Navigator.pop(s, v)),
      ]),
    ),
  );
  if (d == null) return;
  unawaited(Locator.chat.silenciar(c.id, d));
}

void alternarFijado(BuildContext context, ChatResumen c) {
  final motor = Locator.chat;
  final actual = motor.chat(c.id) ?? c;
  // El límite se revisa aquí para avisar sin esperar al servidor (que lo
  // vuelve a revisar).
  if (!actual.fijado && !motor.puedeFijarOtro) {
    avisar(context, 'Puedes fijar hasta ${ChatEngine.maxFijados} chats.');
    return;
  }
  unawaited(motor.fijar(actual.id, !actual.fijado));
}

void alternarArchivado(BuildContext context, ChatResumen c) {
  final motor = Locator.chat;
  final actual = motor.chat(c.id) ?? c;
  final archivar = !actual.archivado;
  unawaited(motor.archivar(actual.id, archivar));
  if (!archivar) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: const Text('Chat archivado.'),
      action: SnackBarAction(label: 'Deshacer', onPressed: () => unawaited(motor.archivar(actual.id, false))),
    ));
}

/// Aviso cuando el servidor no agregó a algunos por su privacidad. No dice
/// quiénes ni el motivo exacto: un bloqueo no se revela.
String textoOmitidos(int n) => n == 1
    ? 'Una persona no permite que la añadan a grupos.'
    : '$n personas no permiten que las añadan a grupos.';

void avisarOmitidos(int n) {
  if (n <= 0) return;
  Sincronia.avisos.currentState
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(textoOmitidos(n))));
}

/* ───────────────────────── Nuevo chat / grupo ───────────────────────── */

Future<void> nuevoChat(BuildContext context) async {
  final area = Locator.member.yo?.area ?? const AreaMiembros.cerrada();
  final r = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (area.mensajesPrivados)
          ListTile(
            leading: const CircleAvatar(child: Icon(Icons.person_rounded)),
            title: const Text('Mensaje a un hermano'),
            onTap: () => Navigator.pop(c, 'directo'),
          ),
        if (area.gruposDelChat) ...[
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
        ],
        const AvisoNoEsCanalFormal(),
      ]),
    ),
  );
  if (r == null || !context.mounted) return;
  if (r == 'directo') {
    // El buscador abre el chat él mismo (o lo crea).
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const ElegirHermanos(unoSolo: true)),
    );
  } else {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => NuevoGrupoScreen(canal: r == 'canal')),
    );
  }
}

/// Abre el chat directo con alguien: si ya existe, de una vez; si no, el
/// servidor lo crea (y revisa que se le pueda escribir).
Future<void> abrirChatCon(BuildContext context, String memberId) async {
  final ya = Locator.chat.directoCon(memberId);
  if (ya != null) {
    unawaited(context.push('/m/chat/$ya'));
    return;
  }
  try {
    final id = await Sincronia.I.seguir(Locator.chat.abrirDirecto(memberId));
    if (context.mounted) unawaited(context.push('/m/chat/$id'));
  } catch (e) {
    if (context.mounted) avisar(context, mensajeDe(e));
  }
}

/// Buscar y elegir hermanos. Con [unoSolo], tocar a alguien abre el chat con
/// esa persona; si no, se marcan varios (para un grupo).
class ElegirHermanos extends StatefulWidget {
  const ElegirHermanos({super.key, this.unoSolo = false, this.excluir = const {}, this.iniciales = const []});
  final bool unoSolo;
  final Set<String> excluir;

  /// Los que ya estaban elegidos (al cambiar la selección de un grupo nuevo).
  final List<Hermano> iniciales;

  @override
  State<ElegirHermanos> createState() => _ElegirHermanosState();
}

class _ElegirHermanosState extends State<ElegirHermanos> {
  final _q = TextEditingController();

  /// null mientras no ha llegado nada (ni de la memoria ni del servidor).
  List<Hermano>? _l;
  late final Map<String, Hermano> _elegidos = {for (final h in widget.iniciales) h.id: h};
  Timer? _espera;
  String? _error;
  bool _sinRed = false;
  String? _abriendo;
  int _pedido = 0;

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

  List<Hermano> _filtrar(Iterable<Hermano> l) {
    final yo = Locator.member.yo?.id;
    return l.where((h) => h.id != yo && !widget.excluir.contains(h.id)).toList();
  }

  Future<void> _buscar() async {
    final n = ++_pedido;
    final q = _q.text.trim();
    try {
      // Sin búsqueda, lo último que se vio sale de la memoria al instante.
      final p = q.isEmpty
          ? await Locator.m.directory(enCache: (g) {
              if (mounted && n == _pedido) setState(() => _l = _filtrar(g.items));
            })
          : await Sincronia.I.seguir(Locator.m.directory(q: q), silencioso: true);
      if (!mounted || n != _pedido) return;
      setState(() {
        _l = _filtrar(p.items);
        _error = null;
        _sinRed = false;
      });
    } catch (e) {
      if (!mounted || n != _pedido) return;
      setState(() {
        _error = mensajeDe(e);
        _sinRed = Sincronia.esDeRed(e);
      });
    }
  }

  Future<void> _abrir(Hermano h) async {
    if (_abriendo != null) return;
    final router = GoRouter.of(context);
    final nav = Navigator.of(context);
    final ya = Locator.chat.directoCon(h.id);
    if (ya != null) {
      nav.pop();
      unawaited(router.push('/m/chat/$ya'));
      return;
    }
    // Chat nuevo: el id lo da el servidor (y revisa la privacidad), así que
    // se espera, con la fila marcada y el indicador de la esquina.
    setState(() => _abriendo = h.id);
    try {
      final id = await Sincronia.I.seguir(Locator.chat.abrirDirecto(h.id));
      if (!mounted) return;
      nav.pop();
      unawaited(router.push('/m/chat/$id'));
    } catch (e) {
      if (!mounted) return;
      setState(() => _abriendo = null);
      avisar(context, mensajeDe(e));
    }
  }

  static String _porQueNoEscribir(Hermano h) =>
      h.blockedByMe ? 'Lo bloqueaste' : 'Por su privacidad, no puedes iniciarle un chat';

  Widget _fila(Hermano h) {
    if (widget.unoSolo) {
      final puede = h.canMessage || Locator.chat.directoCon(h.id) != null;
      return ListTile(
        enabled: puede && (_abriendo == null || _abriendo == h.id),
        leading: Opacity(opacity: puede ? 1 : 0.5, child: Avatar(name: h.displayName, url: h.photoUrl)),
        title: Text(h.displayName),
        subtitle: Text(puede ? (h.churchName ?? '') : _porQueNoEscribir(h)),
        trailing: _abriendo == h.id
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : null,
        onTap: puede ? () => _abrir(h) : null,
      );
    }
    final puede = h.canAddToGroup;
    return CheckboxListTile(
      secondary: Opacity(opacity: puede ? 1 : 0.5, child: Avatar(name: h.displayName, url: h.photoUrl)),
      title: Text(h.displayName),
      subtitle: Text(puede ? (h.churchName ?? '') : 'Por su privacidad, no se puede añadir a grupos'),
      value: _elegidos.containsKey(h.id),
      onChanged: puede ? (v) => setState(() => v == true ? _elegidos[h.id] = h : _elegidos.remove(h.id)) : null,
    );
  }

  Widget _cuerpo() {
    final l = _l;
    if (l == null) {
      if (_error != null) {
        return Vacio(
          icon: _sinRed ? Icons.cloud_off_rounded : Icons.error_outline_rounded,
          titulo: 'No se pudo cargar',
          texto: _error,
          accion: 'Reintentar',
          onAccion: _buscar,
        );
      }
      return const Esqueleto();
    }
    return ListView(children: [
      if (_sinRed) const AvisoSinConexion(),
      if (l.isEmpty)
        Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            _q.text.trim().isEmpty ? 'Todavía no hay hermanos para mostrar.' : 'Nadie con ese nombre.',
            textAlign: TextAlign.center,
            style: TextStyle(color: GemPalette.textMuted),
          ),
        ),
      for (final h in l) _fila(h),
    ]);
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
        Expanded(child: _cuerpo()),
      ]),
    );
  }
}

/// Lo escrito en "Nuevo grupo", para volver a abrirlo si el servidor no lo
/// creó. Lleva el mismo id: al reintentar, el servidor no lo duplica.
class BorradorGrupo {
  const BorradorGrupo({required this.id, required this.titulo, required this.miembros, required this.canal});
  final String id;
  final String titulo;
  final List<Hermano> miembros;
  final bool canal;
}

/// Vuelve a abrir "Nuevo grupo" con lo que se había escrito (desde el aviso
/// de error, cuando la pantalla que lo creó ya se cerró).
void abrirNuevoGrupo(BorradorGrupo b) {
  final nav = navegadorRaiz.currentState;
  if (nav == null) return;
  unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => NuevoGrupoScreen(canal: b.canal, borrador: b))));
}

class NuevoGrupoScreen extends StatefulWidget {
  const NuevoGrupoScreen({super.key, this.canal = false, this.borrador});
  final bool canal;
  final BorradorGrupo? borrador;

  @override
  State<NuevoGrupoScreen> createState() => _NuevoGrupoScreenState();
}

class _NuevoGrupoScreenState extends State<NuevoGrupoScreen> {
  late final _titulo = TextEditingController(text: widget.borrador?.titulo ?? '');
  late List<Hermano> _miembros = widget.borrador?.miembros ?? const [];

  // Un id por grupo, hecho aquí: así se puede entrar al grupo de una vez y,
  // si toca repetir, el servidor reconoce el mismo.
  late final String _id = widget.borrador?.id ?? const Uuid().v4();
  bool _hecho = false;

  bool get _canal => widget.borrador?.canal ?? widget.canal;

  @override
  void dispose() {
    _titulo.dispose();
    super.dispose();
  }

  void _crear() {
    if (_hecho) return;
    final titulo = _titulo.text.trim();
    if (titulo.length < 2) {
      avisar(context, 'Ponle un nombre de al menos dos letras.');
      return;
    }
    final yo = Locator.member.yo!;
    _hecho = true;
    final borrador = BorradorGrupo(id: _id, titulo: titulo, miembros: _miembros, canal: _canal);
    unawaited(Locator.chat.crearGrupoYa(
      id: _id,
      titulo: titulo,
      canal: _canal,
      miembros: [
        MiembroChat(id: yo.id, displayName: yo.displayName, photoUrl: yo.photoUrl, admin: true),
        for (final h in _miembros) MiembroChat(id: h.id, displayName: h.displayName, photoUrl: h.photoUrl, admin: false),
      ],
      alOmitir: (o) => avisarOmitidos(o.length),
      accion: 'Revisar',
      alAccion: () => abrirNuevoGrupo(borrador),
    ));
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    unawaited(router.push('/m/chat/$_id'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_canal ? 'Nuevo canal' : 'Nuevo grupo'),
        actions: [TextButton(onPressed: _crear, child: const Text('Crear'))],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          controller: _titulo,
          maxLength: 80,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: _canal ? 'Nombre del canal' : 'Nombre del grupo', hintText: 'Ej: Jóvenes Betania'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () async {
            final l = await Navigator.of(context).push<List<Hermano>>(
              MaterialPageRoute(builder: (_) => ElegirHermanos(iniciales: _miembros)),
            );
            if (l != null && mounted) setState(() => _miembros = l);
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

/// Ancho máximo y calidad de las fotos que se envían, según el ajuste.
({double ancho, int calidad}) parametrosDeFoto([String? calidad]) =>
    (calidad ?? Ajustes.I.calidadFotos) == 'alta' ? (ancho: 2560, calidad: 92) : (ancho: 1600, calidad: 80);

String _peso(num b) {
  if (b < 1024 * 1024) return '${(b / 1024).ceil()} KB';
  return '${(b / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} MB';
}

Future<int?> _tamanoDe(String ruta) async {
  try {
    return await File(ruta).length();
  } catch (_) {
    return null;
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.chatId});
  final String chatId;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _texto = TextEditingController();
  final _scroll = ScrollController();

  // La grabadora se crea al empezar a grabar: no ocupa el micrófono antes.
  AudioRecorder? _grabadora;
  bool _hayTexto = false;
  DateTime? _grabandoDesde;
  Timer? _reloj;
  StreamSubscription<MensajeLocal>? _llegadas;

  /// Se entró a un grupo que se estaba creando: si el servidor no lo crea,
  /// la conversación se cierra sola (el aviso explica y ofrece revisar).
  bool _eraProvisional = false;
  bool _cerrando = false;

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
    _llegadas = _m.llegadas.listen((m) {
      if (m.chatId == widget.chatId) SonidosChat.alRecibir();
    });
    // Abierto desde un aviso antes de tener la lista: se trae este chat.
    if (_m.chat(widget.chatId) == null) unawaited(_m.refrescarChat(widget.chatId));
  }

  @override
  void dispose() {
    if (_m.chatAbierto == widget.chatId) _m.chatAbierto = null;
    _reloj?.cancel();
    unawaited(_llegadas?.cancel());
    unawaited(_grabadora?.dispose());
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

  void _cerrarSiSeCayo() {
    if (_cerrando) return;
    _cerrando = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ruta = ModalRoute.of(context);
      // Ya se está cerrando (la persona volvió atrás): no hay nada que hacer.
      if (ruta == null || !ruta.isActive) return;
      final nav = Navigator.of(context);
      // Se cierra esta conversación junto con lo que se haya abierto encima
      // (la información del grupo, un perfil). Cerrar solo lo de arriba
      // dejaría abierta la conversación de un grupo que no existe.
      nav.popUntil((r) => r == ruta);
      if (nav.canPop()) {
        nav.pop();
      } else {
        GoRouter.of(context).go('/m?tab=mensajes');
      }
    });
  }

  void _enviarTexto() {
    final t = _texto.text.trim();
    if (t.isEmpty) return;
    _texto.clear();
    Ajustes.I.tocar();
    SonidosChat.alEnviar();
    _m.enviar(widget.chatId, tipo: 'texto', texto: t);
  }

  /// Con "Enter envía": Enter manda el mensaje y Mayús+Enter hace un salto
  /// de línea (teclados físicos y tabletas). Sin el ajuste, Enter es salto.
  KeyEventResult _teclaEnter(FocusNode _, KeyEvent e) {
    if (!Ajustes.I.enterEnvia || e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey != LogicalKeyboardKey.enter && e.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isShiftPressed) {
      final v = _texto.value;
      final s = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
      _texto.value = TextEditingValue(
        text: v.text.replaceRange(s.start, s.end, '\n'),
        selection: TextSelection.collapsed(offset: s.start + 1),
      );
      return KeyEventResult.handled;
    }
    _enviarTexto();
    return KeyEventResult.handled;
  }

  Future<void> _enviarFoto(ImageSource fuente) async {
    final q = parametrosDeFoto();
    // Volver de la cámara o la galería no debe pedir el desbloqueo.
    final foto = await BloqueoHermanos.I.sinBloquear(
      () => ImagePicker().pickImage(source: fuente, imageQuality: q.calidad, maxWidth: q.ancho),
    );
    if (foto == null) return;
    final tam = await _tamanoDe(foto.path);
    SonidosChat.alEnviar();
    await _m.enviar(widget.chatId, tipo: 'foto', media: {'local': foto.path, 'name': foto.name, 'size': ?tam});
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
      final r = await BloqueoHermanos.I.sinBloquear(() => FilePicker.platform.pickFiles(withData: false));
      final f = r?.files.single;
      if (f?.path == null) return;
      if ((f!.size) > 24 * 1024 * 1024) {
        if (mounted) avisar(context, 'El documento puede pesar hasta 24 MB.');
        return;
      }
      SonidosChat.alEnviar();
      await _m.enviar(widget.chatId, tipo: 'archivo', media: {'local': f.path, 'name': f.name, 'size': f.size});
      return;
    }
    await _enviarFoto(op == 'c' ? ImageSource.camera : ImageSource.gallery);
  }

  Future<void> _grabar() async {
    final g = _grabadora ??= AudioRecorder();
    if (!await g.hasPermission()) {
      if (mounted) avisar(context, 'Permite el micrófono para enviar notas de voz.');
      return;
    }
    final dir = await getTemporaryDirectory();
    final ruta = '${dir.path}${Platform.pathSeparator}nota_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await g.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000), path: ruta);
    Ajustes.I.tocar();
    if (!mounted) return;
    setState(() => _grabandoDesde = DateTime.now());
    _reloj = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _terminarGrabacion({required bool enviar}) async {
    _reloj?.cancel();
    final desde = _grabandoDesde;
    final ruta = await _grabadora?.stop();
    if (mounted) setState(() => _grabandoDesde = null);
    if (!enviar || ruta == null || desde == null) {
      if (ruta != null) unawaited(File(ruta).delete().then((_) {}, onError: (_) {}));
      return;
    }
    final ms = DateTime.now().difference(desde).inMilliseconds;
    if (ms < 800) {
      // Muy corta para mandarla: tampoco se queda en el teléfono.
      unawaited(File(ruta).delete().then((_) {}, onError: (_) {}));
      return;
    }
    final tam = await _tamanoDe(ruta);
    SonidosChat.alEnviar();
    await _m.enviar(widget.chatId, tipo: 'audio', media: {'local': ruta, 'name': 'nota.m4a', 'duracion': ms, 'size': ?tam});
  }

  String _subtitulo(ChatResumen? c) {
    if (c == null) return '';
    if (c.creando) return c.canal ? 'Creando el canal…' : 'Creando el grupo…';
    if (c.directo) return 'Toca para ver información';
    return '${c.miembros.length} miembros';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_m, Ajustes.I]),
      builder: (context, _) {
        final c = _chat;
        if (c?.creando == true) _eraProvisional = true;
        if (c == null && _eraProvisional) _cerrarSiSeCayo();
        final l = _m.mensajesCargados(widget.chatId).reversed.toList();
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: InkWell(
              onTap: () => context.push('/m/chat/${widget.chatId}/info'),
              child: Row(children: [
                _AvatarChat(c: c, yo: _yo, tam: 38),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Flexible(
                        child: Text(c?.nombre(_yo) ?? 'Chat', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                      ),
                      if (c?.silenciadoAhora == true)
                        Padding(
                          padding: const EdgeInsets.only(left: 5),
                          child: Icon(Icons.notifications_off_rounded, size: 15, color: GemPalette.textMuted, semanticLabel: 'Silenciado'),
                        ),
                    ]),
                    Text(_subtitulo(c), style: TextStyle(fontSize: 12, color: GemPalette.textMuted)),
                  ]),
                ),
              ]),
            ),
          ),
          body: DecoratedBox(
            key: const ValueKey('fondo-chat'),
            decoration: fondoDeChat(Ajustes.I.fondoChat, oscuro: GemPalette.current.isDark),
            child: Column(children: [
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
              if (_puedoEscribir)
                _barra()
              else
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text('Solo los administradores publican en este canal.', style: TextStyle(color: GemPalette.textMuted)),
                ),
            ]),
          ),
        );
      },
    );
  }

  Widget _barra() {
    final grabando = _grabandoDesde != null;
    final seg = grabando ? DateTime.now().difference(_grabandoDesde!).inSeconds : 0;
    final enterEnvia = Ajustes.I.enterEnvia;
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
                        child: Focus(
                          onKeyEvent: _teclaEnter,
                          child: TextField(
                            controller: _texto,
                            minLines: 1,
                            maxLines: 6,
                            textCapitalization: TextCapitalization.sentences,
                            // Con "Enter envía", el teclado de la pantalla muestra
                            // "Enviar" en lugar del salto de línea.
                            keyboardType: enterEnvia ? TextInputType.text : TextInputType.multiline,
                            textInputAction: enterEnvia ? TextInputAction.send : TextInputAction.newline,
                            onSubmitted: enterEnvia ? (_) => _enviarTexto() : null,
                            // Que el teclado no se cierre al enviar.
                            onEditingComplete: enterEnvia ? () {} : null,
                            decoration: const InputDecoration(
                              hintText: 'Mensaje',
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Cámara',
                        icon: const Icon(Icons.photo_camera_outlined),
                        onPressed: () => _enviarFoto(ImageSource.camera),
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
      final linea = Text(m.texto ?? '', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: GemPalette.textMuted));
      // Cambió el código de seguridad de alguien: al tocarlo se abre la
      // verificación con esa persona.
      if (m.aviso == MensajeLocal.avisoCodigo) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Center(
            child: InkWell(
              key: ValueKey('aviso-codigo-${m.id}'),
              borderRadius: BorderRadius.circular(10),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => NumeroSeguridadScreen(
                  miembro: MiembroChat(id: m.autorId, displayName: nombre.isEmpty ? 'este hermano' : nombre, admin: false),
                ),
              )),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.shield_outlined, size: 15, color: GemPalette.textMuted),
                  const SizedBox(width: 6),
                  Flexible(child: linea),
                ]),
              ),
            ),
          ),
        );
      }
      return Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: linea);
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
      final cuerpo = {
        'targetType': 'MESSAGE',
        'targetId': m.autorId,
        'reason': 'OFENSIVO',
        'evidence': m.vistaPrevia,
      };
      // El agradecimiento sale de una vez; si no llega, el aviso lo dice y
      // deja reintentar.
      if (context.mounted) avisar(context, 'Gracias. El pastor lo revisará.');
      unawaited(optimista<void>(
        tarea: () => Locator.memberApi.post<void>('/m/reports', cuerpo),
        queFallo: 'No se envió la denuncia',
        vibrar: false,
      ));
    }
  }
}

/// Bytes descifrados de un adjunto (se piden una vez por burbuja). Con el
/// ahorro de datos, lo que no está en el teléfono espera a que lo pidan.
class _Descifrado extends StatefulWidget {
  const _Descifrado({required this.m, required this.builder, this.porBajar});
  final MensajeLocal m;
  final Widget Function(BuildContext, Uint8List?) builder;
  final Widget Function(BuildContext, VoidCallback bajar)? porBajar;

  @override
  State<_Descifrado> createState() => _DescifradoState();
}

class _DescifradoState extends State<_Descifrado> {
  Uint8List? _b;
  bool _error = false;
  bool _esperaToque = false;

  @override
  void initState() {
    super.initState();
    final media = widget.m.media;
    if (media == null) return;
    if (Ajustes.I.ahorroDatos && widget.porBajar != null) {
      // Lo que ya está en el teléfono se abre solo; lo demás, al tocarlo.
      Locator.chat.archivoEnTelefono(widget.m).then((ya) {
        if (!mounted) return;
        if (ya) {
          _cargar();
        } else {
          setState(() => _esperaToque = true);
        }
      }, onError: (Object _) {
        if (mounted) setState(() => _esperaToque = true);
      });
      return;
    }
    _cargar();
  }

  void _cargar() {
    if (widget.m.media == null) return;
    Locator.chat.archivo(widget.m).then((b) {
      if (mounted) setState(() => _b = b);
    }).catchError((Object _) {
      if (mounted) setState(() => _error = true);
    });
  }

  void _bajar() {
    setState(() => _esperaToque = false);
    _cargar();
  }

  @override
  Widget build(BuildContext context) {
    if (_error) return Text('No se pudo abrir el archivo.', style: TextStyle(color: GemPalette.textMuted));
    if (_esperaToque) return widget.porBajar!(context, _bajar);
    return widget.builder(context, _b);
  }
}

class _Foto extends StatelessWidget {
  const _Foto({required this.m});
  final MensajeLocal m;

  @override
  Widget build(BuildContext context) => _Descifrado(
        m: m,
        porBajar: (context, bajar) {
          final tam = (m.media?['size'] as num?)?.toInt();
          return Semantics(
            button: true,
            label: 'Descargar la foto',
            excludeSemantics: true,
            child: InkWell(
              onTap: bajar,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 220,
                height: 180,
                decoration: BoxDecoration(color: GemPalette.chip, borderRadius: BorderRadius.circular(12)),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: Colors.black.withValues(alpha: 0.35),
                    child: const Icon(Icons.download_rounded, color: Colors.white),
                  ),
                  const SizedBox(height: 10),
                  Text('Toca para ver la foto', style: TextStyle(fontWeight: FontWeight.w700, color: GemPalette.textPrimary)),
                  if (tam != null) Text(_peso(tam), style: TextStyle(fontSize: 12, color: GemPalette.textMuted)),
                ]),
              ),
            ),
          );
        },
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
    // El nombre lo puso quien lo mandó: se limpia antes de mostrarlo y de
    // ofrecerlo al guardar (sin carpetas ni caracteres raros).
    final nombre = ChatEngine.nombreSeguro(m.media?['name'] as String?);
    final tam = (m.media?['size'] as num?)?.toInt() ?? 0;
    // Los documentos nunca se bajan solos: solo al tocarlos.
    return InkWell(
      onTap: () async {
        try {
          final b = await Locator.chat.archivo(m);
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
            if (tam > 0) Text('${_peso(tam)} · toca para guardar', style: TextStyle(fontSize: 12, color: GemPalette.textMuted)),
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

String _textoVelocidad(double v) => v == 1.5 ? '1,5x' : '${v.toInt()}x';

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
        final b = await Locator.chat.archivo(widget.m);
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
      await p.setSpeed(Ajustes.I.velocidadVoz);
      await p.play();
    }
  }

  /// 1x → 1,5x → 2x → 1x. Queda guardada para las demás notas.
  void _cambiarVelocidad() {
    final v = switch (Ajustes.I.velocidadVoz) {
      1.0 => 1.5,
      1.5 => 2.0,
      _ => 1.0,
    };
    Ajustes.I.tocar();
    unawaited(Ajustes.I.setVelocidadVoz(v));
    unawaited(_p?.setSpeed(v));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final total = Duration(milliseconds: (widget.m.media?['duracion'] as num?)?.toInt() ?? 0);
    final pos = _p?.position ?? Duration.zero;
    final prog = total.inMilliseconds == 0 ? 0.0 : (pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    final tam = (widget.m.media?['size'] as num?)?.toInt();
    // Con el ahorro de datos se dice cuánto pesa antes de bajarla.
    final porBajar = _p == null && Ajustes.I.ahorroDatos && !widget.m.mio && tam != null;
    final v = Ajustes.I.velocidadVoz;
    String t(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    return SizedBox(
      width: 240,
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
            Text(
              _p?.playing == true ? t(pos) : (porBajar ? '${t(total)} · ${_peso(tam)}' : t(total)),
              style: TextStyle(fontSize: 11.5, color: GemPalette.textMuted),
            ),
          ]),
        ),
        const SizedBox(width: 6),
        Tooltip(
          message: 'Velocidad de reproducción',
          child: Semantics(
            button: true,
            label: 'Velocidad ${_textoVelocidad(v)}',
            excludeSemantics: true,
            child: InkWell(
              key: const ValueKey('velocidad-voz'),
              onTap: _cambiarVelocidad,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: GemPalette.chip, borderRadius: BorderRadius.circular(10)),
                child: Text(_textoVelocidad(v), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/* ───────────────────────── Información del chat ───────────────────────── */

/// Nombre de un grupo o canal: de 2 a 80 letras (lo mismo que pide el servidor).
Future<String?> _pedirNombre(BuildContext context, {required String inicial}) {
  final c = TextEditingController(text: inicial);
  String? error;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void listo() {
          final t = c.text.trim();
          if (t.length < 2) {
            setState(() => error = 'Escribe al menos dos letras.');
            return;
          }
          Navigator.pop(ctx, t);
        }

        return AlertDialog(
          title: const Text('Nombre'),
          content: TextField(
            controller: c,
            autofocus: true,
            maxLength: 80,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(errorText: error),
            onSubmitted: (_) => listo(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton(onPressed: listo, child: const Text('Guardar')),
          ],
        );
      },
    ),
  );
}

class ChatInfoScreen extends StatefulWidget {
  const ChatInfoScreen({super.key, required this.chatId});
  final String chatId;

  @override
  State<ChatInfoScreen> createState() => _ChatInfoScreenState();
}

class _ChatInfoScreenState extends State<ChatInfoScreen> {
  bool _buscado = true;

  @override
  void initState() {
    super.initState();
    // Abierto antes de tener la lista (por ejemplo, desde un aviso): se trae.
    if (Locator.chat.chat(widget.chatId) == null) {
      _buscado = false;
      Locator.chat.refrescarChat(widget.chatId).whenComplete(() {
        if (mounted) setState(() => _buscado = true);
      });
    }
  }

  Widget _opciones(ChatResumen c) {
    final m = Locator.chat;
    final mudo = c.silenciadoAhora;
    final listo = !c.creando;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      MarcaPendiente(
        pendiente: m.enVuelo(c.id, 'silencio'),
        child: SwitchListTile(
          secondary: Icon(mudo ? Icons.notifications_off_outlined : Icons.notifications_none_rounded),
          title: const Text('Silenciar'),
          subtitle: Text(mudo ? _hastaCuando(c) : 'Te llegan avisos de este chat'),
          value: mudo,
          onChanged: !listo
              ? null
              : (v) {
                  if (v) {
                    elegirSilencio(context, c);
                  } else {
                    unawaited(m.dejarDeSilenciar(c.id));
                  }
                },
        ),
      ),
      MarcaPendiente(
        pendiente: m.enVuelo(c.id, 'fijado'),
        child: SwitchListTile(
          secondary: const Icon(Icons.push_pin_outlined),
          title: const Text('Fijar arriba'),
          subtitle: const Text('Hasta 3 chats quedan de primeros en tu lista'),
          value: c.fijado,
          onChanged: !listo ? null : (_) => alternarFijado(context, c),
        ),
      ),
      MarcaPendiente(
        pendiente: m.enVuelo(c.id, 'archivo'),
        child: ListTile(
          leading: Icon(c.archivado ? Icons.unarchive_outlined : Icons.archive_outlined),
          title: Text(c.archivado ? 'Sacar de Archivados' : 'Archivar'),
          subtitle: c.archivado ? null : const Text('Sale de tu lista; vuelve si alguien escribe'),
          enabled: listo,
          onTap: () => alternarArchivado(context, c),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final m = Locator.chat;
    final yo = Locator.member.yo!.id;
    final chatId = widget.chatId;
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) {
        final c = m.chat(chatId);
        if (c == null) {
          return Scaffold(
            appBar: AppBar(),
            body: _buscado
                ? const Vacio(
                    icon: Icons.chat_bubble_outline_rounded,
                    titulo: 'Este chat ya no está',
                    texto: 'Puede que hayas salido o que ya no exista.',
                  )
                : const Esqueleto(filas: 5),
          );
        }
        final otro = c.otro(yo);
        final presentes = c.miembros.where((x) => !x.saliendo).length;
        return Scaffold(
          appBar: AppBar(title: Text(c.directo ? 'Información' : (c.canal ? 'Canal' : 'Grupo'))),
          body: ListView(children: [
            const SizedBox(height: 16),
            Center(child: _AvatarChat(c: c, yo: yo, tam: 90)),
            const SizedBox(height: 10),
            MarcaPendiente(
              pendiente: m.enVuelo(c.id, 'titulo'),
              child: Text(c.nombre(yo), textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
            ),
            const SizedBox(height: 14),
            _opciones(c),
            const Divider(),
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
                  if (!context.mounted) return;
                  final router = GoRouter.of(context);
                  // Se vuelve a la lista de una vez; si el servidor no lo
                  // guarda, el aviso lo dice y deja reintentar.
                  unawaited(optimista<void>(
                    tarea: () => Locator.m.block(otro.id, true),
                    // El muro deja de mostrar lo suyo en su próximo refresco.
                    confirmar: (_) => MuroAlmacen.I.olvidarDecisiones(otro.id),
                    queFallo: 'No se pudo bloquear a ${otro.displayName}',
                  ));
                  router.go('/m?tab=mensajes');
                },
              ),
            ] else ...[
              if (c.creando)
                ListTile(
                  leading: const Icon(Icons.schedule_rounded),
                  title: Text(c.canal ? 'Creando el canal…' : 'Creando el grupo…'),
                  subtitle: const Text('Ya puedes escribir: lo que mandes sale apenas quede creado.'),
                )
              else if (c.soyAdmin) ...[
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Cambiar el nombre'),
                  onTap: () async {
                    final t = await _pedirNombre(context, inicial: c.title ?? '');
                    if (t == null || t == c.title) return;
                    unawaited(m.renombrar(c.id, t));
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
                    unawaited(m.agregarMiembros(
                      c.id,
                      [for (final h in l) MiembroChat(id: h.id, displayName: h.displayName, photoUrl: h.photoUrl, admin: false)],
                      alOmitir: (o) => avisarOmitidos(o.length),
                    ));
                  },
                ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text('$presentes miembros', style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textMuted)),
              ),
              for (final x in c.miembros)
                MarcaPendiente(
                  key: ValueKey('miembro-${x.id}'),
                  pendiente: x.pendiente,
                  borrando: x.saliendo,
                  child: ListTile(
                    leading: Avatar(name: x.displayName, url: x.photoUrl, size: 40),
                    title: Text(x.id == yo ? '${x.displayName} (tú)' : x.displayName),
                    subtitle: x.agregando ? const Text('Agregando…') : (x.admin ? const Text('Administrador') : null),
                    trailing: c.soyAdmin && !c.creando && x.id != yo && !x.pendiente && !x.saliendo
                        ? PopupMenuButton<String>(
                            tooltip: 'Opciones',
                            onSelected: (v) async {
                              if (v == 'rol') {
                                unawaited(m.cambiarRol(c.id, x.id, !x.admin));
                                return;
                              }
                              if (!await confirmar(context, titulo: 'Sacar del grupo', texto: '¿Sacar a ${x.displayName} de "${c.nombre(yo)}"?', si: 'Sacar', peligroso: true)) return;
                              unawaited(m.sacarMiembro(c.id, x.id));
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(value: 'rol', child: Text(x.admin ? 'Quitar de administradores' : 'Hacer administrador')),
                              const PopupMenuItem(value: 'sacar', child: Text('Sacar del grupo')),
                            ],
                          )
                        : null,
                    onTap: x.id == yo ? null : () => context.push('/m/hermano/${x.id}'),
                  ),
                ),
              if (!c.creando) ...[
                const Divider(),
                ListTile(
                  leading: Icon(Icons.logout_rounded, color: GemPalette.danger),
                  title: Text(c.canal ? 'Salir del canal' : 'Salir del grupo', style: TextStyle(color: GemPalette.danger)),
                  onTap: () async {
                    if (!await confirmar(context, titulo: 'Salir', texto: '¿Salir de "${c.nombre(yo)}"?', si: 'Salir', peligroso: true)) return;
                    if (!context.mounted) return;
                    final router = GoRouter.of(context);
                    unawaited(m.salir(c.id));
                    router.go('/m?tab=mensajes');
                  },
                ),
              ],
            ],
          ]),
        );
      },
    );
  }
}

class NumeroSeguridadScreen extends StatefulWidget {
  const NumeroSeguridadScreen({super.key, required this.miembro});
  final MiembroChat miembro;

  @override
  State<NumeroSeguridadScreen> createState() => _NumeroSeguridadScreenState();
}

class _NumeroSeguridadScreenState extends State<NumeroSeguridadScreen> {
  // Se calcula una vez (no en cada redibujo), con la lista de teléfonos al
  // día de los dos. No se guarda en ningún lado.
  late final Future<String?> _numero = Locator.chat.numeroDeSeguridadCon(widget.miembro.id);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Verificar el cifrado')),
      body: FutureBuilder<String?>(
        future: _numero,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) return const SizedBox.shrink();
          final n = s.data;
          if (n == null) {
            return const Vacio(icon: Icons.info_outline_rounded, titulo: 'Todavía no hay sesión', texto: 'Escríbanse al menos un mensaje y vuelve aquí.');
          }
          final grupos = n.split(' ');
          return ListView(padding: const EdgeInsets.all(24), children: [
            Text(
              'Compárenlo en persona. Si en el teléfono de ${widget.miembro.displayName} aparecen los mismos números, '
              'sus mensajes llegan solo a los teléfonos de los dos y a ningún otro.',
              textAlign: TextAlign.center,
              style: TextStyle(color: GemPalette.textMuted, height: 1.45),
            ),
            const SizedBox(height: 10),
            Text(
              'El número cambia cuando alguno de los dos entra desde otro teléfono o reinstala la app. '
              'Si cambió y no sabes por qué, vuelvan a compararlo antes de seguir hablando de algo privado.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: GemPalette.textMuted, height: 1.45),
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
    final ya = Locator.chat.directoCon(widget.memberId);
    if (ya != null) {
      // Ya hay chat: se entra de una vez, sin preguntarle al servidor.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.pushReplacement('/m/chat/$ya');
      });
      return;
    }
    // Chat nuevo: el servidor da el id y revisa la privacidad de la otra
    // persona. Mientras, gira el indicador de la esquina.
    Sincronia.I.seguir(Locator.chat.abrirDirecto(widget.memberId)).then((id) {
      if (mounted) context.pushReplacement('/m/chat/$id');
    }).catchError((Object e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: _error == null ? const Text('Abriendo el chat…') : null),
        body: _error == null
            ? const SizedBox.shrink()
            : Vacio(icon: Icons.chat_bubble_outline_rounded, titulo: 'No se pudo abrir el chat', texto: _error),
      );
}
