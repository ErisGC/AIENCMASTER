import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../member/member_api.dart';
import '../ajustes/ajustes_app.dart';
import '../api/api_client.dart';

/// Lo que se ve en la esquina mientras la app habla con el servidor.
enum FaseSincronia {
  /// Nada en curso: el indicador no se ve.
  quieta,

  /// Hay algo guardándose o actualizándose.
  trabajando,

  /// Todo quedó guardado: un chulito breve y desaparece.
  lista,

  /// Algo no se pudo guardar: una alerta breve (el aviso de abajo explica).
  fallo,
}

/// Trabajo que la app hace con el servidor mientras la pantalla ya muestra el
/// resultado.
///
/// La regla de la app es que ninguna acción deja a la persona esperando: el
/// cambio aparece enseguida ([optimista]), el servidor lo confirma por detrás
/// y, si lo rechaza, se deshace y se avisa con la opción de reintentar. Lo que
/// está en curso se cuenta aquí para el indicador de la esquina
/// (`IndicadorSincronia`). Los mensajes del chat no pasan por aquí: tienen sus
/// propios chulitos.
class Sincronia extends ChangeNotifier {
  Sincronia();

  /// Instancia de la app. Las pruebas pueden poner una propia.
  static Sincronia I = Sincronia();

  /// Avisos de toda la app. Los fallos se anuncian aunque la pantalla que
  /// lanzó la acción ya se haya cerrado (por ejemplo, un formulario que se
  /// cerró al tocar Guardar).
  static final GlobalKey<ScaffoldMessengerState> avisos =
      GlobalKey<ScaffoldMessengerState>();

  /// Esperas antes de reintentar solo cuando la petición no llegó al servidor
  /// (sin red o servidor inalcanzable). Así no se duplica nada.
  static List<Duration> reintentosRed = const [
    Duration(milliseconds: 1500),
    Duration(seconds: 4),
  ];

  /// Cuánto se ve el chulito o la alerta antes de desaparecer.
  static Duration destelloListo = const Duration(milliseconds: 700);
  static Duration destelloFallo = const Duration(milliseconds: 1800);

  int _enCurso = 0;
  bool _huboFallo = false;

  /// Algo de la tanda en curso sí quedó bien. Sin esto, una tanda en la que
  /// solo hubo fallos silenciosos (una contraseña equivocada, un refresco sin
  /// señal) terminaba con el chulito y "Guardado" en la esquina.
  bool _huboBien = false;
  FaseSincronia _fase = FaseSincronia.quieta;
  Timer? _apagar;
  bool _avisoPendiente = false;
  bool _desechada = false;

  int get enCurso => _enCurso;
  FaseSincronia get fase => _fase;
  bool get ocupada => _enCurso > 0;

  /// Avisa a la esquina. Si se llama mientras Flutter construye la pantalla
  /// (por ejemplo, un `seguir` desde el initState de una ruta que se abre),
  /// el aviso se deja para el final del cuadro: la esquina no desciende de
  /// esa ruta y reconstruirla en plena construcción es un error.
  void _avisar() {
    if (_desechada) return;
    if (_construyendo()) {
      if (_avisoPendiente) return;
      _avisoPendiente = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _avisoPendiente = false;
        if (!_desechada) notifyListeners();
      });
      return;
    }
    notifyListeners();
  }

  static bool _construyendo() {
    try {
      return SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks;
    } catch (_) {
      // Sin Flutter iniciado (pruebas de Dart puro): no hay nada construyéndose.
      return false;
    }
  }

  void _empezar() {
    _enCurso++;
    _apagar?.cancel();
    if (_fase != FaseSincronia.trabajando) {
      _fase = FaseSincronia.trabajando;
      _avisar();
    }
  }

  void _terminar({required bool bien, bool contarFallo = true}) {
    if (bien) _huboBien = true;
    if (!bien && contarFallo) _huboFallo = true;
    if (_enCurso > 0) _enCurso--;
    if (_enCurso > 0) return;
    _apagar?.cancel();
    final fase = _huboFallo
        ? FaseSincronia.fallo
        : (_huboBien ? FaseSincronia.lista : FaseSincronia.quieta);
    _huboFallo = false;
    _huboBien = false;
    _fase = fase;
    _avisar();
    // Solo fallos silenciosos: la esquina se apaga sin chulito ni alerta (la
    // pantalla ya explica lo que pasó).
    if (fase == FaseSincronia.quieta) return;
    _apagar = Timer(
      fase == FaseSincronia.fallo ? destelloFallo : destelloListo,
      () {
        if (_enCurso == 0 && _fase != FaseSincronia.quieta) {
          _fase = FaseSincronia.quieta;
          _avisar();
        }
      },
    );
  }

  /// Acompaña un trabajo con el indicador de la esquina. Sirve para refrescar
  /// una lista que ya se ve desde la memoria del teléfono: con [silencioso],
  /// un fallo (por ejemplo, sin señal) no enciende la alerta, porque la
  /// pantalla sigue mostrando lo último que se supo, y tampoco el chulito:
  /// la esquina se apaga sin decir "Guardado".
  ///
  /// [trabajo] debe fallar cuando el servidor rechaza: una respuesta cruda
  /// de dio con 4xx/5xx se contaría como éxito.
  Future<T> seguir<T>(Future<T> trabajo, {bool silencioso = false}) async {
    _empezar();
    var bien = false;
    try {
      final r = await trabajo;
      bien = true;
      return r;
    } finally {
      _terminar(bien: bien, contarFallo: !silencioso);
    }
  }

  /// Aplica un cambio en pantalla enseguida y lo confirma con el servidor.
  ///
  /// - [aplicar] cambia lo que se ve (se llama de inmediato).
  /// - [tarea] habla con el servidor.
  /// - [confirmar] recibe la respuesta para reemplazar lo provisional.
  /// - [revertir] deshace el cambio si el servidor no lo aceptó.
  /// - [queFallo] encabeza el aviso: "No se pudo guardar el anuncio".
  /// - [accion] y [alAccion] cambian el botón del aviso (por defecto,
  ///   "Reintentar", que repite todo desde [aplicar]). Útil para "Revisar",
  ///   que vuelve a abrir el formulario con lo escrito.
  ///
  /// Devuelve true si quedó guardado. Los callbacks deben tolerar que la
  /// pantalla ya no exista (revisar `mounted` o trabajar sobre un almacén).
  Future<bool> optimista<T>({
    VoidCallback? aplicar,
    required Future<T> Function() tarea,
    void Function(T resultado)? confirmar,
    void Function(Object error)? revertir,
    required String queFallo,
    String? accion,
    VoidCallback? alAccion,
    bool reintentable = true,
    bool vibrar = true,
  }) async {
    try {
      aplicar?.call();
    } catch (_) {
      // Un fallo al pintar no debe impedir que se guarde.
    }
    if (vibrar) Ajustes.I.tocar();
    _empezar();
    Object? error;
    late T resultado;
    var ok = false;
    for (var intento = 0; ; intento++) {
      try {
        resultado = await tarea();
        ok = true;
        break;
      } catch (e) {
        error = e;
        if (noLlego(e) && intento < reintentosRed.length) {
          await Future<void>.delayed(reintentosRed[intento]);
          continue;
        }
        break;
      }
    }
    if (ok) {
      try {
        confirmar?.call(resultado);
      } catch (_) {
        // La respuesta llegó; si no se pudo pintar, el próximo refresco lo hará.
      }
      _terminar(bien: true);
      return true;
    }
    final e = error ?? StateError('sin error');
    try {
      revertir?.call(e);
    } catch (_) {
      // Ver arriba.
    }
    _terminar(bien: false);
    avisarFallo(
      queFallo,
      e,
      accion: accion ?? (reintentable ? 'Reintentar' : null),
      alAccion: alAccion ??
          (reintentable
              ? () => optimista<T>(
                    aplicar: aplicar,
                    tarea: tarea,
                    confirmar: confirmar,
                    revertir: revertir,
                    queFallo: queFallo,
                    accion: accion,
                    alAccion: alAccion,
                    reintentable: reintentable,
                    vibrar: vibrar,
                  )
              : null),
    );
    return false;
  }

  /// Aviso abajo de la pantalla: qué falló y por qué, con un botón opcional.
  void avisarFallo(
    String queFallo,
    Object error, {
    String? accion,
    VoidCallback? alAccion,
  }) {
    final m = avisos.currentState;
    if (m == null) return;
    final motivo = motivoDe(error);
    final base = queFallo.trim().replaceAll(RegExp(r'[.\s]+$'), '');
    m
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$base. $motivo'),
          duration: const Duration(seconds: 6),
          action: accion != null && alAccion != null
              ? SnackBarAction(label: accion, onPressed: alAccion)
              : null,
        ),
      );
  }

  /// Explicación legible de un error, venga del modo que venga.
  static String motivoDe(Object e) {
    if (e is MemberApiException) return e.message;
    if (e is ApiException) return e.message;
    if (e is DioException) {
      final inner = e.error;
      if (inner is ApiException) return inner.message;
      if (inner is MemberApiException) return inner.message;
      return 'Sin conexión con el servidor. Revisa tu red.';
    }
    if (e is SocketException || e is TimeoutException) {
      return 'Sin conexión con el servidor. Revisa tu red.';
    }
    return 'Intenta de nuevo.';
  }

  /// ¿La petición se quedó sin llegar al servidor? Solo entonces es seguro
  /// repetirla sola: un tiempo agotado esperando la respuesta podría haber
  /// guardado ya, y repetirlo duplicaría.
  static bool noLlego(Object e) {
    if (e is MemberApiException) return e.sinLlegar;
    if (e is SocketException) return true;
    if (e is DioException) {
      return e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout;
    }
    return false;
  }

  /// ¿El error es de red (sin respuesta del servidor)?
  static bool esDeRed(Object e) {
    if (e is MemberApiException) return e.status == 0;
    if (e is ApiException) return e.statusCode == 0;
    if (e is DioException) return e.response == null;
    return e is SocketException || e is TimeoutException;
  }

  /// Para pruebas: vuelve al estado inicial.
  @visibleForTesting
  void reiniciar() {
    _apagar?.cancel();
    _enCurso = 0;
    _huboFallo = false;
    _huboBien = false;
    _avisoPendiente = false;
    _fase = FaseSincronia.quieta;
    _avisar();
  }

  @override
  void dispose() {
    _desechada = true;
    _apagar?.cancel();
    super.dispose();
  }
}

/// Atajo: `optimista(...)` sobre la instancia de la app.
Future<bool> optimista<T>({
  VoidCallback? aplicar,
  required Future<T> Function() tarea,
  void Function(T resultado)? confirmar,
  void Function(Object error)? revertir,
  required String queFallo,
  String? accion,
  VoidCallback? alAccion,
  bool reintentable = true,
  bool vibrar = true,
}) =>
    Sincronia.I.optimista<T>(
      aplicar: aplicar,
      tarea: tarea,
      confirmar: confirmar,
      revertir: revertir,
      queFallo: queFallo,
      accion: accion,
      alAccion: alAccion,
      reintentable: reintentable,
      vibrar: vibrar,
    );
