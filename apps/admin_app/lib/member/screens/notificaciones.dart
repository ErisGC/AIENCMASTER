import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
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
    default:
      break;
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

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final r = await Locator.m.notifications();
      if (!mounted) return;
      setState(() => _l = r.items);
      Locator.member.setUnread(r.unread);
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    }
  }

  Future<void> _todasLeidas() async {
    try {
      await Locator.m.markRead();
      setState(() {
        for (final n in _l ?? const <Notificacion>[]) {
          n.read = true;
        }
      });
      Locator.member.setUnread(0);
    } catch (e) {
      if (mounted) avisar(context, mensajeDe(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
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
      body: l == null
          ? (_error != null
              ? Vacio(icon: Icons.wifi_off_rounded, titulo: 'No pudimos cargar', texto: _error, accion: 'Reintentar', onAccion: _cargar)
              : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _cargar,
              child: l.isEmpty
                  ? ListView(children: const [
                      Vacio(
                        icon: Icons.notifications_none_rounded,
                        titulo: 'Sin notificaciones',
                        texto: 'Aquí verás anuncios, eventos, quién ora por ti y los comentarios.',
                      ),
                    ])
                  : ListView.separated(
                      itemCount: l.length,
                      separatorBuilder: (_, _) => Divider(height: 1, color: GemPalette.borderSoft),
                      itemBuilder: (_, i) {
                        final n = l[i];
                        return ListTile(
                          tileColor: n.read ? null : GemPalette.sapphireWeak.withValues(alpha: 0.5),
                          leading: CircleAvatar(
                            backgroundColor: _color(n.category).withValues(alpha: 0.15),
                            child: Icon(_icono(n.category), color: _color(n.category), size: 20),
                          ),
                          title: Text(n.title, style: TextStyle(fontWeight: n.read ? FontWeight.w600 : FontWeight.w800)),
                          subtitle: Text('${n.body}\n${haceCuanto(n.createdAt)}', maxLines: 3, overflow: TextOverflow.ellipsis),
                          isThreeLine: true,
                          onTap: () async {
                            if (!n.read) {
                              setState(() => n.read = true);
                              Locator.member.setUnread((Locator.member.unread - 1).clamp(0, 9999));
                              Locator.m.markRead(ids: [n.id]).catchError((_) {});
                            }
                            abrirNotificacion(context, n.data);
                          },
                        );
                      },
                    ),
            ),
    );
  }
}
