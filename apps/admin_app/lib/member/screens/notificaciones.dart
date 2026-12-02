import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../member_api.dart';
import '../member_models.dart';
import '../member_widgets.dart';

IconData _icono(String c) => switch (c) {
      'ANNOUNCEMENTS_GLOBAL' || 'ANNOUNCEMENTS_CHURCH' => Icons.campaign_rounded,
      'EVENTS' => Icons.event_rounded,
      'PRAYER' => Icons.volunteer_activism_rounded,
      'PRAYER_URGENT' => Icons.priority_high_rounded,
      'COMMENTS' => Icons.mode_comment_rounded,
      'REACTIONS' => Icons.favorite_rounded,
      'MESSAGES' => Icons.chat_bubble_rounded,
      _ => Icons.notifications_rounded,
    };

Color _color(String c) => switch (c) {
      'PRAYER_URGENT' => GemPalette.ruby,
      'PRAYER' => GemPalette.amethyst,
      'REACTIONS' => GemPalette.ruby,
      'EVENTS' => GemPalette.emerald,
      _ => GemPalette.sapphire,
    };

/// Adónde lleva una notificación al tocarla.
void abrirNotificacion(BuildContext context, Map<String, String> data) {
  final id = data['id'];
  switch (data['route']) {
    case 'post' when id != null:
      context.push('/m/post/$id');
    case 'announcement' when id != null:
      context.push('/m/anuncio/$id');
    case 'church-announcement' when id != null:
      context.push('/m/anuncio/$id?iglesia=${data['churchId'] ?? ''}');
    case 'event':
      context.go('/m?tab=iglesia');
    case 'chat' when id != null:
      context.push('/m/chat/$id');
    // Avisos de seguridad de la cuenta (teléfono nuevo, copia descargada,
    // contraseña restablecida): llevan a las sesiones abiertas.
    case 'sessions':
      context.push('/m/ajustes/seguridad');
    default:
      break;
  }
}

/// Clave de la lista de notificaciones en la memoria local (primera página).
final _claveLista = CacheLocal.claveDe('/m/me/notifications', const {});

/// Marca como leídas en lo guardado en el teléfono, para que al volver a
/// abrir no reaparezcan como nuevas. Sin [ids], todas.
Future<void> _marcarGuardadas(Set<String>? ids) async {
  try {
    final g = await CacheLocal.hermano.leer(_claveLista);
    if (g is! Map) return;
    final items = (g['items'] as List? ?? const []).map((e) {
      if (e is! Map) return e;
      if (ids != null && !ids.contains(e['id'])) return e;
      return {...e, 'read': true};
    }).toList();
    final sinLeer = items.where((e) => e is Map && e['read'] != true).length;
    CacheLocal.hermano.guardar(_claveLista, {...g, 'items': items, 'unread': sinLeer});
  } catch (_) {
    // El siguiente refresco lo corrige.
  }
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<Notificacion>? _l;
  String? _error;
  bool _sinConexion = false;

  /// Leídas en el teléfono que el servidor aún no confirma: si llega una
  /// lista nueva mientras tanto, siguen leídas.
  final _leidasPendientes = <String>{};
  bool _todasPendiente = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  List<Notificacion> _conLocales(List<Notificacion> l) {
    for (final n in l) {
      if (_todasPendiente || _leidasPendientes.contains(n.id)) n.read = true;
    }
    return l.toList();
  }

  Future<void> _cargar() async {
    try {
      final r = await Locator.m.notifications(enCache: (g) {
        if (mounted && _l == null) setState(() => _l = _conLocales(g.items));
      });
      if (!mounted) return;
      final l = _conLocales(r.items);
      setState(() {
        _l = l;
        _error = null;
        _sinConexion = false;
      });
      final pendientes = _todasPendiente ? 0 : r.unread - l.where((n) => _leidasPendientes.contains(n.id)).length;
      Locator.member.setUnread(pendientes.clamp(0, 1 << 30));
    } catch (e) {
      if (!mounted) return;
      if (_l == null) {
        setState(() => _error = mensajeDe(e));
      } else if (Sincronia.esDeRed(e)) {
        setState(() => _sinConexion = true);
      } else {
        Sincronia.I.avisarFallo('No se pudieron actualizar las notificaciones', e);
      }
    }
  }

  void _reintentar() {
    setState(() => _error = null);
    _cargar();
  }

  /// Todas leídas al instante; si el servidor no lo acepta, vuelven las que
  /// estaban sin leer.
  void _todasLeidas() {
    if (_todasPendiente) return;
    final sinLeer = <String>{};
    var antes = 0;
    optimista<void>(
      aplicar: () {
        antes = Locator.member.unread;
        sinLeer
          ..clear()
          ..addAll((_l ?? const <Notificacion>[]).where((n) => !n.read).map((n) => n.id));
        _todasPendiente = true;
        if (mounted) {
          setState(() {
            for (final n in _l ?? const <Notificacion>[]) {
              n.read = true;
            }
          });
        }
        Locator.member.setUnread(0);
      },
      tarea: () => Locator.m.markRead(),
      confirmar: (_) {
        _todasPendiente = false;
        unawaited(_marcarGuardadas(null));
      },
      revertir: (_) {
        _todasPendiente = false;
        if (mounted) {
          setState(() {
            for (final n in _l ?? const <Notificacion>[]) {
              if (sinLeer.contains(n.id) && !_leidasPendientes.contains(n.id)) n.read = false;
            }
          });
        }
        if (Locator.member.unread == 0) Locator.member.setUnread(antes);
      },
      queFallo: 'No se marcaron como leídas',
    );
  }

  /// Una sola: se marca y se abre. Si falla no se deshace (la persona ya la
  /// vio): se reintenta una vez sin hacer ruido y la campanita se corrige con
  /// el servidor.
  void _abrir(Notificacion n) {
    if (!n.read) {
      setState(() => n.read = true);
      _leidasPendientes.add(n.id);
      Locator.member.setUnread((Locator.member.unread - 1).clamp(0, 1 << 30));
      unawaited(_marcarUna(n.id));
    }
    abrirNotificacion(context, n.data);
  }

  Future<void> _marcarUna(String id, {bool reintento = false}) async {
    try {
      await Sincronia.I.seguir(Locator.m.markRead(ids: [id]), silencioso: true);
      _leidasPendientes.remove(id);
      unawaited(_marcarGuardadas({id}));
    } catch (e) {
      if (!reintento && Sincronia.noLlego(e)) {
        await Future<void>.delayed(Sincronia.reintentosRed.first);
        return _marcarUna(id, reintento: true);
      }
      _leidasPendientes.remove(id);
      unawaited(Locator.member.refreshUnread());
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    Widget cuerpo;
    if (l == null) {
      cuerpo = _error != null
          ? Vacio(icon: Icons.wifi_off_rounded, titulo: 'No pudimos cargar', texto: _error, accion: 'Reintentar', onAccion: _reintentar)
          : const Esqueleto(alto: 84);
    } else {
      cuerpo = RefreshIndicator(
        onRefresh: _cargar,
        child: l.isEmpty
            ? ListView(children: [
                if (_sinConexion) const AvisoSinConexion(),
                const Vacio(
                  icon: Icons.notifications_none_rounded,
                  titulo: 'Sin notificaciones',
                  texto: 'Aquí verás anuncios, eventos, quién ora por ti y los comentarios.',
                ),
              ])
            : ListView.separated(
                itemCount: l.length + (_sinConexion ? 1 : 0),
                separatorBuilder: (_, _) => Divider(height: 1, color: GemPalette.borderSoft),
                itemBuilder: (_, i) {
                  if (_sinConexion) {
                    if (i == 0) return const AvisoSinConexion();
                    i--;
                  }
                  final n = l[i];
                  return AnimatedContainer(
                    duration: duracionSuave(context, 260),
                    color: n.read ? Colors.transparent : GemPalette.sapphireWeak.withValues(alpha: 0.5),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: _color(n.category).withValues(alpha: 0.15),
                        child: Icon(_icono(n.category), color: _color(n.category), size: 20),
                      ),
                      title: Text(n.title, style: TextStyle(fontWeight: n.read ? FontWeight.w600 : FontWeight.w800)),
                      subtitle: Text('${n.body}\n${haceCuanto(n.createdAt)}', maxLines: 3, overflow: TextOverflow.ellipsis),
                      isThreeLine: true,
                      onTap: () => _abrir(n),
                    ),
                  );
                },
              ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notificaciones'),
        actions: [
          if (l != null && l.any((n) => !n.read))
            TextButton(onPressed: _todasLeidas, child: const Text('Marcar leídas')),
          IconButton(
            tooltip: 'Ajustes de notificaciones',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => context.push('/m/ajustes/notificaciones'),
          ),
        ],
      ),
      body: cuerpo,
    );
  }
}
