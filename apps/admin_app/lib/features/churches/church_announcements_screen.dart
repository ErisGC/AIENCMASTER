import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/models/domain.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/nuevo_chip.dart';
import '../announcements/anuncios_almacen.dart';
import '../../core/widgets/theme_toggle.dart';
import 'lista_viva.dart';

/// Anuncios locales de UNA iglesia concreta.
///
/// La pestaña general de Anuncios trabaja sobre "mi iglesia"
/// (`activeChurchId`), lo que deja fuera al administrador principal: al no
/// estar asignado a ninguna iglesia, no tenía forma de publicar anuncios
/// locales desde la app. Desde aquí se gestiona la iglesia que se esté
/// editando, igual que en el panel web.
///
/// Comparte la lista con la pestaña "Mi iglesia" cuando es la misma iglesia:
/// lo publicado aquí aparece allá sin recargar.
class ChurchAnnouncementsScreen extends StatefulWidget {
  final String churchId;
  final String churchName;
  const ChurchAnnouncementsScreen({
    super.key,
    required this.churchId,
    required this.churchName,
  });

  @override
  State<ChurchAnnouncementsScreen> createState() =>
      _ChurchAnnouncementsScreenState();
}

class _ChurchAnnouncementsScreenState extends State<ChurchAnnouncementsScreen> {
  late final ListaViva<Announcement> _lista = Anuncios.de(widget.churchId);

  @override
  void initState() {
    super.initState();
    _lista.addListener(_cambio);
    _lista.refrescar();
  }

  @override
  void dispose() {
    _lista.removeListener(_cambio);
    super.dispose();
  }

  void _cambio() {
    if (mounted) setState(() {});
  }

  void _openEditor({Announcement? existing}) {
    abrirEditorAnuncio(
      Navigator.of(context),
      churchId: widget.churchId,
      existente: existing,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: GemAppBar(title: const Text('Anuncios de la iglesia')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab-anuncios-iglesia',
        backgroundColor: GemPalette.emerald,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Nuevo anuncio'),
        onPressed: () => _openEditor(),
      ),
      body: _cuerpo(),
    );
  }

  Widget _cuerpo() {
    final lista = _lista;
    if (!lista.tieneDatos) {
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
    final df = DateFormat('d MMM yyyy', 'es');
    final items = lista.items;
    return RefreshIndicator(
      onRefresh: lista.refrescar,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
        children: [
          Text(
            widget.churchName,
            style: TextStyle(color: GemPalette.textMuted, fontSize: 12.5),
          ),
          const SizedBox(height: 12),
          if (lista.sinConexion) ...[
            const AvisoSinConexion(),
            const SizedBox(height: 8),
          ],
          if (items.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Text(
                'Esta iglesia aún no tiene anuncios. Crea el primero '
                'con el botón de abajo.',
                style: TextStyle(color: GemPalette.textMuted),
                textAlign: TextAlign.center,
              ),
            )
          else
            for (final a in items)
              KeyedSubtree(
                key: ValueKey<String>(lista.claveDe(a.id)),
                child: MarcaPendiente(
                  pendiente: lista.pendiente(a.id),
                  borrando: lista.borrando(a.id),
                  child: a.esLocal
                      ? AparecerSuave(child: _tarjeta(a, df))
                      : _tarjeta(a, df),
                ),
              ),
        ],
      ),
    );
  }

  Widget _tarjeta(Announcement a, DateFormat df) {
    final pendiente = _lista.pendiente(a.id);
    final nuevo = _lista.esNuevo(a.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GemCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(a.title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 15)),
                ),
                if (!nuevo) NuevoChip(fecha: a.createdAt),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              nuevo
                  ? '${a.author}  ·  Publicando…'
                  : '${a.author}  ·  ${df.format(a.createdAt)}',
              style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Text(
              a.description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
            if (a.attachments.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                a.attachments.length == 1
                    ? '1 adjunto: ${a.attachments.first.name}'
                    : '${a.attachments.length} adjuntos',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: GemPalette.emerald, fontSize: 12),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                // Mientras se guarda no se ofrece otro cambio sobre el mismo
                // anuncio.
                TextButton.icon(
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Editar'),
                  onPressed: pendiente ? null : () => _openEditor(existing: a),
                ),
                const Spacer(),
                TextButton.icon(
                  icon: Icon(Icons.delete_outline,
                      size: 18, color: pendiente ? null : GemPalette.danger),
                  label: Text('Eliminar',
                      style: TextStyle(
                          color: pendiente ? null : GemPalette.danger)),
                  onPressed: pendiente
                      ? null
                      : () => eliminarAnuncio(context, a,
                          churchId: widget.churchId),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
