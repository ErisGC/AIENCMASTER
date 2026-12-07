import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/nuevo_chip.dart';
import '../churches/lista_viva.dart';
import 'anuncios_almacen.dart';

class AnnouncementsScreen extends StatefulWidget {
  const AnnouncementsScreen({super.key});

  @override
  State<AnnouncementsScreen> createState() => _AnnouncementsScreenState();
}

class _AnnouncementsScreenState extends State<AnnouncementsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;
  int _tabIndex = 0;

  /// Listas compartidas: los anuncios de "Mi iglesia" son los mismos que se
  /// ven al abrir esa iglesia desde Iglesias, así que un cambio hecho allá
  /// aparece aquí sin recargar.
  late final ListaViva<Announcement> _global = Anuncios.de(null);
  ListaViva<Announcement>? _church;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _tabs.addListener(() {
      if (_tabs.indexIsChanging) return;
      if (_tabIndex != _tabs.index) {
        setState(() => _tabIndex = _tabs.index);
      }
    });
    final cid = Locator.authState.activeChurchId;
    // Sin el permiso, el servidor respondería "sin permiso": ni se pide.
    if (cid != null && _canCreateChurch) _church = Anuncios.de(cid);
    _global.addListener(_cambio);
    _church?.addListener(_cambio);
    _load();
  }

  @override
  void dispose() {
    _global.removeListener(_cambio);
    _church?.removeListener(_cambio);
    _tabs.dispose();
    super.dispose();
  }

  void _cambio() {
    if (mounted) setState(() {});
  }

  /// Las dos listas a la vez (antes iban una detrás de otra). Lo que ya está
  /// en pantalla se queda mientras llega lo nuevo.
  Future<void> _load() async {
    await Future.wait([
      _global.refrescar(),
      if (_church != null) _church!.refrescar(),
    ]);
  }

  bool get _canCreateGlobal {
    final a = Locator.authState.account;
    if (a == null) return false;
    return a.hasGlobalPermission(GlobalPermission.MANAGE_GLOBAL_ANNOUNCEMENTS);
  }

  bool get _canCreateChurch {
    final a = Locator.authState.account;
    final cid = Locator.authState.activeChurchId;
    if (a == null || cid == null) return false;
    return a.hasChurchPermission(
      cid,
      ChurchPermission.MANAGE_CHURCH_ANNOUNCEMENTS,
    );
  }

  void _openEditor({String? churchId, Announcement? existing}) {
    abrirEditorAnuncio(
      Navigator.of(context),
      churchId: churchId,
      existente: existing,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isOnGlobalTab = _tabIndex == 0;
    final canCreate =
        isOnGlobalTab ? _canCreateGlobal : _canCreateChurch;

    return Stack(
      children: [
        Column(
          children: [
            const GemSectionHeader(
              eyebrow: 'Actualidad',
              title: 'Anuncios',
            ),
            TabBar(
              controller: _tabs,
              indicatorColor: GemPalette.emerald,
              labelColor: GemPalette.textPrimary,
              unselectedLabelColor: GemPalette.textMuted,
              tabs: const [
                Tab(text: 'Globales'),
                Tab(text: 'Mi iglesia'),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _buildList(_global, isGlobal: true),
                  _buildList(_church, isGlobal: false),
                ],
              ),
            ),
          ],
        ),
        if (canCreate)
          Positioned(
            right: 16,
            bottom: 16,
            child: FloatingActionButton.extended(
              // Etiqueta propia: las pestañas del panel viven juntas y dos
              // botones con la de fábrica chocan al abrir otra pantalla.
              heroTag: 'fab-anuncios',
              backgroundColor: GemPalette.emerald,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text('Nuevo anuncio'),
              onPressed: () => _openEditor(
                churchId: isOnGlobalTab
                    ? null
                    : Locator.authState.activeChurchId,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildList(ListaViva<Announcement>? lista, {required bool isGlobal}) {
    if (lista == null) {
      // Esta pestaña trabaja sobre "mi iglesia". El administrador principal no
      // está asignado a ninguna, así que en vez de dejar la pantalla muda le
      // indicamos dónde se gestionan los anuncios de cada iglesia.
      final sinIglesia = Locator.authState.activeChurchId == null;
      // Un admin sin iglesias asignadas no puede hacer nada desde Iglesias:
      // mandarlo allá solo lo confundía. Quien ve todas las iglesias (la
      // principal o el permiso general) sí puede seguir ese camino.
      final cuenta = Locator.authState.account;
      final ningunaAsignada =
          sinIglesia &&
          cuenta != null &&
          !cuenta.gestionaTodasLasIglesias &&
          cuenta.churchAssignments.isEmpty;
      return GemListMessage(
        icon: Icons.campaign_outlined,
        message: ningunaAsignada
            ? 'Aún no tienes iglesias asignadas. La cuenta principal te '
                'las asigna.'
            : sinIglesia
            ? 'Tu cuenta no está asignada a una iglesia concreta.\n\n'
                'Para publicar anuncios de una iglesia, entra a '
                'Iglesias, ábrela y usa "Anuncios de la iglesia".'
            : 'Tu cuenta no tiene permiso para gestionar los anuncios de '
                'tu iglesia.',
      );
    }
    if (!lista.tieneDatos) {
      // Primera vez y sin nada guardado en el teléfono: silueta, o el error
      // si no hay nada que mostrar.
      final e = lista.error;
      if (e != null && !lista.cargando) {
        return GemListMessage(
          message: Sincronia.motivoDe(e),
          isError: true,
          onRetry: lista.refrescar,
        );
      }
      return const Esqueleto(conAvatar: false, alto: 96);
    }

    final items = lista.items;
    if (items.isEmpty) {
      return Column(
        children: [
          if (lista.sinConexion) const AvisoSinConexion(),
          Expanded(
            child: GemListMessage(
              icon: Icons.campaign_outlined,
              onRetry: lista.refrescar,
              message: isGlobal
                  ? 'Aún no hay anuncios globales publicados.'
                  : 'Aún no hay anuncios para esta iglesia.',
            ),
          ),
        ],
      );
    }

    final canManage = isGlobal ? _canCreateGlobal : _canCreateChurch;
    final churchId = isGlobal ? null : Locator.authState.activeChurchId;
    final aviso = lista.sinConexion ? 1 : 0;

    return RefreshIndicator(
      onRefresh: lista.refrescar,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
        itemCount: items.length + aviso,
        // Al llegar un anuncio nuevo arriba, las tarjetas de abajo conservan
        // su estado (no se rehacen ni parpadean).
        findChildIndexCallback: (key) {
          if (key is! ValueKey<String>) return null;
          final i = items.indexWhere((a) => lista.claveDe(a.id) == key.value);
          return i < 0 ? null : i + aviso;
        },
        itemBuilder: (_, i) {
          if (i < aviso) return const AvisoSinConexion();
          final a = items[i - aviso];
          final card = Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _AnnouncementCard(
              item: a,
              canManage: canManage,
              pendiente: lista.pendiente(a.id),
              nuevo: lista.esNuevo(a.id),
              onEdit: () => _openEditor(churchId: churchId, existing: a),
              onDelete: () =>
                  eliminarAnuncio(context, a, churchId: churchId),
            ),
          );
          return KeyedSubtree(
            key: ValueKey<String>(lista.claveDe(a.id)),
            child: MarcaPendiente(
              pendiente: lista.pendiente(a.id),
              borrando: lista.borrando(a.id),
              child: a.esLocal ? AparecerSuave(child: card) : card,
            ),
          );
        },
      ),
    );
  }
}

class _AnnouncementCard extends StatelessWidget {
  final Announcement item;
  final bool canManage;
  final bool pendiente;
  final bool nuevo;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  const _AnnouncementCard({
    required this.item,
    required this.canManage,
    required this.pendiente,
    required this.nuevo,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return GemCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (nuevo)
                Text(
                  'Publicando…',
                  style: TextStyle(
                    color: GemPalette.textMuted,
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                  ),
                )
              else ...[
                NuevoChip(fecha: item.createdAt),
                const SizedBox(width: 8),
                Text(
                  DateFormat('d MMM', 'es').format(item.createdAt),
                  style: TextStyle(
                      color: GemPalette.textMuted, fontSize: 12),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text(
            item.authorPosition != null
                ? 'Firma: ${item.author}, ${item.authorPosition}'
                : 'Por ${item.author}',
            style: TextStyle(
              color: GemPalette.emerald,
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
            ),
          ),
          const SizedBox(height: 8),
          Text(item.description,
              style: Theme.of(context).textTheme.bodyMedium),
          if (item.attachments.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final a in item.attachments)
                  _ChipAdjunto(adjunto: a),
              ],
            ),
          ],
          if (canManage) ...[
            const SizedBox(height: 10),
            // Wrap y no Row: con la letra grande del teléfono los dos botones
            // no caben en una pantalla angosta y el segundo baja de línea en
            // vez de salirse de la tarjeta.
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 4,
              children: [
                // Mientras se guarda no se ofrece otro cambio sobre el mismo
                // anuncio (y uno nuevo aún no tiene id en el servidor).
                TextButton.icon(
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Editar'),
                  onPressed: pendiente ? null : onEdit,
                ),
                TextButton.icon(
                  icon: Icon(Icons.delete_outline,
                      size: 16,
                      color: pendiente ? null : GemPalette.danger),
                  label: Text('Eliminar',
                      style: TextStyle(
                          color: pendiente ? null : GemPalette.danger)),
                  onPressed: pendiente ? null : onDelete,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Adjunto de un anuncio. Mientras se publica es solo el nombre del archivo
/// del teléfono (todavía no tiene dirección para abrirlo).
class _ChipAdjunto extends StatelessWidget {
  const _ChipAdjunto({required this.adjunto});

  final AnnouncementAttachment adjunto;

  @override
  Widget build(BuildContext context) {
    final local = adjunto.url.isEmpty;
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: GemPalette.emerald.withValues(alpha: local ? 0.08 : 0.15),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.attach_file, size: 13, color: GemPalette.emerald),
          const SizedBox(width: 3),
          // Los nombres que pone el teléfono son largos ("WhatsApp Image
          // 2026-11-30 at 10.15.32 AM (1).jpeg"): sin Flexible el texto pide
          // todo el ancho que quiera y se sale de la tarjeta.
          Flexible(
            child: Text(
              adjunto.name.isNotEmpty
                  ? adjunto.name
                  : adjunto.format.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: GemPalette.emerald, fontSize: 12),
            ),
          ),
        ],
      ),
    );
    if (local) return chip;
    return InkWell(
      borderRadius: BorderRadius.circular(100),
      onTap: () async {
        final url = Uri.tryParse(adjunto.url);
        if (url == null) return;
        if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('No se pudo abrir el adjunto.')),
            );
          }
        }
      },
      child: chip,
    );
  }
}
