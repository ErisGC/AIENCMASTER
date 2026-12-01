import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';

import '../../core/api/api_client.dart';
import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/sync/sincronia.dart';

/// Lista del panel que vive más que la pantalla que la muestra.
///
/// Lo que se ve es lo último que se supo (memoria del teléfono o servidor)
/// con los cambios que todavía se están guardando encima: elementos nuevos
/// provisionales, ediciones aplicadas por adelantado y borrados que se
/// pliegan. Así una pantalla puede cerrarse (un formulario que se cerró al
/// tocar Guardar) y el resultado igual llega a la lista, y al volver a abrirla
/// se ve lo pendiente en lugar de lo viejo.
class ListaViva<T> extends ChangeNotifier {
  ListaViva({
    required this.idDe,
    required this.traer,
    this.nuevosAlFinal = false,
    this.claveCache,
    this.aJson,
  });

  /// Identificador estable de cada elemento.
  final String Function(T) idDe;

  /// Pide la lista al servidor; [enCache] recibe antes lo guardado en el
  /// teléfono (ver `ApiClient.getList`).
  final Future<List<T>> Function(void Function(List<T>) enCache) traer;

  /// Dónde aparecen los elementos nuevos: arriba (lo más reciente primero,
  /// como anuncios y estudios) o al final (representantes, por orden de
  /// llegada).
  final bool nuevosAlFinal;

  /// Clave de esta lista en la memoria del teléfono. Tras un cambio
  /// confirmado se reescribe ahí, para que al abrir la app de nuevo no
  /// reaparezca lo borrado ni falte lo nuevo.
  final String? claveCache;
  final Map<String, dynamic> Function(T)? aJson;

  List<T>? _base;
  final List<T> _nuevos = [];
  final Map<String, List<(int, T Function(T))>> _parches = {};
  final Set<String> _borrando = {};

  /// Cambios confirmados que un refresco pedido antes todavía no conoce:
  /// id → (elemento, momento de la confirmación).
  final Map<String, (T, int)> _confirmados = {};
  final Map<String, int> _eliminados = {};

  /// Id del servidor → id provisional con el que se pintó: la tarjeta
  /// conserva su clave y no vuelve a animarse al confirmarse.
  final Map<String, String> _alias = {};

  /// Peticiones de un mismo elemento, en orden (ver [enFila]).
  final Map<String, Future<void>> _filas = {};

  /// Cuenta con la que se creó la lista (ver [_persistir]).
  final String? _cuenta = CacheLocal.admin.cuenta;

  int _reloj = 0;
  int _ops = 0;
  bool _cargando = false;
  Object? _error;
  Future<void>? _carga;
  bool _repetir = false;

  bool get cargando => _cargando;

  /// Último error al traer la lista (null si la última vez salió bien).
  Object? get error => _error;

  /// ¿Ya hay algo que mostrar (de la memoria o del servidor)?
  bool get tieneDatos => _base != null;

  /// El último refresco falló por falta de red: lo que se ve es lo guardado.
  bool get sinConexion => _error != null && Sincronia.esDeRed(_error!);

  /// Lo que se ve ahora, con los cambios pendientes aplicados. Incluye los
  /// que se están borrando (se dibujan plegándose).
  List<T> get items {
    final base = (_base ?? const []).map(_conParches);
    return nuevosAlFinal ? [...base, ..._nuevos] : [..._nuevos, ...base];
  }

  /// Cuántos se ven sin contar los que se están borrando.
  int get visibles => items.where((x) => !_borrando.contains(idDe(x))).length;

  T _conParches(T x) {
    final ps = _parches[idDe(x)];
    if (ps == null || ps.isEmpty) return x;
    var r = x;
    for (final p in ps) {
      r = p.$2(r);
    }
    return r;
  }

  T? buscar(String id) {
    for (final x in items) {
      if (idDe(x) == id) return x;
    }
    return null;
  }

  /// ¿Es un elemento recién creado que el servidor aún no confirmó?
  bool esNuevo(String id) => _nuevos.any((x) => idDe(x) == id);

  /// ¿Tiene algo en curso? Mientras tanto no se ofrece editarlo ni borrarlo.
  bool pendiente(String id) =>
      esNuevo(id) ||
      (_parches[id]?.isNotEmpty ?? false) ||
      _borrando.contains(id);

  bool borrando(String id) => _borrando.contains(id);

  /// Clave para el widget de un elemento: la misma antes y después de
  /// confirmarse.
  String claveDe(String id) => _alias[id] ?? id;

  // ── Carga ──

  /// Trae la lista. Si ya hay una carga en curso, se suma a ella y al
  /// terminar se pide otra vez (lo que se confirmó mientras tanto llega).
  Future<void> cargar() {
    final enCurso = _carga;
    if (enCurso != null) {
      _repetir = true;
      return enCurso;
    }
    final f = _ciclo();
    _carga = f;
    return f;
  }

  /// Como [cargar], para tirar hacia abajo o reintentar: si falla con datos
  /// en pantalla por algo que no es la red, lo cuenta abajo (sin red basta el
  /// aviso de arriba de la lista).
  Future<void> refrescar() async {
    await cargar();
    final e = _error;
    if (e != null && tieneDatos && !Sincronia.esDeRed(e)) {
      Sincronia.I.avisarFallo('No se pudo actualizar la lista', e);
    }
  }

  Future<void> _ciclo() async {
    try {
      do {
        _repetir = false;
        await _cargarUnaVez();
      } while (_repetir);
    } finally {
      _carga = null;
    }
  }

  Future<void> _cargarUnaVez() async {
    // Se cede el turno antes de avisar: la carga suele pedirse desde
    // initState y otras pantallas escuchan esta misma lista.
    await Future<void>.value();
    final inicio = ++_reloj;
    _cargando = true;
    notifyListeners();
    try {
      final fresca = await traer((guardado) {
        // Lo que ya está en pantalla es más nuevo que lo del disco.
        if (_base != null) return;
        _base = _reconciliar(guardado, null);
        notifyListeners();
      });
      _base = _reconciliar(fresca, inicio);
      _error = null;
    } catch (e) {
      _error = e;
    } finally {
      _cargando = false;
      notifyListeners();
    }
  }

  /// Une lo que llegó con lo confirmado que esa respuesta puede no conocer.
  /// Con [inicio] null (memoria del teléfono) no se descarta nada.
  List<T> _reconciliar(List<T> llegada, int? inicio) {
    final l = List<T>.of(llegada);
    _confirmados.removeWhere((id, c) {
      if (inicio != null && c.$2 < inicio) return true;
      final i = l.indexWhere((x) => idDe(x) == id);
      if (i >= 0) {
        l[i] = c.$1;
      } else if (nuevosAlFinal) {
        l.add(c.$1);
      } else {
        l.insert(0, c.$1);
      }
      return false;
    });
    _eliminados.removeWhere((id, en) {
      if (inicio != null && en < inicio) return true;
      l.removeWhere((x) => idDe(x) == id);
      return false;
    });
    return l;
  }

  /// Marca de tiempo para una lectura de un solo elemento (ver [refrescarUno]).
  int marca() => ++_reloj;

  /// Un elemento leído aparte (por ejemplo, la ficha de una iglesia) pone al
  /// día la lista, salvo que algo se haya confirmado después de pedirlo.
  void refrescarUno(T x, {required int desde}) {
    final id = idDe(x);
    final c = _confirmados[id];
    if (c != null && c.$2 > desde) return;
    final b = _base;
    if (b == null) return;
    final i = b.indexWhere((y) => idDe(y) == id);
    if (i < 0) return;
    b[i] = x;
    notifyListeners();
  }

  // ── Cambios en curso ──

  /// Aplica un cambio a un elemento mientras se guarda. Devuelve la marca de
  /// la operación, para confirmarla o deshacerla después.
  int cambiar(String id, T Function(T) cambio) {
    final op = ++_ops;
    (_parches[id] ??= []).add((op, cambio));
    notifyListeners();
    return op;
  }

  void confirmarCambio(int op, String id, T servidor) {
    _quitarParche(op, id);
    final b = _base;
    if (b != null) {
      final i = b.indexWhere((x) => idDe(x) == id);
      if (i >= 0) b[i] = servidor;
    }
    _confirmados[id] = (servidor, ++_reloj);
    _persistir();
    notifyListeners();
  }

  /// El servidor no aceptó: el elemento vuelve a ser exactamente el de antes.
  void revertirCambio(int op, String id) {
    _quitarParche(op, id);
    notifyListeners();
  }

  void _quitarParche(int op, String id) {
    final ps = _parches[id];
    if (ps == null) return;
    ps.removeWhere((p) => p.$1 == op);
    if (ps.isEmpty) _parches.remove(id);
  }

  void agregar(T provisional) {
    if (nuevosAlFinal) {
      _nuevos.add(provisional);
    } else {
      _nuevos.insert(0, provisional);
    }
    notifyListeners();
  }

  void confirmarNuevo(String idProvisional, T servidor) {
    final i = _nuevos.indexWhere((x) => idDe(x) == idProvisional);
    if (i >= 0) _nuevos.removeAt(i);
    final id = idDe(servidor);
    _alias[id] = idProvisional;
    final b = _base ??= <T>[];
    if (!b.any((x) => idDe(x) == id)) {
      if (nuevosAlFinal) {
        b.add(servidor);
      } else {
        b.insert(0, servidor);
      }
    }
    _confirmados[id] = (servidor, ++_reloj);
    _persistir();
    notifyListeners();
  }

  void quitarNuevo(String idProvisional) {
    _nuevos.removeWhere((x) => idDe(x) == idProvisional);
    notifyListeners();
  }

  /// Empieza a borrar: el elemento se pliega pero sigue en su lugar hasta
  /// que el servidor confirme (si no, vuelve tal cual estaba).
  void borrar(String id) {
    _borrando.add(id);
    notifyListeners();
  }

  void confirmarBorrado(String id) {
    _borrando.remove(id);
    _base?.removeWhere((x) => idDe(x) == id);
    _confirmados.remove(id);
    _eliminados[id] = ++_reloj;
    _persistir();
    notifyListeners();
  }

  void revertirBorrado(String id) {
    _borrando.remove(id);
    notifyListeners();
  }

  /// Envía las peticiones de un mismo elemento una detrás de otra, para que
  /// el servidor las reciba en el orden en que la persona las hizo (por
  /// ejemplo, desactivar una iglesia y enseguida guardar su nombre).
  Future<R> enFila<R>(String id, Future<R> Function() pedido) {
    final previa = _filas[id] ?? Future<void>.value();
    final r = previa.then((_) => pedido());
    late final Future<void> fin;
    fin = r.then<void>((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_filas[id], fin)) _filas.remove(id);
    });
    _filas[id] = fin;
    return r;
  }

  void _persistir() {
    final clave = claveCache;
    final f = aJson;
    final b = _base;
    if (clave == null || f == null || b == null) return;
    // Si se cambió de cuenta mientras tanto, no se toca la memoria de la otra.
    if (CacheLocal.admin.cuenta != _cuenta) return;
    try {
      CacheLocal.admin.guardar(clave, b.map(f).toList());
    } catch (_) {
      // Si no se pudo guardar, el próximo refresco lo hará.
    }
  }
}

/// Listas por clave (una por iglesia, por ejemplo) que se olvidan al cambiar
/// de cuenta: nunca se muestra lo de otra persona.
class AlmacenPorCuenta<V> {
  AlmacenPorCuenta(this._crear);

  final V Function(String clave) _crear;
  final Map<String, V> _m = {};
  String? _cuenta;

  V de(String clave) {
    final c = Locator.authState.account?.id;
    if (c != _cuenta) {
      _m.clear();
      _cuenta = c;
    }
    return _m.putIfAbsent(clave, () => _crear(clave));
  }

  /// Para pruebas: empieza de cero.
  void olvidar() {
    _m.clear();
    _cuenta = null;
  }
}

int _provisionales = 0;

/// Id para un elemento que todavía no existe en el servidor.
String idProvisional() => 'local-${++_provisionales}';

/// Cómo se lee un archivo elegido para enviarlo. Las pruebas lo cambian para
/// no tocar el disco.
@visibleForTesting
Future<MultipartFile> Function(String ruta, String? nombre) lectorDeArchivos =
    (ruta, nombre) => MultipartFile.fromFile(ruta, filename: nombre);

Future<MultipartFile> archivoParaEnviar(String ruta, String? nombre) =>
    lectorDeArchivos(ruta, nombre);

/// ¿El servidor dice que eso ya no existe? Al borrar, cuenta como hecho: pasa
/// cuando un borrado anterior sí llegó aunque la respuesta se perdió.
bool yaNoExiste(Object e) {
  if (e is ApiException) return e.statusCode == 404;
  if (e is DioException) {
    final inner = e.error;
    if (inner is ApiException) return inner.statusCode == 404;
    return e.response?.statusCode == 404;
  }
  return false;
}

/// Navegador donde abrir de nuevo un formulario desde un aviso: el de la
/// pantalla que lo pidió si sigue vivo, o el primero de la app (el de más
/// arriba, `navegadorRaiz` en `router.dart`). Se busca en el árbol en vez de
/// importar el router: el router ya importa estas pantallas.
NavigatorState? navegadorPara(NavigatorState? preferido) {
  if (preferido != null && preferido.mounted) return preferido;
  NavigatorState? hallado;
  void visitar(Element e) {
    if (hallado != null) return;
    if (e is StatefulElement && e.state is NavigatorState) {
      hallado = e.state as NavigatorState;
      return;
    }
    e.visitChildElements(visitar);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visitar);
  return hallado;
}

/// Pausa corta tras enviar un formulario que se vacía al instante.
///
/// En un teléfono lento es común tocar dos veces el botón: el segundo toque
/// llega con los campos ya vacíos y mostraría un error de validación falso
/// justo cuando lo enviado se está guardando. Ese toque se ignora durante un
/// instante; el formulario no queda bloqueado mientras responde el servidor.
class PausaTrasEnviar {
  PausaTrasEnviar([this.duracion = const Duration(milliseconds: 600)]);

  final Duration duracion;
  Timer? _reloj;

  /// ¿Acaba de enviarse algo?
  bool get activa => _reloj?.isActive ?? false;

  void empezar() {
    _reloj?.cancel();
    _reloj = Timer(duracion, () {});
  }

  /// Al cerrar la pantalla, para no dejar el temporizador vivo.
  void soltar() => _reloj?.cancel();
}

/// Título corto para los avisos.
String recortar(String s, [int max = 40]) {
  final t = s.trim();
  return t.length <= max ? t : '${t.substring(0, max - 1).trimRight()}…';
}
