import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/sync/sincronia.dart';
import 'church_edit_screen.dart';
import 'lista_viva.dart';

/// Lo que el panel sabe de las iglesias, compartido entre la pestaña
/// Iglesias y la edición de cada una: al guardar, la edición se cierra y la
/// tarjeta de la lista ya muestra lo nuevo (con la imagen elegida, tomada del
/// teléfono, mientras se sube).
class Iglesias {
  Iglesias._();

  static final _porCuenta = AlmacenPorCuenta<_EstadoIglesias>(
    (_) => _EstadoIglesias(),
  );

  static _EstadoIglesias get _e => _porCuenta.de('');

  static ListaViva<Church> get lista => _e.lista;

  /// Imagen principal elegida que todavía se está subiendo.
  static File? imagenLocal(String id) => _e.principal[id];

  /// Portada elegida que todavía se está subiendo.
  static File? portadaLocal(String id) => _e.portada[id];

  /// Lo último que se sabe de una iglesia (con lo pendiente encima), para
  /// pintar su edición al instante.
  static Church? conocida(String id) => lista.buscar(id) ?? _e.fichas[id];

  static void recordarFicha(Church c) => _e.fichas[c.id] = c;

  /// El servidor confirmó un cambio: la ficha guardada en el teléfono se
  /// pone al día para que al abrir la edición no aparezca lo de antes.
  static void fichaConfirmada(Church c) => _e.fichaConfirmada(c);

  /// Borrador que dejó un guardado fallido ("Revisar"). Se entrega una vez.
  static BorradorIglesia? tomarBorrador(String id) => _e.borradores.remove(id);

  /// Para pruebas: empieza de cero.
  static void olvidar() => _porCuenta.olvidar();
}

class _EstadoIglesias {
  final lista = ListaViva<Church>(
    idDe: (c) => c.id,
    traer: (enCache) => Locator.churches.list(enCache: enCache),
    claveCache: CacheLocal.claveDe('/admin/churches'),
    aJson: iglesiaAJson,
  );
  final Map<String, File> principal = {};
  final Map<String, File> portada = {};
  final Map<String, Church> fichas = {};
  final Map<String, BorradorIglesia> borradores = {};

  /// Cuenta dueña de este estado: una respuesta que llegue después de
  /// cambiar de cuenta no se guarda en la memoria de la otra.
  final String? cuenta = CacheLocal.admin.cuenta;

  void fichaConfirmada(Church c) {
    fichas[c.id] = c;
    if (CacheLocal.admin.cuenta != cuenta) return;
    CacheLocal.admin.guardar(
      CacheLocal.claveDe('/admin/churches/${c.id}'),
      iglesiaAJson(c),
    );
  }
}

/// Forma en que el servidor entrega una iglesia, para la memoria del
/// teléfono (la lee `Church.fromJson`).
Map<String, dynamic> iglesiaAJson(Church c) => {
      'id': c.id,
      'name': c.name,
      'city': c.city,
      'address': c.address,
      'avgAttendance': c.avgAttendance,
      'isActive': c.isActive,
      'mainImageUrl': c.mainImageUrl,
      'coverImageUrl': c.coverImageUrl,
      'mapsLat': c.mapsLat,
      'mapsLng': c.mapsLng,
      'mapsUrl': c.mapsUrl,
    };

/// Copia con otro estado (domain.dart no trae copyWith).
extension IglesiaConEstado on Church {
  Church conEstado(bool activa) => Church(
        id: id,
        name: name,
        city: city,
        address: address,
        avgAttendance: avgAttendance,
        isActive: activa,
        mainImageUrl: mainImageUrl,
        coverImageUrl: coverImageUrl,
        mapsLat: mapsLat,
        mapsLng: mapsLng,
        mapsUrl: mapsUrl,
      );
}

/// Lo que se escribió en la edición de una iglesia. Si el servidor no lo
/// acepta, "Revisar" vuelve a abrir la edición con esto, imágenes incluidas.
class BorradorIglesia {
  const BorradorIglesia({
    required this.id,
    required this.nombre,
    required this.ciudad,
    required this.direccion,
    required this.asistenciaTexto,
    this.lat,
    this.lng,
    this.quitarUbicacion = false,
    this.principal,
    this.nombrePrincipal,
    this.portada,
    this.nombrePortada,
  });

  final String id;
  final String nombre;
  final String ciudad;
  final String direccion;

  /// Tal como se escribió (vacío = no se cambia: el servicio no sabe
  /// borrarla, ver el informe).
  final String asistenciaTexto;
  final double? lat;
  final double? lng;
  final bool quitarUbicacion;
  final File? principal;
  final String? nombrePrincipal;
  final File? portada;
  final String? nombrePortada;

  int? get asistencia => int.tryParse(asistenciaTexto.trim());

  /// Cómo se ve la iglesia con este borrador, antes de que el servidor
  /// responda. La asistencia vacía la quita (el servidor la guarda sin dato).
  Church aplicarA(Church c) => Church(
        id: c.id,
        name: nombre,
        city: ciudad,
        address: direccion.isEmpty ? null : direccion,
        avgAttendance: asistenciaTexto.trim().isEmpty ? null : (asistencia ?? c.avgAttendance),
        isActive: c.isActive,
        mainImageUrl: c.mainImageUrl,
        coverImageUrl: c.coverImageUrl,
        mapsLat: quitarUbicacion ? null : (lat ?? c.mapsLat),
        mapsLng: quitarUbicacion ? null : (lng ?? c.mapsLng),
        mapsUrl: quitarUbicacion
            ? null
            : (lat != null && lng != null
                ? 'https://www.google.com/maps?q=$lat,$lng'
                : c.mapsUrl),
      );
}

/// Guarda la edición de una iglesia por detrás: la tarjeta cambia de
/// inmediato y, si el servidor no acepta, vuelve a como estaba y el aviso
/// ofrece "Revisar".
Future<bool> guardarIglesia(BorradorIglesia b, {NavigatorState? nav}) {
  // Se toma el estado de la cuenta actual: si se cierra sesión a mitad, la
  // respuesta no cae en la lista de otra persona.
  final e = Iglesias._e;
  final lista = e.lista;
  int? op;

  void soltarImagenes() {
    if (b.principal != null && identical(e.principal[b.id], b.principal)) {
      e.principal.remove(b.id);
    }
    if (b.portada != null && identical(e.portada[b.id], b.portada)) {
      e.portada.remove(b.id);
    }
  }

  return optimista<Church>(
    aplicar: () {
      if (b.principal != null) e.principal[b.id] = b.principal!;
      if (b.portada != null) e.portada[b.id] = b.portada!;
      op = lista.cambiar(b.id, b.aplicarA);
    },
    // En fila con el cambio de estado, para que el servidor los reciba en
    // el orden en que se hicieron.
    tarea: () => lista.enFila(b.id, () => _enviar(b)),
    confirmar: (c) {
      soltarImagenes();
      e.fichaConfirmada(c);
      lista.confirmarCambio(op!, b.id, c);
    },
    revertir: (_) {
      soltarImagenes();
      lista.revertirCambio(op!, b.id);
    },
    queFallo: 'No se guardaron los cambios de "${recortar(b.nombre)}"',
    accion: 'Revisar',
    alAccion: () {
      final n = navegadorPara(nav);
      if (n == null) return;
      e.borradores[b.id] = b;
      n.push(
        MaterialPageRoute(builder: (_) => ChurchEditScreen(churchId: b.id)),
      );
    },
  );
}

Future<Church> _enviar(BorradorIglesia b) async {
  final principal = b.principal == null
      ? null
      : await archivoParaEnviar(b.principal!.path, b.nombrePrincipal);
  final portada = b.portada == null
      ? null
      : await archivoParaEnviar(b.portada!.path, b.nombrePortada);
  // El nombre es el de registro: solo lo cambian la principal y quien
  // gestiona todas las iglesias. A los demás la API se lo ignora, así que ni
  // se manda.
  final cuenta = Locator.authState.account;
  return Locator.churches.update(
    b.id,
    name: (cuenta?.gestionaTodasLasIglesias ?? false) ? b.nombre : null,
    city: b.ciudad,
    address: b.direccion,
    avgAttendance: b.asistencia,
    clearAvgAttendance: b.asistenciaTexto.trim().isEmpty,
    mapsLat: b.lat,
    mapsLng: b.lng,
    clearLocation: b.quitarUbicacion,
    mainImage: principal,
    coverImage: portada,
  );
}

/// Deja la iglesia activa o inactiva. El botón del servidor solo invierte el
/// estado, así que antes se mira cómo está: un reintento o un doble toque no
/// pueden dejarla al revés de lo que la persona pidió. Solo lo cambian la
/// principal y quien gestiona todas las iglesias: la pantalla no se lo ofrece
/// a nadie más y la API ignora el campo si llega por la edición normal.
Future<Church> ponerEstadoIglesia(String id, bool activa) async {
  final cuenta = Locator.authState.account;
  if (cuenta != null &&
      cuenta.hasGlobalPermission(GlobalPermission.MANAGE_CHURCHES)) {
    final actual = await Locator.churches.get(id);
    if (actual.isActive == activa) return actual;
    return Locator.churches.toggleActive(id);
  }
  return Locator.churches.update(id, isActive: activa);
}
