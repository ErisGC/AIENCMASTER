import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../core/models/domain.dart';
import '../../core/router.dart';
import '../../core/state/auth_state.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../member/member_session.dart';
import 'new_report_screen.dart';

/// Archivo elegido para un informe: dónde está en el teléfono, su nombre y
/// cuánto pesa.
typedef ArchivoInforme = ({String path, String name, int size});

/// Lo que se escribió en el formulario de un informe nuevo.
///
/// Viaja con el informe mientras se guarda: si el servidor lo rechaza,
/// "Revisar" vuelve a abrir el formulario con todo esto puesto, incluidos los
/// archivos, para que no se pierda nada de lo escrito.
class BorradorInforme {
  BorradorInforme({
    required this.tipo,
    required this.iglesiaId,
    this.iglesiaNombre,
    required this.titulo,
    this.notas = '',
    required this.desde,
    required this.hasta,
    this.soloDocumento = false,
    this.datos = const {},
    this.campos = const {},
    this.archivos = const [],
  });

  final ReportType tipo;
  final String iglesiaId;
  final String? iglesiaNombre;
  final String titulo;
  final String notas;
  final DateTime desde;
  final DateTime hasta;
  final bool soloDocumento;

  /// Lo que se envía al servidor en `data`.
  final Map<String, dynamic> datos;

  /// Cada campo del tipo tal como se escribió (texto, opción o fecha), para
  /// devolverlo al formulario sin reinterpretarlo.
  final Map<String, Object?> campos;

  final List<ArchivoInforme> archivos;

  /// Fecha elegida leída como medianoche UTC: así la leen los encabezados por
  /// mes y el servidor la guarda igual.
  static DateTime _diaUtc(DateTime d) => DateTime.utc(d.year, d.month, d.day);

  /// Informe provisional para mostrar en la lista mientras se guarda.
  Report provisional(String idLocal) => Report(
    id: idLocal,
    churchId: iglesiaId,
    reportType: tipo,
    title: titulo,
    notes: notas,
    periodStart: _diaUtc(desde),
    periodEnd: _diaUtc(hasta),
    data: soloDocumento ? const {'documentOnly': true} : datos,
    createdByDisplayName: _miNombre(),
    createdAt: DateTime.now(),
    churchName: iglesiaNombre,
  );

  static String _miNombre() {
    try {
      return Locator.authState.account?.displayName ?? '';
    } catch (_) {
      return '';
    }
  }
}

/// Documento que todavía no está en el servidor: subiéndose o a la espera de
/// que la persona lo reintente.
class DocumentoEnCurso {
  DocumentoEnCurso(this.archivo);

  final ArchivoInforme archivo;
  bool subiendo = false;

  /// Por qué no se subió (null mientras no haya fallado).
  String? motivo;

  bool get fallo => !subiendo && motivo != null;
}

/// Un informe creado desde este teléfono: primero provisional y, cuando el
/// servidor lo confirma, el de verdad con sus documentos subiendo por detrás.
class InformeEnCurso {
  InformeEnCurso._({
    required this.idLocal,
    required this.borrador,
    required this.documentos,
  }) : provisional = borrador.provisional(idLocal);

  final String idLocal;
  final BorradorInforme borrador;
  final Report provisional;

  /// Documentos que faltan por subir (los subidos pasan al informe).
  final List<DocumentoEnCurso> documentos;

  /// El informe como lo devolvió el servidor (null mientras se guarda).
  Report? creado;

  /// Momento (en la secuencia del almacén) en que quedó confirmado.
  int marca = 0;

  bool get creando => creado == null;
  Report get vista => creado ?? provisional;

  /// Los documentos se suben uno tras otro, para no saturar los datos móviles.
  Future<void> _cola = Future.value();
}

/// Movimiento que todavía no reflejan unos datos traídos del servidor: un
/// informe que suma (creado o creándose) o que resta (eliminado o
/// eliminándose). Lo usan las métricas para cambiar al instante.
typedef MovimientoInforme = ({Report informe, int signo});

/// Informes que se están creando, documentos que se están subiendo y lo que se
/// acaba de eliminar desde este teléfono.
///
/// Vive aparte de las pantallas porque el formulario se cierra al tocar
/// Guardar y la hoja de detalle puede cerrarse antes de que el servidor
/// responda: lo que está en curso tiene que seguir su camino y avisar a la
/// lista y a las métricas, estén abiertas o no.
///
/// Para que reabrir una pantalla (que pinta primero lo guardado en el
/// teléfono) no haga reaparecer lo borrado ni desaparecer lo nuevo, cada
/// cambio confirmado lleva una marca de una secuencia; cada pantalla anota la
/// marca con la que pidió sus datos y solo suma lo que vino después.
class InformesEnCurso extends ChangeNotifier {
  InformesEnCurso();

  /// Instancia de la app. Las pruebas pueden poner una propia.
  static InformesEnCurso I = InformesEnCurso();

  /// Sube un archivo a un informe ya creado. Las pruebas lo cambian para no
  /// leer archivos del disco.
  static Future<List<ReportDocument>> Function(
    String informeId,
    ArchivoInforme archivo,
  )
  subirArchivo = (id, a) =>
      Locator.reports.uploadDocuments(id, [(path: a.path, name: a.name)]);

  /// Vuelve a abrir el formulario con lo que se había escrito ("Revisar").
  /// La pantalla que lo pidió puede no existir ya, así que va sobre el
  /// navegador de toda la app. Solo se llama cuando es seguro abrirlo (ver
  /// [_revisar]).
  static void Function(BorradorInforme borrador) abrirEditor = (b) {
    navegadorRaiz.currentState?.push(
      MaterialPageRoute<bool>(builder: (_) => NewReportScreen(borrador: b)),
    );
  };

  String? _cuenta;

  /// Borrador que espera a que se pueda abrir el formulario (ver [_revisar]).
  ({BorradorInforme borrador, String cuenta})? _porRevisar;

  /// Cambia cada vez que se pide revisar otra cosa o se descarta la espera:
  /// una apertura programada con un turno viejo ya no vale.
  int _turnoRevisar = 0;
  bool _escuchandoSesion = false;
  int _marca = 0;
  int _locales = 0;
  final List<InformeEnCurso> _creaciones = [];
  final Map<String, Report> _borrandoInformes = {};
  final Map<String, ({Report informe, int marca})> _quitados = {};
  final Set<String> _borrandoDocs = {};
  final Map<String, int> _docsQuitados = {};
  final Map<String, List<({ReportDocument doc, int marca})>> _subidos = {};
  final Map<String, int> _cargas = {};

  /// Todo lo de aquí es de una cuenta: si cambia (otra sesión), se olvida.
  void _alDia() {
    String? id;
    try {
      id = Locator.authState.account?.id;
    } catch (_) {
      id = null;
    }
    if (id == _cuenta) return;
    _cuenta = id;
    _limpiar();
  }

  void _limpiar() {
    _creaciones.clear();
    _borrandoInformes.clear();
    _quitados.clear();
    _borrandoDocs.clear();
    _docsQuitados.clear();
    _subidos.clear();
    _cargas.clear();
  }

  void _avisar() => notifyListeners();

  /// Punto actual de la secuencia de cambios.
  int get marca {
    _alDia();
    return _marca;
  }

  /// Marca con la que se trajeron (en esta sesión) los datos guardados bajo
  /// [clave]; -1 si son de antes de abrir la app.
  int marcaDeCarga(String clave) {
    _alDia();
    return _cargas[clave] ?? -1;
  }

  /// Anota que los datos de [clave] se pidieron con [marca] y quedaron
  /// guardados en el teléfono.
  void anotarCarga(String clave, int marca) {
    _alDia();
    _cargas[clave] = marca;
  }

  List<InformeEnCurso> get creaciones {
    _alDia();
    return List.unmodifiable(_creaciones);
  }

  InformeEnCurso? porIdLocal(String idLocal) {
    _alDia();
    for (final c in _creaciones) {
      if (c.idLocal == idLocal) return c;
    }
    return null;
  }

  /// La creación (ya confirmada) de un informe del servidor, si salió de
  /// este teléfono en esta sesión.
  InformeEnCurso? porInforme(String informeId) {
    _alDia();
    for (final c in _creaciones) {
      if (c.creado?.id == informeId) return c;
    }
    return null;
  }

  bool informeQuitado(String id) {
    _alDia();
    return _quitados.containsKey(id);
  }

  bool informeBorrando(String id) {
    _alDia();
    return _borrandoInformes.containsKey(id);
  }

  bool docQuitado(String id) {
    _alDia();
    return _docsQuitados.containsKey(id);
  }

  bool docBorrando(String id) {
    _alDia();
    return _borrandoDocs.contains(id);
  }

  /// Documentos de un informe tal como deben verse: sin los quitados y con
  /// los que se subieron después de [marca]. Marca los que se están quitando.
  List<({ReportDocument doc, bool borrando})> documentosDe(
    Report r,
    int marca,
  ) {
    _alDia();
    final out = <({ReportDocument doc, bool borrando})>[];
    final ids = <String>{};
    for (final d in r.documents) {
      if (_docsQuitados.containsKey(d.id) || !ids.add(d.id)) continue;
      out.add((doc: d, borrando: _borrandoDocs.contains(d.id)));
    }
    for (final s
        in _subidos[r.id] ?? const <({ReportDocument doc, int marca})>[]) {
      if (s.marca <= marca || _docsQuitados.containsKey(s.doc.id)) continue;
      if (!ids.add(s.doc.id)) continue;
      out.add((doc: s.doc, borrando: _borrandoDocs.contains(s.doc.id)));
    }
    return out;
  }

  /// Documentos que faltan por subir de un informe (por su id del servidor o
  /// el provisional).
  List<DocumentoEnCurso> pendientesDe(String id) {
    _alDia();
    for (final c in _creaciones) {
      if (c.idLocal == id || c.creado?.id == id) {
        return List.unmodifiable(c.documentos);
      }
    }
    return const [];
  }

  /// Lo que las métricas traídas con [marca] todavía no incluyen.
  List<MovimientoInforme> movimientos(int marca) {
    _alDia();
    return [
      for (final c in _creaciones)
        if (c.creando || c.marca > marca) (informe: c.vista, signo: 1),
      for (final r in _borrandoInformes.values) (informe: r, signo: -1),
      for (final q in _quitados.values)
        if (q.marca > marca) (informe: q.informe, signo: -1),
    ];
  }

  /// ¿El rechazo pudo llegar después de guardar? Un tiempo agotado o un
  /// error del servidor no aseguran que no se haya creado.
  static bool _ambiguo(Object e) {
    if (Sincronia.noLlego(e)) return false;
    if (e is ApiException) return e.statusCode == 0 || e.statusCode >= 500;
    return true;
  }

  /// ¿Se puede abrir el formulario de [cuenta] ahora? Solo en el modo
  /// administración, con la sesión de esa cuenta abierta y sin la pantalla de
  /// bloqueo encima.
  static bool _puedeAbrirEditor(String cuenta) {
    try {
      final a = Locator.authState;
      return Locator.modo.mode == AppMode.admin &&
          a.phase == AuthPhase.authenticated &&
          !a.lockedInPlace &&
          a.account?.id == cuenta;
    } catch (_) {
      return false;
    }
  }

  /// "Revisar": reabre el formulario con lo escrito.
  ///
  /// El aviso es de toda la app y sigue a la vista sobre la pantalla de
  /// bloqueo o la de contraseña, donde cualquiera que tenga el teléfono puede
  /// tocarlo. Abrir el formulario ahí lo pondría encima del bloqueo, con el
  /// borrador y la sesión del administrador a la mano. Por eso, si la app está
  /// bloqueada (o en el modo hermano), el borrador espera y se abre cuando esa
  /// misma cuenta vuelve a entrar. Si entra otra cuenta o se cierra la sesión,
  /// se olvida: lo escrito no es suyo.
  void _revisar(BorradorInforme b, String? cuenta) {
    if (cuenta == null) return;
    _turnoRevisar++;
    if (_puedeAbrirEditor(cuenta)) {
      _porRevisar = null;
      _dejarDeEsperarSesion();
      abrirEditor(b);
      return;
    }
    _porRevisar = (borrador: b, cuenta: cuenta);
    if (!_escuchandoSesion) {
      _escuchandoSesion = true;
      Locator.authState.addListener(_alCambiarSesion);
      Locator.modo.addListener(_alCambiarSesion);
    }
    // Si ya es de otra cuenta o no hay sesión, no hay nada que esperar.
    _alCambiarSesion();
  }

  void _dejarDeEsperarSesion() {
    if (!_escuchandoSesion) return;
    _escuchandoSesion = false;
    try {
      Locator.authState.removeListener(_alCambiarSesion);
      Locator.modo.removeListener(_alCambiarSesion);
    } catch (_) {
      // Sin sesión iniciada no hay nada que quitar.
    }
  }

  void _alCambiarSesion() {
    final p = _porRevisar;
    if (p == null) return _dejarDeEsperarSesion();
    final a = Locator.authState;
    final otra = a.account != null && a.account!.id != p.cuenta;
    if (a.phase == AuthPhase.signedOut || otra) {
      _porRevisar = null;
      _turnoRevisar++;
      _dejarDeEsperarSesion();
      return;
    }
    if (!_puedeAbrirEditor(p.cuenta)) return;
    _dejarDeEsperarSesion();
    unawaited(_abrirTrasDesbloqueo(_turnoRevisar));
  }

  /// Deja pasar el cuadro en que se quita la pantalla de bloqueo (o el router
  /// lleva de la contraseña al panel) antes de abrir el formulario encima.
  Future<void> _abrirTrasDesbloqueo(int turno) async {
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final p = _porRevisar;
    if (p == null || turno != _turnoRevisar) return;
    // Se volvió a bloquear en ese instante: sigue esperando.
    _revisar(p.borrador, p.cuenta);
  }

  /// Crea un informe: aparece en la lista enseguida y se confirma por detrás.
  /// Los documentos se suben uno a uno cuando el informe ya existe.
  Future<bool> crear(BorradorInforme b) {
    _alDia();
    final cuenta = _cuenta;
    final e = InformeEnCurso._(
      idLocal: 'tmp-${++_locales}',
      borrador: b,
      documentos: [for (final a in b.archivos) DocumentoEnCurso(a)],
    );
    return Sincronia.I.optimista<Report>(
      aplicar: () {
        if (!_creaciones.contains(e)) _creaciones.insert(0, e);
        _avisar();
      },
      tarea: () => Locator.reports.create(
        churchId: b.iglesiaId,
        type: b.tipo,
        title: b.titulo,
        notes: b.notas.isNotEmpty ? b.notas : null,
        periodStart: b.desde,
        periodEnd: b.hasta,
        data: b.soloDocumento ? {'documentOnly': true} : b.datos,
      ),
      confirmar: (r) {
        e.creado = r;
        e.marca = ++_marca;
        _avisar();
        // Métricas e Informes se ponen al día por detrás.
        Locator.reports.cambios.value++;
        for (final d in e.documentos) {
          _encolar(e, d);
        }
      },
      revertir: (err) {
        _creaciones.remove(e);
        _avisar();
        // Si no se sabe si alcanzó a guardarse, la lista se refresca: si quedó
        // creado aparece en vez de perderse (o de guardarlo dos veces). Las
        // pantallas refrescan en silencio, así que el aviso con "Revisar" no
        // queda tapado por el de un refresco que también falle.
        if (_ambiguo(err)) Locator.reports.cambios.value++;
      },
      queFallo: 'No se guardó el informe «${b.titulo}»',
      accion: 'Revisar',
      alAccion: () => _revisar(b, cuenta),
    );
  }

  void _encolar(InformeEnCurso e, DocumentoEnCurso d) {
    d.subiendo = true;
    e._cola = e._cola.then((_) => _subir(e, d)).catchError((_) => false);
  }

  /// ¿Ya quedó arriba algún documento de este informe?
  bool _tieneDocumento(Report informe) =>
      informe.documents.isNotEmpty || (_subidos[informe.id]?.isNotEmpty ?? false);

  Future<bool> _subir(InformeEnCurso e, DocumentoEnCurso d) {
    final informe = e.creado;
    if (informe == null ||
        !e.documentos.contains(d) ||
        _borrandoInformes.containsKey(informe.id) ||
        _quitados.containsKey(informe.id)) {
      return Future.value(false);
    }
    final cuenta = _cuenta;
    // Entregado solo como documento y todavía sin ninguno arriba: si este no
    // sube, el informe quedaría vacío en el servidor y parecería entregado
    // sin nada adentro. En ese caso se retira y "Revisar" trae lo escrito con
    // los archivos, como cuando el formulario esperaba al servidor. Los
    // documentos de un informe suben de a uno, así que mientras ninguno haya
    // subido no hay otro en camino que pueda cambiar esto.
    final decisivo = e.borrador.soloDocumento && !_tieneDocumento(informe);
    return Sincronia.I.optimista<List<ReportDocument>>(
      aplicar: () {
        d.subiendo = true;
        d.motivo = null;
        _avisar();
      },
      tarea: () => subirArchivo(informe.id, d.archivo),
      confirmar: (docs) {
        e.documentos.remove(d);
        final lista = _subidos.putIfAbsent(informe.id, () => []);
        for (final doc in docs) {
          lista.add((doc: doc, marca: ++_marca));
        }
        _avisar();
      },
      revertir: (err) {
        // El informe ya existe: el documento queda a la espera, sin rehacer
        // el informe.
        d.subiendo = false;
        d.motivo = Sincronia.motivoDe(err);
        _alDia();
        if (decisivo && _creaciones.contains(e) && !_tieneDocumento(informe)) {
          _retirarVacio(e, informe, d.motivo!);
        }
        _avisar();
      },
      queFallo: decisivo
          ? 'No se guardó el informe «${e.borrador.titulo}» porque '
                '«${d.archivo.name}» no se pudo subir'
          : 'No se subió «${d.archivo.name}»',
      accion: decisivo ? 'Revisar' : 'Reintentar',
      alAccion: decisivo
          ? () => _revisar(e.borrador, cuenta)
          : () => reintentarDocumento(e, d),
      vibrar: false,
    );
  }

  /// Retira del servidor un informe entregado como documento que se quedó
  /// sin ninguno: se pliega enseguida, como al eliminarlo, y los documentos
  /// que esperaban turno ya no se suben.
  ///
  /// No muestra un aviso propio (taparía el de "Revisar"). Si el servidor no
  /// deja borrarlo, el informe vuelve a verse como está allá, con sus
  /// documentos sin subir para reintentar o descartar desde el detalle.
  void _retirarVacio(InformeEnCurso e, Report informe, String motivo) {
    final pendientes = List.of(e.documentos);
    e.documentos.clear();
    _borrandoInformes[informe.id] = informe;
    final borrado = Sincronia.I.seguir(
      _borrarVacio(informe.id),
      silencioso: true,
    );
    unawaited(borrado.then((ok) {
      // Mientras tanto se entró con otra cuenta: lo de aquí ya no es suyo.
      _alDia();
      if (!_creaciones.contains(e)) return;
      _borrandoInformes.remove(informe.id);
      if (ok) {
        _quitados[informe.id] = (informe: informe, marca: ++_marca);
      } else {
        for (final p in pendientes) {
          // Los que esperaban turno no llegaron a intentarse: quedan a la
          // espera con el motivo del que falló.
          p.subiendo = false;
          p.motivo ??= motivo;
          e.documentos.add(p);
        }
      }
      _avisar();
      Locator.reports.cambios.value++;
    }));
  }

  /// Borra un informe sin aviso. Repite solo cuando la petición no llegó al
  /// servidor; que ya no exista también vale.
  Future<bool> _borrarVacio(String id) async {
    for (var intento = 0; ; intento++) {
      try {
        await Locator.reports.delete(id);
        return true;
      } catch (err) {
        if (err is ApiException && err.statusCode == 404) return true;
        if (Sincronia.noLlego(err) &&
            intento < Sincronia.reintentosRed.length) {
          await Future<void>.delayed(Sincronia.reintentosRed[intento]);
          continue;
        }
        return false;
      }
    }
  }

  /// Vuelve a subir un documento que falló.
  Future<bool> reintentarDocumento(InformeEnCurso e, DocumentoEnCurso d) {
    _alDia();
    if (d.subiendo || !e.documentos.contains(d)) return Future.value(false);
    return _subir(e, d);
  }

  /// Deja de intentar con un documento que falló. Devuelve true si el
  /// informe quedó vacío (entregado como documento y sin ninguno).
  bool descartarDocumento(InformeEnCurso e, DocumentoEnCurso d) {
    _alDia();
    if (d.subiendo) return false;
    e.documentos.remove(d);
    _avisar();
    final informe = e.creado;
    if (informe == null || !e.borrador.soloDocumento) return false;
    return e.documentos.isEmpty && documentosDe(informe, -1).isEmpty;
  }

  /// Quita un documento: desaparece enseguida y vuelve a su lugar si el
  /// servidor no lo permite.
  Future<bool> quitarDocumento(Report r, ReportDocument d) {
    _alDia();
    if (_borrandoDocs.contains(d.id) || _docsQuitados.containsKey(d.id)) {
      return Future.value(false);
    }
    return Sincronia.I.optimista<void>(
      aplicar: () {
        _borrandoDocs.add(d.id);
        _avisar();
      },
      tarea: () async {
        try {
          await Locator.reports.deleteDocument(r.id, d.id);
        } on ApiException catch (e) {
          // Ya no estaba: era lo que se quería.
          if (e.statusCode != 404) rethrow;
        }
      },
      confirmar: (_) {
        _borrandoDocs.remove(d.id);
        _docsQuitados[d.id] = ++_marca;
        _avisar();
      },
      revertir: (_) {
        _borrandoDocs.remove(d.id);
        _avisar();
      },
      queFallo: 'No se pudo quitar «${d.fileName}»',
    );
  }

  /// Elimina un informe (con sus documentos): se pliega enseguida y vuelve a
  /// su lugar si el servidor no lo permite.
  Future<bool> eliminarInforme(Report r) {
    _alDia();
    if (_borrandoInformes.containsKey(r.id) || _quitados.containsKey(r.id)) {
      return Future.value(false);
    }
    return Sincronia.I.optimista<void>(
      aplicar: () {
        _borrandoInformes[r.id] = r;
        _avisar();
      },
      tarea: () async {
        try {
          await Locator.reports.delete(r.id);
        } on ApiException catch (e) {
          if (e.statusCode != 404) rethrow;
        }
      },
      confirmar: (_) {
        _borrandoInformes.remove(r.id);
        _quitados[r.id] = (informe: r, marca: ++_marca);
        _avisar();
        Locator.reports.cambios.value++;
      },
      revertir: (_) {
        _borrandoInformes.remove(r.id);
        _avisar();
      },
      queFallo: 'No se pudo eliminar el informe «${r.title}»',
    );
  }

  /// Para pruebas: vuelve al estado inicial.
  @visibleForTesting
  void reiniciar() {
    _cuenta = null;
    _marca = 0;
    _locales = 0;
    _porRevisar = null;
    _turnoRevisar++;
    _dejarDeEsperarSesion();
    _limpiar();
    notifyListeners();
  }
}
