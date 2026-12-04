import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../bloqueo_hermanos.dart';
import '../member_api.dart';
import '../member_service.dart';
import '../member_widgets.dart';
import '../recordatorios.dart';

/// Pestaña "Iglesia": anuncios (de la AIENC y de mi iglesia) y la agenda de
/// eventos, con recordatorio en el teléfono.
///
/// Lo último que se vio sale al instante desde la memoria del teléfono y se
/// actualiza por detrás. Anuncios y eventos se cargan cada uno por su lado:
/// si uno tarda, el otro no lo espera.
class ChurchTab extends StatefulWidget {
  const ChurchTab({super.key});

  @override
  State<ChurchTab> createState() => _ChurchTabState();
}

class _ChurchTabState extends State<ChurchTab> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  List<AnuncioBreve>? _anuncios;
  List<EventoBreve>? _eventos;
  String? _errorAnuncios;
  String? _errorEventos;
  bool _sinConexion = false;

  /// Eventos con recordatorio (se lee una vez para todas las tarjetas).
  Set<String> _recordar = Recordatorios.conocidos ?? <String>{};

  @override
  void initState() {
    super.initState();
    _cargar();
    Recordatorios.ids().then((s) {
      if (mounted) setState(() => _recordar = s);
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  String get _iglesia => Locator.member.yo?.churchId ?? '';

  Future<void> _cargar() => Future.wait([_cargarAnuncios(), _cargarEventos()]);

  Future<void> _cargarAnuncios() async {
    try {
      final l = await Locator.m.announcements(_iglesia, enCache: (g) {
        if (mounted && _anuncios == null) setState(() => _anuncios = g);
      });
      if (!mounted) return;
      setState(() {
        _anuncios = l;
        _errorAnuncios = null;
        _sinConexion = false;
      });
    } catch (e) {
      _fallo(e, hayDatos: _anuncios != null, error: (m) => _errorAnuncios = m);
    }
  }

  Future<void> _cargarEventos() async {
    try {
      final l = await Locator.m.events(_iglesia, enCache: (g) {
        if (mounted && _eventos == null) setState(() => _eventos = g);
      });
      if (!mounted) return;
      setState(() {
        _eventos = l;
        _errorEventos = null;
        _sinConexion = false;
      });
    } catch (e) {
      _fallo(e, hayDatos: _eventos != null, error: (m) => _errorEventos = m);
    }
  }

  /// Un refresco que falla con datos en pantalla no los quita: sin red se
  /// avisa arriba, otro error con un aviso abajo.
  void _fallo(Object e, {required bool hayDatos, required void Function(String) error}) {
    if (!mounted) return;
    if (!hayDatos) {
      setState(() => error(mensajeDe(e)));
    } else if (Sincronia.esDeRed(e)) {
      setState(() => _sinConexion = true);
    } else {
      Sincronia.I.avisarFallo('No se pudo actualizar', e);
    }
  }

  void _reintentar() {
    setState(() {
      _errorAnuncios = null;
      _errorEventos = null;
    });
    _cargar();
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
                error: _errorAnuncios,
                vacio: 'No hay anuncios por ahora.',
                item: (a) => _AnuncioTile(a: a),
              ),
              _lista(
                _eventos,
                error: _errorEventos,
                vacio: 'No hay eventos próximos.',
                item: (e) => _EventoTile(
                  key: ValueKey(e.id),
                  e: e,
                  recordar: _recordar.contains(e.id),
                  alCambiar: (v) {
                    if (!mounted) return;
                    setState(() {
                      _recordar = {..._recordar};
                      v ? _recordar.add(e.id) : _recordar.remove(e.id);
                    });
                  },
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        const SafeArea(top: false, child: AvisoNoEsCanalFormal()),
      ],
    );
  }

  Widget _lista<T>(List<T>? items, {required String? error, required String vacio, required Widget Function(T) item}) {
    if (items == null) {
      return error != null
          ? Vacio(icon: Icons.wifi_off_rounded, titulo: 'No pudimos cargar', texto: error, accion: 'Reintentar', onAccion: _reintentar)
          : const Esqueleto(conAvatar: false, alto: 96, filas: 5);
    }
    return RefreshIndicator(
      onRefresh: _cargar,
      child: items.isEmpty
          ? ListView(children: [
              if (_sinConexion) const AvisoSinConexion(),
              Vacio(icon: Icons.inbox_rounded, titulo: vacio),
            ])
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 90),
              itemCount: items.length + (_sinConexion ? 1 : 0),
              itemBuilder: (_, i) {
                if (_sinConexion) {
                  if (i == 0) return const AvisoSinConexion();
                  i--;
                }
                return item(items[i]);
              },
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
        // El anuncio viaja con la ruta: el detalle se pinta de una vez.
        onTap: () => context.push(
          '/m/anuncio/${a.id}${a.churchId == null ? '' : '?iglesia=${a.churchId}'}',
          extra: a,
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
  const AnnouncementScreen({super.key, required this.id, this.churchId, this.inicial});
  final String id;
  final String? churchId;

  /// El anuncio como venía en la lista, para mostrarlo sin esperar.
  final AnuncioBreve? inicial;

  @override
  State<AnnouncementScreen> createState() => _AnnouncementScreenState();
}

class _AnnouncementScreenState extends State<AnnouncementScreen> {
  late AnuncioBreve? _a = widget.inicial;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final pedido = Locator.m.announcement(widget.id, churchId: widget.churchId, enCache: (g) {
      if (mounted && _a == null) setState(() => _a = g);
    });
    try {
      // Con el anuncio ya en pantalla, la esquina avisa que se actualiza.
      final a = await (_a != null ? Sincronia.I.seguir(pedido, silencioso: true) : pedido);
      if (mounted) setState(() => _a = a);
    } catch (e) {
      // Con algo en pantalla se queda lo que se ve.
      if (mounted && _a == null) setState(() => _error = mensajeDe(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = _a;
    return Scaffold(
      appBar: AppBar(title: const Text('Anuncio')),
      body: a == null
          ? (_error != null
              ? Vacio(
                  icon: Icons.search_off_rounded,
                  titulo: 'No disponible',
                  texto: _error,
                  accion: 'Reintentar',
                  onAccion: () {
                    setState(() => _error = null);
                    _cargar();
                  },
                )
              : const Esqueleto(conAvatar: false, filas: 4))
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
                      onTap: () => BloqueoHermanos.I.sinBloquear(
                        () => launchUrl(Uri.parse(f.url), mode: LaunchMode.externalApplication),
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}

class _EventoTile extends StatefulWidget {
  const _EventoTile({super.key, required this.e, required this.recordar, required this.alCambiar});
  final EventoBreve e;
  final bool recordar;
  final ValueChanged<bool> alCambiar;

  @override
  State<_EventoTile> createState() => _EventoTileState();
}

class _EventoTileState extends State<_EventoTile> {
  /// Mientras se programa o se quita, un segundo toque no hace nada.
  bool _ocupado = false;

  /// El recordatorio cambia en pantalla al tocar; si el teléfono no da
  /// permiso de notificaciones, vuelve y se explica.
  Future<void> _alternar() async {
    if (_ocupado) return;
    final e = widget.e;
    final activar = !widget.recordar;
    // Se guarda el aviso a la lista: la tarjeta puede salir de la pantalla
    // (al desplazarse) antes de que el teléfono responda.
    final cambiar = widget.alCambiar;
    _ocupado = true;
    Ajustes.I.tocar();
    cambiar(activar);
    try {
      if (!activar) {
        await Recordatorios.quitar(e.id);
        return;
      }
      final ok = await BloqueoHermanos.I.sinBloquear(
        () => Recordatorios.programar(id: e.id, titulo: e.title, inicio: e.startsAt, lugar: e.location),
      );
      if (ok) {
        _avisar('Te recordaremos una hora antes y el día anterior.');
      } else {
        cambiar(false);
        _avisar('Activa las notificaciones de la app en los ajustes del teléfono para recibir el recordatorio.');
      }
    } catch (_) {
      cambiar(!activar);
      _avisar(activar ? 'No se pudo programar el recordatorio.' : 'No se pudo quitar el recordatorio.');
    } finally {
      _ocupado = false;
    }
  }

  void _avisar(String texto) {
    Sincronia.avisos.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(texto)));
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.e;
    final recordar = widget.recordar;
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
              tooltip: recordar ? 'Quitar recordatorio' : 'Recordarme',
              onPressed: _alternar,
              icon: AnimatedSwitcher(
                duration: duracionSuave(context, 180),
                transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                child: Icon(
                  recordar ? Icons.notifications_active_rounded : Icons.notification_add_outlined,
                  key: ValueKey(recordar),
                  color: recordar ? GemPalette.sapphire : GemPalette.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
