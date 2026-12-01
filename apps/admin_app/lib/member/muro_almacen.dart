import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../core/ajustes/ajustes_app.dart';
import '../core/state/locator.dart';
import '../core/sync/cache_local.dart';
import '../core/sync/sincronia.dart';
import 'member_api.dart';
import 'member_models.dart';

/// Lo que la persona escribió para publicar. Sobrevive al cierre de la
/// pantalla de publicar: si el servidor no lo acepta, "Revisar" la vuelve a
/// abrir con todo tal cual.
class BorradorPublicacion {
  BorradorPublicacion({
    required this.id,
    required this.oracion,
    required this.texto,
    required this.visibilidad,
    required this.urgente,
    required this.fotos,
  });

  /// uuid generado en el teléfono: es el id de la publicación. Si el envío se
  /// repite con el mismo id, el servidor devuelve la misma y no duplica.
  final String id;
  final bool oracion;
  final String texto;
  final Visibilidad visibilidad;
  final bool urgente;
  final List<XFile> fotos;

  bool get pideUrgente => oracion && urgente && visibilidad != Visibilidad.pastors;

  /// ¿Es lo mismo que ya se intentó enviar? Entonces se reusa el id: si el
  /// primer intento sí llegó, el servidor no crea otra.
  bool mismoContenido(BorradorPublicacion o) =>
      oracion == o.oracion &&
      texto == o.texto &&
      visibilidad == o.visibilidad &&
      pideUrgente == o.pideUrgente &&
      fotos.map((f) => f.path).join('|') == o.fotos.map((f) => f.path).join('|');
}

/// Copias con cambios: los modelos son compartidos y casi todo es final.
extension CopiaPublicacion on Publicacion {
  Publicacion copiar({String? body, bool? edited, int? updateCount}) => Publicacion(
        id: id,
        kind: kind,
        parentId: parentId,
        parentSummary: parentSummary,
        body: body ?? this.body,
        visibility: visibility,
        media: media,
        urgent: urgent,
        urgentStatus: urgentStatus,
        prayerCount: prayerCount,
        amenCount: amenCount,
        commentCount: commentCount,
        updateCount: updateCount ?? this.updateCount,
        iPrayed: iPrayed,
        iAmen: iAmen,
        mine: mine,
        hidden: hidden,
        hiddenReason: hiddenReason,
        edited: edited ?? this.edited,
        createdAt: createdAt,
        author: author,
        updates: updates,
        comments: comments,
        praying: praying,
      );
}

extension CopiaHermano on Hermano {
  Hermano copiar({bool? blockedByMe, bool? mutedByMe}) => Hermano(
        id: id,
        displayName: displayName,
        photoUrl: photoUrl,
        bio: bio,
        churchId: churchId,
        churchName: churchName,
        phone: phone,
        email: email,
        birthday: birthday,
        blockedByMe: blockedByMe ?? this.blockedByMe,
        mutedByMe: mutedByMe ?? this.mutedByMe,
        canMessage: canMessage,
        canAddToGroup: canAddToGroup,
        daysUntil: daysUntil,
      );
}

/// Quien escribe desde este teléfono, para lo que se muestra antes de que
/// el servidor responda.
Autor autorYo() {
  final yo = Locator.member.yo;
  return Autor(
    id: yo?.id ?? '',
    displayName: yo?.displayName ?? 'Yo',
    photoUrl: yo?.photoUrl,
    churchName: yo?.churchName,
  );
}

/// "Actualización de: (motivo)": la primera línea, como la resume el servidor.
String resumenMotivo(String texto, [int max = 90]) {
  final linea = texto.trim().split('\n').first.trim();
  return linea.length > max ? '${linea.substring(0, max - 1).trimRight()}…' : linea;
}

class _Creacion {
  _Creacion(this.provisional, {this.borrador, this.padreId});
  final Publicacion provisional;
  final BorradorPublicacion? borrador;
  final String? padreId;
}

/// Bloqueo o silencio decidido en este teléfono durante la sesión.
class _Marca {
  _Marca(this.on);
  final bool on;

  /// Cuándo lo confirmó el servidor (null mientras va en camino).
  DateTime? confirmado;
}

/// Estado compartido del muro entre pestañas y pantallas (muro, detalle,
/// perfil de un hermano, publicar).
///
/// Cada publicación tiene una sola copia vigente por id: así, orar en el
/// detalle se ve también en la tarjeta del muro, y una edición o un borrado
/// se ve en todas partes a la vez. Lo que se oculta (borrado, bloqueo,
/// silencio) no se saca de las listas de cada pantalla: se filtra al pintar,
/// de modo que si el servidor lo rechaza vuelve exactamente a su sitio.
class MuroAlmacen extends ChangeNotifier {
  MuroAlmacen();

  /// Instancia de la app. Las pruebas pueden poner una propia.
  static MuroAlmacen I = MuroAlmacen();

  static const _uuid = Uuid();
  static String nuevoId() => _uuid.v4();

  String? _cuenta;

  /// Sube cada vez que se olvida todo (cierre de sesión o cambio de cuenta).
  /// Lo que estaba en camino lo compara al volver del servidor: si cambió, no
  /// toca nada ni avisa, para que a quien entre después en el mismo teléfono
  /// no le aparezca lo de la cuenta anterior.
  int _generacion = 0;

  final Map<String, Publicacion> _porId = {};
  final Map<String, DateTime> _tocadaEn = {};
  final Map<String, int> _ocupadas = {};
  final Set<String> _guardando = {};

  final List<_Creacion> _creando = [];
  final List<Publicacion> _recientes = [];
  final Map<String, double> _progreso = {};
  final Map<String, List<String>> _fotosLocales = {};
  int _nuevas = 0;

  final Set<String> _borrando = {};
  final Set<String> _borradas = {};
  final Set<String> _comentariosBorrados = {};

  final Map<String, _Marca> _bloqueos = {};
  final Map<String, _Marca> _silencios = {};

  final Map<String, Hermano> _hermanos = {};

  BorradorPublicacion? _borradorFallido;

  /// Orar y Amén: estado que confirmó el servidor antes de la racha de
  /// toques, el último deseado mientras uno va en camino, y cuáles van.
  final Map<String, (bool, int)> _base = {};
  final Map<String, bool> _deseado = {};
  final Set<String> _reaccionEnVuelo = {};

  /// Sube cada vez que el muro debería refrescarse por detrás (algo se
  /// confirmó y lo guardado en el teléfono quedó viejo).
  final ValueNotifier<int> pideRefresco = ValueNotifier<int>(0);

  /* ───────────── Cuenta ───────────── */

  /// Si cambió la cuenta del teléfono, se olvida lo de la anterior.
  void _verificarCuenta() {
    String? id;
    try {
      id = Locator.member.yo?.id;
    } catch (_) {
      id = null;
    }
    // Sin cuenta (mientras se cierra la sesión) no se decide nada: limpiar()
    // ya olvidó lo de la anterior.
    if (id == null || id == _cuenta) return;
    // Otra cuenta, o la primera después de cerrar sesión (_cuenta en null):
    // lo que haya quedado en memoria no es de quien acaba de entrar.
    _olvidarTodo();
    _cuenta = id;
  }

  void _olvidarTodo() {
    _generacion++;
    _refresco?.cancel();
    _porId.clear();
    _tocadaEn.clear();
    _ocupadas.clear();
    _guardando.clear();
    _creando.clear();
    _recientes.clear();
    _progreso.clear();
    _fotosLocales.clear();
    _borrando.clear();
    _borradas.clear();
    _comentariosBorrados.clear();
    _bloqueos.clear();
    _silencios.clear();
    _hermanos.clear();
    _borradorFallido = null;
    _base.clear();
    _deseado.clear();
    _reaccionEnVuelo.clear();
  }

  /// Para pruebas y cierres de sesión.
  void limpiar() {
    _olvidarTodo();
    _cuenta = null;
    notifyListeners();
  }

  /// La sesión en que se hace una acción. Las pantallas lo guardan al
  /// empezarla y lo comparan con [sigue] al volver del servidor.
  int get generacion {
    _verificarCuenta();
    return _generacion;
  }

  /// ¿Sigue abierta la sesión de la generación [g]?
  bool sigue(int g) => g == _generacion;

  /// Hace la [tarea] solo si la sesión de [g] sigue abierta: un reintento
  /// (automático o desde el aviso) después de cerrar la sesión no sale, y
  /// menos con la cuenta de otra persona.
  Future<T> soloSiSigue<T>(int g, Future<T> Function() tarea) =>
      sigue(g) ? tarea() : Future<T>.error(MemberApiException(401, 'Se cerró la sesión antes de terminar.'));

  /* ───────────── Lecturas ───────────── */

  /// Lo que trajo el servidor (o la memoria del teléfono), convertido a las
  /// copias vigentes. [pedidoEn] es cuándo salió el pedido: lo que se cambió
  /// en el teléfono después no se pisa con datos viejos. Sin [pedidoEn] (lo
  /// guardado en el teléfono), lo que ya se conoce en la sesión gana.
  List<Publicacion> unificar(Iterable<Publicacion> lista, {DateTime? pedidoEn, bool delMuro = false}) {
    _verificarCuenta();
    var cambio = false;
    final r = <Publicacion>[];
    for (final p in lista) {
      final ya = _porId[p.id];
      final tocada = _tocadaEn[p.id];
      final conservar = ya != null &&
          (pedidoEn == null || (_ocupadas[p.id] ?? 0) > 0 || (tocada != null && tocada.isAfter(pedidoEn)));
      if (conservar) {
        r.add(ya);
      } else {
        _porId[p.id] = p;
        r.add(p);
      }
      if (pedidoEn != null) {
        // El servidor lo muestra: si se había bloqueado o silenciado antes de
        // este pedido, se deshizo en otra parte (por ejemplo, en Ajustes).
        final b = _bloqueos[p.author.id];
        if (b != null && b.on && b.confirmado != null && b.confirmado!.isBefore(pedidoEn)) {
          _bloqueos.remove(p.author.id);
          cambio = true;
        }
        final s = _silencios[p.author.id];
        if (delMuro && s != null && s.on && s.confirmado != null && s.confirmado!.isBefore(pedidoEn)) {
          _silencios.remove(p.author.id);
          cambio = true;
        }
      }
    }
    if (cambio) notifyListeners();
    return r;
  }

  /// La copia vigente de una publicación.
  Publicacion vigente(Publicacion p) {
    _verificarCuenta();
    return _porId[p.id] ?? p;
  }

  Publicacion? buscar(String id) {
    _verificarCuenta();
    return _porId[id] ?? _recientes.where((p) => p.id == id).firstOrNull;
  }

  /// ¿Se debe ver? (no borrada, autor no bloqueado y, en el muro, no
  /// silenciado). Las actualizaciones de una petición borrada tampoco.
  bool visible(Publicacion p, {bool enMuro = true}) {
    _verificarCuenta();
    if (_borradas.contains(p.id)) return false;
    if (p.parentId != null && _borradas.contains(p.parentId)) return false;
    if (bloqueado(p.author.id)) return false;
    if (enMuro && silenciado(p.author.id)) return false;
    return true;
  }

  bool borrada(String id) => _borradas.contains(id);
  bool borrando(String id) => _borrando.contains(id);
  bool guardando(String id) => _guardando.contains(id);
  bool provisional(String id) => _creando.any((c) => c.provisional.id == id);
  double? progreso(String id) => _progreso[id];
  List<String> fotosLocales(String id) => _fotosLocales[id] ?? const [];
  bool comentarioBorrado(String id) => _comentariosBorrados.contains(id);

  bool bloqueado(String autorId) {
    _verificarCuenta();
    return _bloqueos[autorId]?.on ?? false;
  }

  bool silenciado(String autorId) {
    _verificarCuenta();
    return _silencios[autorId]?.on ?? false;
  }

  /// Lo decidido en el teléfono en esta sesión (null si nada).
  bool? bloqueadoLocal(String autorId) {
    _verificarCuenta();
    return _bloqueos[autorId]?.on;
  }

  bool? silenciadoLocal(String autorId) {
    _verificarCuenta();
    return _silencios[autorId]?.on;
  }

  /// Cuántas publicaciones nuevas se han empezado (el muro sube al inicio).
  int get nuevas => _nuevas;

  /// Publicaciones y actualizaciones propias que se están creando y las que
  /// ya se confirmaron en esta sesión, de la más nueva a la más vieja.
  List<Publicacion> provisionales(bool Function(Publicacion) encaja) {
    _verificarCuenta();
    return [
      for (final c in _creando)
        if (encaja(c.provisional)) c.provisional,
    ];
  }

  List<Publicacion> recientes(bool Function(Publicacion) encaja) {
    _verificarCuenta();
    return [
      for (final p in _recientes)
        if (encaja(p) && visible(p)) vigente(p),
    ];
  }

  /// Actualizaciones nuevas de una petición (en camino o confirmadas).
  List<Publicacion> actualizacionesNuevas(String padreId) {
    _verificarCuenta();
    return [
      for (final c in _creando)
        if (c.padreId == padreId) c.provisional,
      for (final p in _recientes)
        if (p.parentId == padreId) vigente(p),
    ];
  }

  /// Datos de un hermano ya vistos (directorio, cumpleaños), para pintar su
  /// perfil sin esperar.
  void recordarHermanos(Iterable<Hermano> l) {
    _verificarCuenta();
    for (final h in l) {
      _hermanos[h.id] = h;
    }
  }

  Hermano? hermano(String id) {
    _verificarCuenta();
    return _hermanos[id];
  }

  /// Nombre y foto de alguien a partir de lo que ya se vio de él en el muro.
  Autor? autor(String id) {
    _verificarCuenta();
    for (final p in _porId.values) {
      if (p.author.id == id) return p.author;
    }
    return null;
  }

  /// Lo que no se pudo publicar, para "Revisar" o para la próxima vez que se
  /// abra la pantalla de publicar. Se entrega una sola vez.
  BorradorPublicacion? tomarBorrador() {
    _verificarCuenta();
    final b = _borradorFallido;
    _borradorFallido = null;
    return b;
  }

  void guardarBorrador(BorradorPublicacion b) {
    _verificarCuenta();
    _borradorFallido = b;
  }

  /* ───────────── Ayudas internas ───────────── */

  void _poner(Publicacion p) {
    _porId[p.id] = p;
    _tocadaEn[p.id] = DateTime.now();
  }

  Publicacion _registrar(Publicacion p) => _porId.putIfAbsent(p.id, () => p);

  void ocupar(String id) => _ocupadas[id] = (_ocupadas[id] ?? 0) + 1;

  void soltar(String id) {
    final n = (_ocupadas[id] ?? 1) - 1;
    if (n <= 0) {
      _ocupadas.remove(id);
    } else {
      _ocupadas[id] = n;
    }
    _tocadaEn[id] = DateTime.now();
  }

  Timer? _refresco;

  void _pedirRefresco() {
    _refresco?.cancel();
    _refresco = Timer(const Duration(milliseconds: 400), () => pideRefresco.value++);
  }

  /// Corrige lo guardado en el teléfono (todas las vistas del muro y la
  /// franja de urgentes) tras un cambio confirmado: así, al volver a abrir la
  /// app, no reaparece por un instante lo que ya se borró u ocultó.
  static const _filtrosMuro = ['all', 'prayers', 'posts', 'church'];

  Future<void> _corregirGuardado({
    bool Function(Map<dynamic, dynamic> j)? quitar,
    void Function(Map<String, dynamic> j)? cambiar,
    bool urgentes = true,
  }) async {
    List<dynamic> corregir(List<dynamic> l) {
      final r = <dynamic>[];
      for (final e in l) {
        if (e is Map && quitar != null && quitar(e)) continue;
        if (e is Map && cambiar != null) {
          final m = Map<String, dynamic>.from(e);
          cambiar(m);
          r.add(m);
        } else {
          r.add(e);
        }
      }
      return r;
    }
    // Si la sesión se cierra a mitad de camino, la memoria ya es de otra
    // cuenta: no se escribe en ella.
    final gen = _generacion;
    final c = CacheLocal.hermano;
    for (final f in _filtrosMuro) {
      final k = CacheLocal.claveDe('/m/feed', {'filter': f});
      try {
        final g = await c.leer(k);
        if (!sigue(gen)) return;
        if (g is Map && g['items'] is List) {
          c.guardar(k, {...Map<String, dynamic>.from(g), 'items': corregir(g['items'] as List)});
        }
      } catch (_) {
        // Lo que no se pudo corregir se reemplaza en el siguiente refresco.
      }
    }
    if (!urgentes) return;
    final k = CacheLocal.claveDe('/m/prayers/urgent');
    try {
      final g = await c.leer(k);
      if (g is List && sigue(gen)) c.guardar(k, corregir(g));
    } catch (_) {
      // Igual que arriba.
    }
  }

  void _avisar(String texto, {String? accion, VoidCallback? alAccion}) {
    final m = Sincronia.avisos.currentState;
    if (m == null) return;
    m
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(texto),
          action: accion != null && alAccion != null ? SnackBarAction(label: accion, onPressed: alAccion) : null,
        ),
      );
  }

  /* ───────────── Publicar ───────────── */

  /// Cierra la pantalla de publicar al instante: la publicación aparece
  /// arriba del muro como "Publicando…" (con sus fotos del teléfono) y se
  /// confirma por detrás. Si el servidor no la acepta, se quita y el aviso
  /// ofrece [revisar] con todo lo escrito.
  Future<bool> publicar(BorradorPublicacion b, {required void Function(BorradorPublicacion) revisar}) {
    _verificarCuenta();
    final g = _generacion;
    _borradorFallido = null;
    final prov = Publicacion(
      id: b.id,
      kind: b.oracion ? TipoPublicacion.prayer : TipoPublicacion.post,
      body: b.texto,
      visibility: b.visibilidad,
      media: [for (final f in b.fotos) f.path],
      urgent: false,
      urgentStatus: b.pideUrgente ? 'REQUESTED' : 'NONE',
      prayerCount: 0,
      amenCount: 0,
      commentCount: 0,
      updateCount: 0,
      iPrayed: false,
      iAmen: false,
      mine: true,
      hidden: false,
      edited: false,
      createdAt: DateTime.now(),
      author: autorYo(),
    );
    return optimista<Publicacion>(
      aplicar: () {
        if (!sigue(g)) return;
        _creando.removeWhere((c) => c.provisional.id == b.id);
        _creando.insert(0, _Creacion(prov, borrador: b));
        _progreso.remove(b.id);
        _nuevas++;
        notifyListeners();
      },
      tarea: () => soloSiSigue(
        g,
        () => Locator.m.create(
          oracion: b.oracion,
          body: b.texto,
          visibilidad: b.visibilidad,
          pedirUrgente: b.pideUrgente,
          fotos: b.fotos,
          id: b.id,
          onProgress: b.fotos.isEmpty
              ? null
              : (a, t) {
                  if (t <= 0 || !sigue(g) || !provisional(b.id)) return;
                  // Se repinta solo cuando cambia el porcentaje que se ve.
                  final antes = ((_progreso[b.id] ?? -1) * 100).round();
                  _progreso[b.id] = a / t;
                  if ((a / t * 100).round() != antes) notifyListeners();
                },
        ),
      ),
      confirmar: (p) {
        // Se cerró la sesión mientras subía: no es de quien esté ahora.
        if (!sigue(g)) return;
        _creando.removeWhere((c) => c.provisional.id == b.id);
        _progreso.remove(b.id);
        // Las fotos ya están en el teléfono: se siguen mostrando de ahí para
        // que no parpadeen ni gasten datos al cambiar a las de la nube.
        if (b.fotos.isNotEmpty && p.media.length == b.fotos.length) {
          _fotosLocales[p.id] = [for (final f in b.fotos) f.path];
        }
        _recientes.removeWhere((x) => x.id == p.id || x.id == b.id);
        _recientes.insert(0, p);
        _poner(p);
        notifyListeners();
        _pedirRefresco();
        if (b.pideUrgente) _avisar('Publicada. El pastor revisará si la marca como urgente.');
      },
      revertir: (_) {
        // El borrador era de la cuenta que cerró sesión: no se le ofrece a
        // quien entre después.
        if (!sigue(g)) return;
        _creando.removeWhere((c) => c.provisional.id == b.id);
        _progreso.remove(b.id);
        _borradorFallido = b;
        notifyListeners();
        // Si el envío sí alcanzó a llegar, el refresco la trae (mismo id).
        _pedirRefresco();
      },
      queFallo: 'No se publicó',
      accion: 'Revisar',
      alAccion: () {
        if (sigue(g)) revisar(b);
      },
    );
  }

  /// "Actualización de:" en una petición propia: aparece de una vez en el
  /// detalle y arriba del muro.
  Future<bool> publicarActualizacion(
    Publicacion padre,
    String texto, {
    String? id,
    required void Function(String texto, String id) revisar,
  }) {
    _verificarCuenta();
    final g = _generacion;
    final uid = id ?? nuevoId();
    final prov = Publicacion(
      id: uid,
      kind: TipoPublicacion.update,
      parentId: padre.id,
      parentSummary: resumenMotivo(padre.body),
      body: texto,
      visibility: padre.visibility,
      media: const [],
      urgent: false,
      prayerCount: 0,
      amenCount: 0,
      commentCount: 0,
      updateCount: 0,
      iPrayed: false,
      iAmen: false,
      mine: true,
      hidden: false,
      edited: false,
      createdAt: DateTime.now(),
      author: autorYo(),
    );
    return optimista<Publicacion>(
      aplicar: () {
        if (!sigue(g)) return;
        _creando.removeWhere((c) => c.provisional.id == uid);
        _creando.insert(0, _Creacion(prov, padreId: padre.id));
        final actual = _registrar(padre);
        ocupar(padre.id);
        _poner(actual.copiar(updateCount: actual.updateCount + 1));
        notifyListeners();
      },
      tarea: () => soloSiSigue(g, () => Locator.m.addUpdate(padre.id, texto, id: uid)),
      confirmar: (u) {
        if (!sigue(g)) return;
        _creando.removeWhere((c) => c.provisional.id == uid);
        soltar(padre.id);
        _recientes.removeWhere((x) => x.id == u.id || x.id == uid);
        _recientes.insert(0, u);
        _poner(u);
        notifyListeners();
        _pedirRefresco();
        _avisar('Actualización publicada. Les avisamos a quienes oraban.');
      },
      revertir: (_) {
        if (!sigue(g)) return;
        _creando.removeWhere((c) => c.provisional.id == uid);
        soltar(padre.id);
        final actual = _porId[padre.id];
        if (actual != null) _poner(actual.copiar(updateCount: math.max(0, actual.updateCount - 1)));
        notifyListeners();
      },
      queFallo: 'No se publicó la actualización',
      accion: 'Revisar',
      alAccion: () {
        if (sigue(g)) revisar(texto, uid);
      },
    );
  }

  /* ───────────── Editar y borrar ───────────── */

  Future<bool> editar(Publicacion p, String texto, {required void Function(String texto) revisar}) {
    _verificarCuenta();
    final g = _generacion;
    final id = p.id;
    Publicacion? antes;
    return optimista<Publicacion>(
      aplicar: () {
        if (!sigue(g)) return;
        final actual = _registrar(p);
        antes = actual;
        _guardando.add(id);
        ocupar(id);
        _poner(actual.copiar(body: texto, edited: true));
        notifyListeners();
      },
      tarea: () => soloSiSigue(g, () => Locator.m.edit(id, texto)),
      confirmar: (r) {
        if (!sigue(g)) return;
        _guardando.remove(id);
        soltar(id);
        _poner(_conConteos(r, _porId[id]));
        notifyListeners();
        _pedirRefresco();
        unawaited(_corregirGuardado(cambiar: (j) {
          if (j['id'] == id) {
            j['body'] = r.body;
            j['edited'] = true;
          }
        }));
      },
      revertir: (_) {
        if (!sigue(g)) return;
        _guardando.remove(id);
        soltar(id);
        final a = antes;
        if (a != null) _poner(_conConteos(a.copiar(), _porId[id]));
        notifyListeners();
      },
      queFallo: 'No se guardó el cambio',
      accion: 'Revisar',
      alAccion: () {
        if (sigue(g)) revisar(texto);
      },
    );
  }

  /// La respuesta o la copia anterior, sin perder un "Orar" o "Amén" que se
  /// tocó mientras tanto.
  Publicacion _conConteos(Publicacion nueva, Publicacion? actual) {
    if (actual == null) return nueva;
    nueva
      ..prayerCount = actual.prayerCount
      ..amenCount = actual.amenCount
      ..iPrayed = actual.iPrayed
      ..iAmen = actual.iAmen
      ..commentCount = actual.commentCount;
    return nueva;
  }

  /// Se pliega enseguida; si el servidor no lo borra, vuelve a su sitio.
  Future<bool> borrar(Publicacion p, {VoidCallback? alConfirmar}) {
    _verificarCuenta();
    final g = _generacion;
    final id = p.id;
    return optimista<void>(
      aplicar: () {
        if (!sigue(g)) return;
        _registrar(p);
        _borrando.add(id);
        ocupar(id);
        notifyListeners();
      },
      tarea: () => soloSiSigue(g, () => Locator.m.remove(id)),
      confirmar: (_) {
        if (!sigue(g)) return;
        _borrando.remove(id);
        soltar(id);
        _borradas.add(id);
        _recientes.removeWhere((x) => x.id == id);
        final padre = p.parentId == null ? null : _porId[p.parentId];
        if (padre != null) _poner(padre.copiar(updateCount: math.max(0, padre.updateCount - 1)));
        notifyListeners();
        _pedirRefresco();
        unawaited(_corregirGuardado(quitar: (j) => j['id'] == id || j['parentId'] == id));
        alConfirmar?.call();
      },
      revertir: (_) {
        if (!sigue(g)) return;
        _borrando.remove(id);
        soltar(id);
        notifyListeners();
      },
      queFallo: 'No se borró la publicación',
    );
  }

  /* ───────────── Orar y Amén ───────────── */

  /// Responde al toque. Si se toca varias veces mientras el servidor
  /// contesta, al final se envía solo el último estado (el servidor acepta
  /// repetirlo). Al confirmar se ajusta a los números del servidor.
  void alternarOracion(Publicacion p) => _alternar(p, orar: true);

  void alternarAmen(Publicacion p) => _alternar(p, orar: false);

  void _alternar(Publicacion p, {required bool orar}) {
    _verificarCuenta();
    final actual = _registrar(p);
    final k = '${orar ? 'orar' : 'amen'}:${p.id}';
    final quiere = !(orar ? actual.iPrayed : actual.iAmen);
    Ajustes.I.tocar();
    _base[k] ??= orar ? (actual.iPrayed, actual.prayerCount) : (actual.iAmen, actual.amenCount);
    _ponerReaccion(p.id, orar: orar, on: quiere);
    if (_reaccionEnVuelo.contains(k)) {
      _deseado[k] = quiere;
      return;
    }
    _enviarReaccion(p, orar: orar, on: quiere);
  }

  void _ponerReaccion(String id, {required bool orar, required bool on}) {
    final x = _porId[id];
    if (x == null) return;
    if (orar && x.iPrayed != on) {
      x
        ..iPrayed = on
        ..prayerCount = math.max(0, x.prayerCount + (on ? 1 : -1));
    } else if (!orar && x.iAmen != on) {
      x
        ..iAmen = on
        ..amenCount = math.max(0, x.amenCount + (on ? 1 : -1));
    }
    _tocadaEn[id] = DateTime.now();
    notifyListeners();
  }

  void _enviarReaccion(Publicacion p, {required bool orar, required bool on}) {
    final g = _generacion;
    final k = '${orar ? 'orar' : 'amen'}:${p.id}';
    optimista<({int prayerCount, int amenCount, bool iPrayed, bool iAmen})>(
      vibrar: false,
      aplicar: () {
        if (!sigue(g)) return;
        final actual = _registrar(p);
        _base[k] ??= orar ? (actual.iPrayed, actual.prayerCount) : (actual.iAmen, actual.amenCount);
        _reaccionEnVuelo.add(k);
        ocupar(p.id);
        _ponerReaccion(p.id, orar: orar, on: on);
      },
      tarea: () => soloSiSigue(g, () => orar ? Locator.m.pray(p.id, on) : Locator.m.amen(p.id, on)),
      confirmar: (r) {
        if (!sigue(g)) return;
        _reaccionEnVuelo.remove(k);
        soltar(p.id);
        final servidor = orar ? r.iPrayed : r.iAmen;
        final d = _deseado.remove(k);
        if (d != null && d != servidor) {
          // Cambió de idea mientras tanto: se envía lo último.
          _base[k] = (servidor, orar ? r.prayerCount : r.amenCount);
          _enviarReaccion(p, orar: orar, on: d);
          return;
        }
        _base.remove(k);
        final x = _porId[p.id];
        if (x == null) return;
        if (orar) {
          x
            ..iPrayed = r.iPrayed
            ..prayerCount = r.prayerCount;
          // En una actualización se ora por la petición: también se ve allá.
          final padre = p.parentId == null ? null : _porId[p.parentId];
          if (padre != null) {
            padre
              ..iPrayed = r.iPrayed
              ..prayerCount = r.prayerCount;
            _tocadaEn[padre.id] = DateTime.now();
          }
        } else {
          x
            ..iAmen = r.iAmen
            ..amenCount = r.amenCount;
        }
        _tocadaEn[p.id] = DateTime.now();
        notifyListeners();
      },
      revertir: (_) {
        if (!sigue(g)) return;
        _reaccionEnVuelo.remove(k);
        _deseado.remove(k);
        soltar(p.id);
        final b = _base.remove(k);
        final x = _porId[p.id];
        if (b == null || x == null) return;
        if (orar) {
          x
            ..iPrayed = b.$1
            ..prayerCount = b.$2;
        } else {
          x
            ..iAmen = b.$1
            ..amenCount = b.$2;
        }
        notifyListeners();
      },
      queFallo: orar ? 'No se guardó que estás orando' : 'No se guardó tu amén',
    );
  }

  /// Comentarios: el número de la tarjeta cambia en todas partes a la vez.
  void sumarComentario(String postId, int delta) {
    _verificarCuenta();
    final p = _porId[postId];
    if (p == null) return;
    p.commentCount = math.max(0, p.commentCount + delta);
    _tocadaEn[postId] = DateTime.now();
    notifyListeners();
  }

  void marcarComentarioBorrado(String id) => _comentariosBorrados.add(id);

  /* ───────────── Bloquear y silenciar ───────────── */

  /// Bloquear oculta al instante todo lo de esa persona (muro, franja de
  /// urgentes, perfiles, comentarios). Si el servidor no lo acepta, vuelve.
  Future<bool> bloquear(
    String autorId, {
    required bool on,
    required String nombre,
    VoidCallback? alConfirmar,
    VoidCallback? alRevertir,
  }) {
    _verificarCuenta();
    final g = _generacion;
    _Marca? antes;
    var habia = false;
    return optimista<void>(
      aplicar: () {
        if (!sigue(g)) return;
        habia = _bloqueos.containsKey(autorId);
        antes = _bloqueos[autorId];
        _bloqueos[autorId] = _Marca(on);
        notifyListeners();
      },
      tarea: () => soloSiSigue(g, () => Locator.m.block(autorId, on)),
      confirmar: (_) {
        if (!sigue(g)) return;
        _bloqueos[autorId]?.confirmado = DateTime.now();
        notifyListeners();
        _pedirRefresco();
        if (on) unawaited(_corregirGuardado(quitar: (j) => (j['author'] as Map?)?['id'] == autorId));
        alConfirmar?.call();
      },
      revertir: (_) {
        if (!sigue(g)) return;
        if (habia) {
          _bloqueos[autorId] = antes!;
        } else {
          _bloqueos.remove(autorId);
        }
        notifyListeners();
        alRevertir?.call();
      },
      queFallo: on ? 'No se bloqueó a $nombre' : 'No se desbloqueó a $nombre',
    );
  }

  /// Silenciar en el muro: sus publicaciones dejan de salir en el muro y en
  /// la franja de urgentes, sin bloquearlo (su perfil se sigue viendo).
  Future<bool> silenciar(
    String autorId, {
    required bool on,
    required String nombre,
    VoidCallback? alConfirmar,
    VoidCallback? alRevertir,
  }) {
    _verificarCuenta();
    final g = _generacion;
    _Marca? antes;
    var habia = false;
    return optimista<void>(
      aplicar: () {
        if (!sigue(g)) return;
        habia = _silencios.containsKey(autorId);
        antes = _silencios[autorId];
        _silencios[autorId] = _Marca(on);
        notifyListeners();
      },
      tarea: () => soloSiSigue(g, () => Locator.m.mute(autorId, on)),
      confirmar: (_) {
        if (!sigue(g)) return;
        _silencios[autorId]?.confirmado = DateTime.now();
        notifyListeners();
        // Al dejar de silenciar, el muro vuelve a traer lo suyo.
        _pedirRefresco();
        if (on) unawaited(_corregirGuardado(quitar: (j) => (j['author'] as Map?)?['id'] == autorId));
        alConfirmar?.call();
      },
      revertir: (_) {
        if (!sigue(g)) return;
        if (habia) {
          _silencios[autorId] = antes!;
        } else {
          _silencios.remove(autorId);
        }
        notifyListeners();
        alRevertir?.call();
      },
      queFallo: on ? 'No se silenció a $nombre' : 'No se quitó el silencio a $nombre',
    );
  }

  /// Para otras pantallas que bloquean, desbloquean o quitan el silencio por
  /// su cuenta (Ajustes, el chat): el muro olvida lo que había decidido de
  /// esa persona en esta sesión y se refresca por detrás.
  void olvidarDecisiones(String autorId) {
    _verificarCuenta();
    final habia = _bloqueos.remove(autorId) != null;
    final habia2 = _silencios.remove(autorId) != null;
    if (habia || habia2) notifyListeners();
    _pedirRefresco();
  }

  /// Para pruebas: cuánto falta para el refresco pendiente.
  @visibleForTesting
  bool get refrescoPendiente => _refresco?.isActive ?? false;

  @override
  void dispose() {
    _refresco?.cancel();
    pideRefresco.dispose();
    super.dispose();
  }
}
