import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/sync/sincronia.dart';
import 'lista_viva.dart';
import 'studies_screen.dart';

/// Estudios en audio de cada iglesia. Una subida puede tardar minutos: vive
/// aquí y no en la pantalla, así que sigue aunque la persona salga, y al
/// volver el estudio se ve como "Subiendo…" hasta que el servidor lo
/// confirme.
class Estudios {
  Estudios._();

  static final _listas = AlmacenPorCuenta<ListaViva<ChurchStudy>>(
    (churchId) => ListaViva<ChurchStudy>(
      idDe: (s) => s.id,
      traer: (enCache) => Locator.studies.list(churchId, enCache: enCache),
      claveCache: CacheLocal.claveDe('/admin/churches/$churchId/studies'),
      aJson: estudioAJson,
    ),
  );

  static ListaViva<ChurchStudy> de(String churchId) => _listas.de(churchId);

  static final Map<String, void Function(BorradorEstudio)> _formularios = {};

  static void registrarFormulario(
    String churchId,
    void Function(BorradorEstudio) recibir,
  ) =>
      _formularios[churchId] = recibir;

  static void soltarFormulario(
    String churchId,
    void Function(BorradorEstudio) recibir,
  ) {
    if (identical(_formularios[churchId], recibir)) {
      _formularios.remove(churchId);
    }
  }

  /// Para pruebas: empieza de cero.
  static void olvidar() {
    _listas.olvidar();
    _formularios.clear();
  }
}

/// Forma en que el servidor entrega un estudio (la lee `ChurchStudy.fromJson`).
Map<String, dynamic> estudioAJson(ChurchStudy s) => {
      'id': s.id,
      'churchId': s.churchId,
      'teacherName': s.teacherName,
      'topic': s.topic,
      'outline': s.outline,
      'audioUrl': s.audioUrl,
      'audioFormat': s.audioFormat,
      'createdAt': s.createdAt?.toIso8601String(),
    };

/// Lo que se escribió para un estudio nuevo, audio incluido.
class BorradorEstudio {
  const BorradorEstudio({
    required this.churchId,
    required this.churchName,
    required this.ensenador,
    required this.tema,
    required this.bosquejo,
    required this.audio,
  });

  final String churchId;
  final String churchName;
  final String ensenador;
  final String tema;
  final String bosquejo;
  final PlatformFile audio;
}

/// Sube un estudio sin dejar a la persona esperando: aparece arriba como
/// "Subiendo…" y se completa cuando el servidor responde.
Future<bool> subirEstudio(BorradorEstudio b, {NavigatorState? nav}) {
  final lista = Estudios.de(b.churchId);
  final provisional = ChurchStudy(
    id: idProvisional(),
    churchId: b.churchId,
    teacherName: b.ensenador,
    topic: b.tema,
    outline: b.bosquejo.trim().isEmpty ? null : b.bosquejo.trim(),
    audioUrl: '',
    createdAt: DateTime.now(),
  );

  void revisar() {
    final recibir = Estudios._formularios[b.churchId];
    if (recibir != null) {
      recibir(b);
      return;
    }
    navegadorPara(nav)?.push(
      MaterialPageRoute(
        builder: (_) => StudiesScreen(
          churchId: b.churchId,
          churchName: b.churchName,
          borrador: b,
        ),
      ),
    );
  }

  return optimista<ChurchStudy>(
    aplicar: () => lista.agregar(provisional),
    tarea: () async {
      final audio = await archivoParaEnviar(b.audio.path!, b.audio.name);
      return Locator.studies.create(
        b.churchId,
        teacherName: b.ensenador,
        topic: b.tema,
        outline: b.bosquejo,
        audio: audio,
      );
    },
    confirmar: (s) => lista.confirmarNuevo(provisional.id, s),
    revertir: (_) {
      lista.quitarNuevo(provisional.id);
      // Crear no es idempotente: si sí quedó, el refresco lo trae.
      lista.cargar();
    },
    queFallo: 'No se subió "${recortar(b.tema)}"',
    accion: 'Revisar',
    alAccion: revisar,
  );
}

/// Pregunta y, si la persona confirma, quita el estudio enseguida.
Future<void> eliminarEstudio(
  BuildContext context,
  ChurchStudy s, {
  required String churchId,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Eliminar estudio'),
      content: Text('¿Eliminar "${s.topic}"? No se puede deshacer.'),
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
  final lista = Estudios.de(churchId);
  if (lista.pendiente(s.id)) return;
  await optimista<void>(
    aplicar: () => lista.borrar(s.id),
    tarea: () async {
      try {
        await Locator.studies.delete(churchId, s.id);
      } catch (e) {
        if (!yaNoExiste(e)) rethrow;
      }
    },
    confirmar: (_) => lista.confirmarBorrado(s.id),
    revertir: (_) => lista.revertirBorrado(s.id),
    queFallo: 'No se eliminó "${recortar(s.topic)}"',
  );
}
