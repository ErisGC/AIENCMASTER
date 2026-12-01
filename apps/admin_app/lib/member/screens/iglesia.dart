import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import '../member_api.dart';
import '../member_service.dart';
import '../member_widgets.dart';
import '../recordatorios.dart';

/// Pestaña "Iglesia": anuncios (de la AIENC y de mi iglesia) y la agenda de
/// eventos, con recordatorio en el teléfono.
class ChurchTab extends StatefulWidget {
  const ChurchTab({super.key});

  @override
  State<ChurchTab> createState() => _ChurchTabState();
}

class _ChurchTabState extends State<ChurchTab> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  List<AnuncioBreve>? _anuncios;
  List<EventoBreve>? _eventos;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    final iglesia = Locator.member.yo?.churchId ?? '';
    try {
      final r = await Future.wait([Locator.m.announcements(iglesia), Locator.m.events(iglesia)]);
      if (!mounted) return;
      setState(() {
        _anuncios = r[0] as List<AnuncioBreve>;
        _eventos = r[1] as List<EventoBreve>;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TabBar(
          controller: _tabs,
          tabs: const [Tab(text: 'Anuncios'), Tab(text: 'Eventos')],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _lista(
                _anuncios,
                vacio: 'No hay anuncios por ahora.',
                item: (a) => _AnuncioTile(a: a),
              ),
              _lista(
                _eventos,
                vacio: 'No hay eventos próximos.',
                item: (e) => _EventoTile(e: e),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _lista<T>(List<T>? items, {required String vacio, required Widget Function(T) item}) {
    if (items == null) {
      return _error != null
          ? Vacio(icon: Icons.wifi_off_rounded, titulo: 'No pudimos cargar', texto: _error, accion: 'Reintentar', onAccion: _cargar)
          : const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: _cargar,
      child: items.isEmpty
          ? ListView(children: [Vacio(icon: Icons.inbox_rounded, titulo: vacio)])
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 90),
              itemCount: items.length,
              itemBuilder: (_, i) => item(items[i]),
            ),
    );
  }
}

class _AnuncioTile extends StatelessWidget {
  const _AnuncioTile({required this.a});
  final AnuncioBreve a;

  @override
  Widget build(BuildContext context) {
    final nuevo = DateTime.now().difference(a.createdAt).inHours < 48;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.push(
          '/m/anuncio/${a.id}${a.churchId == null ? '' : '?iglesia=${a.churchId}'}',
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Etiqueta(
                    a.churchId == null ? 'AIENC' : 'Mi iglesia',
                    color: a.churchId == null ? GemPalette.sapphire : GemPalette.emerald,
                  ),
                  if (nuevo) ...[
                    const SizedBox(width: 6),
                    Etiqueta('Nuevo', color: GemPalette.ruby),
                  ],
                  const Spacer(),
                  Text(haceCuanto(a.createdAt), style: TextStyle(fontSize: 12, color: GemPalette.textMuted)),
                ],
              ),
              const SizedBox(height: 10),
              Text(a.title, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
              const SizedBox(height: 6),
              Text(
                a.description,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: GemPalette.textMuted, height: 1.4),
              ),
              const SizedBox(height: 8),
              Text('Firma: ${a.firma}', style: TextStyle(fontSize: 12.5, color: GemPalette.textMuted)),
            ],
          ),
        ),
      ),
    );
  }
}

class AnnouncementScreen extends StatefulWidget {
  const AnnouncementScreen({super.key, required this.id, this.churchId});
  final String id;
  final String? churchId;

  @override
  State<AnnouncementScreen> createState() => _AnnouncementScreenState();
}

class _AnnouncementScreenState extends State<AnnouncementScreen> {
  AnuncioBreve? _a;
  String? _error;

  @override
  void initState() {
    super.initState();
    Locator.m.announcement(widget.id, churchId: widget.churchId).then((a) {
      if (mounted) setState(() => _a = a);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = _a;
    return Scaffold(
      appBar: AppBar(title: const Text('Anuncio')),
      body: a == null
          ? (_error != null
              ? Vacio(icon: Icons.search_off_rounded, titulo: 'No disponible', texto: _error)
              : const Center(child: CircularProgressIndicator()))
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(a.title, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
                const SizedBox(height: 8),
                Text(
                  'Firma: ${a.firma} · ${DateFormat("d 'de' MMMM 'de' y", 'es').format(a.createdAt)}',
                  style: TextStyle(color: GemPalette.textMuted),
                ),
                const SizedBox(height: 18),
                SelectableText(a.description, style: TextStyle(fontSize: 16, height: 1.55, color: GemPalette.textPrimary)),
                if (a.attachments.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text('Archivos', style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
                  for (final f in a.attachments)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.attach_file_rounded),
                      title: Text(f.name),
                      onTap: () => launchUrl(Uri.parse(f.url), mode: LaunchMode.externalApplication),
                    ),
                ],
              ],
            ),
    );
  }
}

class _EventoTile extends StatefulWidget {
  const _EventoTile({required this.e});
  final EventoBreve e;

  @override
  State<_EventoTile> createState() => _EventoTileState();
}

class _EventoTileState extends State<_EventoTile> {
  bool _recordar = false;

  @override
  void initState() {
    super.initState();
    Recordatorios.tiene(widget.e.id).then((v) {
      if (mounted) setState(() => _recordar = v);
    });
  }

  Future<void> _alternar() async {
    final e = widget.e;
    if (_recordar) {
      await Recordatorios.quitar(e.id);
      if (mounted) setState(() => _recordar = false);
      return;
    }
    final ok = await Recordatorios.programar(
      id: e.id,
      titulo: e.title,
      inicio: e.startsAt,
      lugar: e.location,
    );
    if (!mounted) return;
    if (ok) {
      setState(() => _recordar = true);
      avisar(context, 'Te recordaremos una hora antes y el día anterior.');
    } else {
      avisar(context, 'Activa las notificaciones de la app para recibir el recordatorio.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.e;
    final dia = DateFormat("EEEE d 'de' MMMM", 'es').format(e.startsAt);
    final hora = DateFormat('h:mm a', 'es').format(e.startsAt);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 54,
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(color: GemPalette.sapphireWeak, borderRadius: BorderRadius.circular(14)),
              child: Column(
                children: [
                  Text(DateFormat('MMM', 'es').format(e.startsAt).toUpperCase(),
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: GemPalette.sapphire)),
                  Text('${e.startsAt.day}',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
                  const SizedBox(height: 4),
                  Text('${e.tipo} · $dia, $hora', style: TextStyle(color: GemPalette.textMuted)),
                  if (e.location != null) Text(e.location!, style: TextStyle(color: GemPalette.textMuted)),
                  Text(e.global ? 'Toda la asociación' : (e.churchName ?? 'Mi iglesia'),
                      style: TextStyle(fontSize: 12.5, color: GemPalette.textMuted)),
                ],
              ),
            ),
            IconButton(
              tooltip: _recordar ? 'Quitar recordatorio' : 'Recordarme',
              onPressed: _alternar,
              icon: Icon(
                _recordar ? Icons.notifications_active_rounded : Icons.notification_add_outlined,
                color: _recordar ? GemPalette.sapphire : GemPalette.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
