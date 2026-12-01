import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/sync/sincronia.dart';
import '../churches/lista_viva.dart';
import 'announcement_edit_screen.dart';

/// Anuncios del panel: los globales y los de cada iglesia, compartidos por
/// todas las pantallas que los muestran (la pestaña Anuncios, con "Mi
/// iglesia", y los anuncios de una iglesia abierta desde Iglesias). Un cambio
/// hecho en una se ve enseguida en la otra.
class Anuncios {
  Anuncios._();

  static final _listas = AlmacenPorCuenta<ListaViva<Announcement>>((clave) {
    final global = clave.isEmpty;
    final ruta = global
        ? '/admin/announcements'
        : '/admin/churches/$clave/announcements';
    return ListaViva<Announcement>(
      idDe: (a) => a.id,
      traer: (enCache) => global
          ? Locator.announcements.listGlobal(enCache: enCache)
          : Locator.announcements.listForChurch(clave, enCache: enCache),
      claveCache: CacheLocal.claveDe(ruta),
      aJson: anuncioAJson,
    );
  });

  /// Lista de anuncios globales ([churchId] null) o de una iglesia.
  static ListaViva<Announcement> de(String? churchId) =>
      _listas.de(churchId ?? '');

  /// Para pruebas: olvida lo que se tenía en memoria.
  static void olvidar() => _listas.olvidar();
}

/// Lo que la persona escribió en el editor. Viaja a la lista cuando se cierra
/// el formulario y vuelve a él si el servidor no lo acepta ("Revisar"), así
/// no se pierde nada de lo escrito ni los archivos elegidos.
class BorradorAnuncio {
  const BorradorAnuncio({
    required this.churchId,
    required this.existente,
    required this.titulo,
    required this.descripcion,
    required this.autor,
    required this.cargo,
    this.archivos = const [],
  });

  /// null = anuncio global.
  final String? churchId;

  /// El anuncio que se edita (null si es nuevo).
  final Announcement? existente;
  final String titulo;
  final String descripcion;
  final String autor;
  final String cargo;
  final List<PlatformFile> archivos;

  bool get esGlobal => churchId == null;
}

/// Copia del anuncio con otro texto (domain.dart no trae copyWith).
extension AnuncioConTexto on Announcement {
  Announcement conTexto({
    required String title,
    required String description,
    required String author,
    String? authorPosition,
  }) =>
      Announcement(
        id: id,
        title: title,
        description: description,
        author: author,
        authorPosition: authorPosition,
        createdAt: createdAt,
        attachments: attachments,
        churchId: churchId,
      );

  /// Aún no está en el servidor: sus adjuntos son archivos del teléfono.
  bool get esLocal => id.startsWith('local-');
}

/// Forma en que el servidor entrega un anuncio, para guardarlo en la
/// memoria del teléfono tal como `Announcement.fromJson` lo lee.
Map<String, dynamic> anuncioAJson(Announcement a) => {
      'id': a.id,
      'title': a.title,
      'description': a.description,
      'author': a.author,
      'authorPosition': a.authorPosition,
      'createdAt': a.createdAt.toIso8601String(),
      'attachments': [
        for (final x in a.attachments)
          {'id': x.id, 'url': x.url, 'name': x.name, 'format': x.format},
      ],
      'churchId': a.churchId,
    };

String _formatoDe(String nombre) {
  final i = nombre.lastIndexOf('.');
  return i < 0 ? '' : nombre.substring(i + 1).toLowerCase();
}

/// Abre el editor (vacío, con un anuncio o con un borrador que no se pudo
/// guardar) y, si la persona guarda, aplica el cambio enseguida.
Future<void> abrirEditorAnuncio(
  NavigatorState nav, {
  required String? churchId,
  Announcement? existente,
  BorradorAnuncio? borrador,
}) async {
  final b = await nav.push<BorradorAnuncio>(
    MaterialPageRoute(
      builder: (_) => AnnouncementEditScreen(
        churchId: churchId,
        existing: existente,
        borrador: borrador,
      ),
    ),
  );
  if (b == null) return;
  guardarAnuncio(b, nav: nav);
}

/// Publica o guarda un anuncio sin esperar al servidor: la tarjeta aparece
/// (o cambia) de inmediato y el indicador de la esquina acompaña el envío.
Future<bool> guardarAnuncio(BorradorAnuncio b, {NavigatorState? nav}) {
  final lista = Anuncios.de(b.churchId);
  final ex = b.existente;
  final titulo = recortar(b.titulo);

  void revisar() {
    final n = navegadorPara(nav);
    if (n == null) return;
    abrirEditorAnuncio(n, churchId: b.churchId, existente: ex, borrador: b);
  }

  if (ex == null) {
    final provisional = Announcement(
      id: idProvisional(),
      title: b.titulo,
      description: b.descripcion,
      author: b.autor,
      authorPosition: b.esGlobal && b.cargo.isNotEmpty ? b.cargo : null,
      createdAt: DateTime.now(),
      attachments: [
        for (final f in b.archivos)
          AnnouncementAttachment(
            id: '',
            url: '',
            name: f.name,
            format: _formatoDe(f.name),
          ),
      ],
      churchId: b.churchId,
    );
    return optimista<Announcement>(
      aplicar: () => lista.agregar(provisional),
      tarea: () => _publicar(b),
      confirmar: (a) => lista.confirmarNuevo(provisional.id, a),
      revertir: (_) {
        lista.quitarNuevo(provisional.id);
        // Crear no es idempotente: si la respuesta se perdió pero el
        // anuncio sí quedó, el refresco lo trae en vez de perderlo.
        lista.cargar();
      },
      queFallo: 'No se publicó "$titulo"',
      accion: 'Revisar',
      alAccion: revisar,
    );
  }

  int? op;
  return optimista<Announcement>(
    aplicar: () => op = lista.cambiar(
      ex.id,
      (a) => a.conTexto(
        title: b.titulo,
        description: b.descripcion,
        author: b.autor,
        authorPosition:
            b.esGlobal ? (b.cargo.isEmpty ? null : b.cargo) : a.authorPosition,
      ),
    ),
    tarea: () => b.esGlobal
        ? Locator.announcements.updateGlobal(
            ex.id,
            title: b.titulo,
            description: b.descripcion,
            author: b.autor,
            authorPosition: b.cargo,
          )
        : Locator.announcements.updateForChurch(
            churchId: b.churchId!,
            id: ex.id,
            title: b.titulo,
            description: b.descripcion,
            author: b.autor,
          ),
    confirmar: (a) => lista.confirmarCambio(op!, ex.id, a),
    revertir: (_) => lista.revertirCambio(op!, ex.id),
    queFallo: 'No se guardó el cambio en "$titulo"',
    accion: 'Revisar',
    alAccion: revisar,
  );
}

Future<Announcement> _publicar(BorradorAnuncio b) async {
  final files = <MultipartFile>[];
  for (final f in b.archivos) {
    final ruta = f.path;
    if (ruta == null) continue;
    files.add(await archivoParaEnviar(ruta, f.name));
  }
  if (b.esGlobal) {
    return Locator.announcements.createGlobal(
      title: b.titulo,
      description: b.descripcion,
      author: b.autor,
      authorPosition: b.cargo,
      attachments: files,
    );
  }
  return Locator.announcements.createForChurch(
    churchId: b.churchId!,
    title: b.titulo,
    description: b.descripcion,
    author: b.autor,
    attachments: files,
  );
}

/// Pregunta y, si la persona confirma, borra el anuncio enseguida: la
/// tarjeta se pliega y, si el servidor no acepta, vuelve a su lugar.
Future<void> eliminarAnuncio(
  BuildContext context,
  Announcement a, {
  required String? churchId,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Eliminar anuncio'),
      content: Text(
        '¿Eliminar el anuncio "${a.title}"? Esta acción no se puede deshacer.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  final lista = Anuncios.de(churchId);
  if (lista.pendiente(a.id)) return;
  await optimista<void>(
    aplicar: () => lista.borrar(a.id),
    tarea: () async {
      try {
        if (churchId == null) {
          await Locator.announcements.deleteGlobal(a.id);
        } else {
          await Locator.announcements.deleteFromChurch(churchId, a.id);
        }
      } catch (e) {
        if (!yaNoExiste(e)) rethrow;
      }
    },
    confirmar: (_) => lista.confirmarBorrado(a.id),
    revertir: (_) => lista.revertirBorrado(a.id),
    queFallo: 'No se eliminó "${recortar(a.title)}"',
  );
}
