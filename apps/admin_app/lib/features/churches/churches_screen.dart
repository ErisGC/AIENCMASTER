import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import 'iglesias_almacen.dart';
import 'lista_viva.dart';

class ChurchesScreen extends StatefulWidget {
  const ChurchesScreen({super.key});

  @override
  State<ChurchesScreen> createState() => _ChurchesScreenState();
}

class _ChurchesScreenState extends State<ChurchesScreen> {
  /// La misma lista que usa la edición: lo que se guarda allá se ve aquí al
  /// cerrar, sin recargar toda la pantalla.
  late final ListaViva<Church> _lista = Iglesias.lista;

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

  /// Quien no administra todas las iglesias ve solo las suyas (igual que en
  /// el panel web): las demás le responderían "sin permiso". Se aplica
  /// también a lo guardado en el teléfono.
  List<Church> _visibles() {
    final list = _lista.items;
    final cuenta = Locator.authState.account;
    final veTodas = cuenta == null ||
        cuenta.isRoot ||
        cuenta.globalPermissions.contains(GlobalPermission.MANAGE_CHURCHES);
    if (veTodas) return list;
    final propias = {
      for (final a in cuenta.churchAssignments) a.churchId,
    };
    return list.where((c) => propias.contains(c.id)).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const GemSectionHeader(
          eyebrow: 'Directorio',
          title: 'Iglesias',
        ),
        Expanded(child: _cuerpo()),
      ],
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
      return const Esqueleto(alto: 84);
    }
    final items = _visibles();
    if (items.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (lista.sinConexion) const AvisoSinConexion(),
          Expanded(
            child: GemListMessage(
              icon: Icons.church_outlined,
              message: 'No hay iglesias registradas todavía.',
              onRetry: lista.refrescar,
            ),
          ),
        ],
      );
    }
    final aviso = lista.sinConexion ? 1 : 0;
    return RefreshIndicator(
      onRefresh: lista.refrescar,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
        itemCount: items.length + aviso,
        itemBuilder: (_, i) {
          if (i < aviso) return const AvisoSinConexion();
          final c = items[i - aviso];
          return Padding(
            key: ValueKey<String>(c.id),
            padding: const EdgeInsets.only(bottom: 10),
            child: MarcaPendiente(
              pendiente: lista.pendiente(c.id),
              child: _ChurchTile(church: c),
            ),
          );
        },
      ),
    );
  }
}

class _ChurchTile extends StatelessWidget {
  final Church church;
  const _ChurchTile({required this.church});

  @override
  Widget build(BuildContext context) {
    // Se abre con cualquier permiso sobre la iglesia: quien solo maneja los
    // directivos, los estudios o los anuncios también tiene que llegar a
    // ellos. Adentro, la ficha queda de solo lectura sin EDIT_CHURCH_INFO.
    final acct = Locator.authState.account;
    final puedeAbrir = acct != null && acct.hasAnyChurchPermission(church.id);

    // Mientras se sube una imagen nueva se ve la que se eligió en el
    // teléfono; con el ahorro de datos, la del servidor llega más liviana.
    final local = Iglesias.imagenLocal(church.id);
    final url = church.mainImageUrl;
    final ImageProvider? imagen = local != null
        ? FileImage(local)
        : (url != null && url.isNotEmpty
            ? NetworkImage(Ajustes.I.foto(url, ancho: 200))
            : null);

    return GemCard(
      padding: const EdgeInsets.all(14),
      // La lista es la misma que usa la edición: lo guardado allá se ve aquí
      // al volver, sin recargar.
      onTap: puedeAbrir
          ? () => context.push('/churches/${church.id}/edit')
          : null,
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: GemPalette.surfaceElevated,
              image: imagen != null
                  ? DecorationImage(image: imagen, fit: BoxFit.cover)
                  : null,
            ),
            alignment: Alignment.center,
            child: imagen == null
                ? Icon(Icons.church, color: GemPalette.textMuted)
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(church.name,
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  church.city,
                  style: TextStyle(
                      color: GemPalette.textMuted, fontSize: 12.5),
                ),
                if (church.avgAttendance != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Asistencia promedio: ${church.avgAttendance}',
                    style: TextStyle(
                        color: GemPalette.textMuted, fontSize: 11.5),
                  ),
                ],
              ],
            ),
          ),
          GemBadge(
            label: church.isActive ? 'ACTIVA' : 'INACTIVA',
            color: church.isActive ? GemPalette.emerald : GemPalette.danger,
          ),
        ],
      ),
    );
  }
}
