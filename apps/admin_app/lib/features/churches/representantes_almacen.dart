import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/sync/sincronia.dart';
import 'directors_screen.dart';
import 'lista_viva.dart';

/// Representantes de cada iglesia. La lista y lo que se está guardando viven
/// aquí y no en la pantalla: si la persona sale antes de que el servidor
/// responda, el cambio sigue su curso y al volver se ve como quedó.
class Representantes {
  Representantes._();

  static final _porCuenta = AlmacenPorCuenta<_EstadoRepresentantes>(
    _EstadoRepresentantes.new,
  );

  static ListaViva<ChurchDirector> de(String churchId) =>
      _porCuenta.de(churchId).lista;

  /// Foto elegida en el teléfono que todavía se está subiendo.
  static File? fotoLocal(String churchId, String id) =>
      _porCuenta.de(churchId).fotos[id];

  /// Formulario abierto de cada iglesia, para devolverle un borrador.
  static final Map<String, void Function(BorradorRepresentante)> _formularios =
      {};

  static void registrarFormulario(
    String churchId,
    void Function(BorradorRepresentante) recibir,
  ) =>
      _formularios[churchId] = recibir;

  static void soltarFormulario(
    String churchId,
    void Function(BorradorRepresentante) recibir,
  ) {
    if (identical(_formularios[churchId], recibir)) {
      _formularios.remove(churchId);
    }
  }

  /// Para pruebas: empieza de cero.
  static void olvidar() {
    _porCuenta.olvidar();
    _formularios.clear();
  }
}

class _EstadoRepresentantes {
  _EstadoRepresentantes(String churchId)
      : lista = ListaViva<ChurchDirector>(
          idDe: (d) => d.id,
          traer: (enCache) =>
              Locator.directors.list(churchId, enCache: enCache),
          // El servidor los ordena por llegada: el nuevo va al final.
          nuevosAlFinal: true,
          claveCache:
              CacheLocal.claveDe('/admin/churches/$churchId/directors'),
          aJson: representanteAJson,
        );

  final ListaViva<ChurchDirector> lista;
  final Map<String, File> fotos = {};
}

/// Forma en que el servidor entrega un representante (la lee
/// `ChurchDirector.fromJson`). Va a la memoria cifrada del teléfono.
Map<String, dynamic> representanteAJson(ChurchDirector d) => {
      'id': d.id,
      'churchId': d.churchId,
      'displayName': d.displayName,
      'role': d.role,
      'phone': d.phone,
      'email': d.email,
      'photoUrl': d.photoUrl,
      'linkedAdminUsername': d.linkedAdminUsername,
    };

/// Lo que se escribió en el formulario de representantes.
class BorradorRepresentante {
  const BorradorRepresentante({
    required this.churchId,
    required this.churchName,
    this.editandoId,
    required this.nombre,
    required this.cargo,
    required this.celular,
    required this.correo,
    this.foto,
    this.fotoActual,
  });

  final String churchId;
  final String churchName;

  /// null = representante nuevo.
  final String? editandoId;
  final String nombre;
  final String cargo;
  final String celular;
  final String correo;
  final File? foto;
  final String? fotoActual;

  String? _opcional(String v) => v.trim().isEmpty ? null : v.trim();

  ChurchDirector aplicarA(ChurchDirector d) => ChurchDirector(
        id: d.id,
        churchId: d.churchId,
        displayName: nombre.trim(),
        role: cargo.trim(),
        phone: _opcional(celular),
        email: _opcional(correo),
        photoUrl: d.photoUrl,
        linkedAdminUsername: d.linkedAdminUsername,
      );
}

/// Al editar, el servidor devuelve el registro del representante sin la
/// cuenta de administración vinculada (solo el listado la trae). Si se usara
/// tal cual, la tarjeta perdería la foto de esa cuenta y su usuario, y esa
/// versión empobrecida quedaría guardada en el teléfono. En el listado la
/// foto de la cuenta vinculada gana sobre la propia, así que se conserva la
/// que se veía.
ChurchDirector _conVinculoDe(ChurchDirector servidor, ChurchDirector? previo) {
  final usuario = previo?.linkedAdminUsername;
  // Si algún día el servidor responde con la cuenta, se le cree a él.
  if (usuario == null || servidor.linkedAdminUsername != null) return servidor;
  return ChurchDirector(
    id: servidor.id,
    churchId: servidor.churchId,
    displayName: servidor.displayName,
    role: servidor.role,
    phone: servidor.phone,
    email: servidor.email,
    photoUrl: previo!.photoUrl ?? servidor.photoUrl,
    linkedAdminUsername: usuario,
  );
}

/// Agrega o edita un representante sin esperar al servidor.
Future<bool> guardarRepresentante(
  BorradorRepresentante b, {
  NavigatorState? nav,
}) {
  final estado = Representantes._porCuenta.de(b.churchId);
  final lista = estado.lista;
  final nombre = recortar(b.nombre);

  void revisar() {
    final recibir = Representantes._formularios[b.churchId];
    if (recibir != null) {
      recibir(b);
      return;
    }
    final n = navegadorPara(nav);
    n?.push(
      MaterialPageRoute(
        builder: (_) => DirectorsScreen(
          churchId: b.churchId,
          churchName: b.churchName,
          borrador: b,
        ),
      ),
    );
  }

  void soltarFoto(String id) {
    if (b.foto != null && identical(estado.fotos[id], b.foto)) {
      estado.fotos.remove(id);
    }
  }

  Future<ChurchDirector> enviar() async {
    final foto =
        b.foto == null ? null : await archivoParaEnviar(b.foto!.path, null);
    final id = b.editandoId;
    if (id == null) {
      return Locator.directors.create(
        b.churchId,
        displayName: b.nombre,
        role: b.cargo,
        phone: b.celular,
        email: b.correo,
        photo: foto,
      );
    }
    return Locator.directors.update(
      id,
      displayName: b.nombre,
      role: b.cargo,
      phone: b.celular,
      email: b.correo,
      photo: foto,
    );
  }

  final editandoId = b.editandoId;
  if (editandoId == null) {
    final provisional = b.aplicarA(
      ChurchDirector(
        id: idProvisional(),
        churchId: b.churchId,
        displayName: '',
        role: '',
      ),
    );
    return optimista<ChurchDirector>(
      aplicar: () {
        if (b.foto != null) estado.fotos[provisional.id] = b.foto!;
        lista.agregar(provisional);
      },
      tarea: enviar,
      confirmar: (d) {
        soltarFoto(provisional.id);
        lista.confirmarNuevo(provisional.id, d);
      },
      revertir: (_) {
        soltarFoto(provisional.id);
        lista.quitarNuevo(provisional.id);
        // Crear no es idempotente: si sí quedó, el refresco lo trae.
        lista.cargar();
      },
      queFallo: 'No se agregó a "$nombre"',
      accion: 'Revisar',
      alAccion: revisar,
    );
  }

  int? op;
  return optimista<ChurchDirector>(
    aplicar: () {
      if (b.foto != null) estado.fotos[editandoId] = b.foto!;
      op = lista.cambiar(editandoId, b.aplicarA);
    },
    tarea: enviar,
    confirmar: (d) {
      // Se lee antes de confirmar: es la tarjeta tal como se veía, con la
      // cuenta vinculada que trajo la lista.
      final previo = lista.buscar(editandoId);
      soltarFoto(editandoId);
      final junto = _conVinculoDe(d, previo);
      lista.confirmarCambio(op!, editandoId, junto);
      // Con foto nueva y cuenta vinculada no se sabe cuál de las dos muestra
      // el servidor (la de la cuenta, si tiene una): se le pregunta sin que
      // se note. Este refresco empieza después de confirmar, así que lo que
      // traiga manda sobre lo de arriba.
      if (b.foto != null && !identical(junto, d)) lista.cargar();
    },
    revertir: (_) {
      soltarFoto(editandoId);
      lista.revertirCambio(op!, editandoId);
    },
    queFallo: 'No se guardaron los cambios de "$nombre"',
    accion: 'Revisar',
    alAccion: revisar,
  );
}

/// Pregunta y, si la persona confirma, quita al representante enseguida.
Future<void> eliminarRepresentante(
  BuildContext context,
  ChurchDirector d, {
  required String churchId,
  VoidCallback? alAceptar,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Eliminar representante'),
      content: Text('¿Eliminar a "${d.displayName}"?'),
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
  final lista = Representantes.de(churchId);
  if (lista.pendiente(d.id)) return;
  alAceptar?.call();
  await optimista<void>(
    aplicar: () => lista.borrar(d.id),
    tarea: () async {
      try {
        await Locator.directors.delete(d.id);
      } catch (e) {
        if (!yaNoExiste(e)) rethrow;
      }
    },
    confirmar: (_) => lista.confirmarBorrado(d.id),
    revertir: (_) => lista.revertirBorrado(d.id),
    queFallo: 'No se eliminó a "${recortar(d.displayName)}"',
  );
}
