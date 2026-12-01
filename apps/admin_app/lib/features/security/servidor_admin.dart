import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../core/router.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';

/// Piezas comunes de las pantallas de seguridad, soporte y hermanos del modo
/// administración: cómo explicar lo que respondió el servidor y cómo acompañar
/// las acciones que sí deben esperar su respuesta.

/// Palabras que delatan un mensaje del servidor en inglés (las validaciones de
/// NestJS salen así y no se le deben mostrar a un pastor).
final _ingles = RegExp(
  r'\b(the|must|should|be|is|are|invalid|request|origin|cannot|empty|forbidden|unauthorized|bad|not found|internal|server)\b',
  caseSensitive: false,
);
final _espanol = RegExp(r'[áéíóúñÁÉÍÓÚÑ¿¡]');

/// Lo que explicó el servidor (por ejemplo, "Ese usuario ya existe.") si vino
/// en español; si no, el motivo genérico de siempre.
String motivoServidor(Object e) {
  ApiException? api;
  if (e is ApiException) {
    api = e;
  } else if (e is DioException && e.error is ApiException) {
    api = e.error as ApiException;
  }
  final raw = api?.raw;
  if (raw is Map) {
    final m = raw['message'];
    if (m is String && m.trim().isNotEmpty) {
      final texto = m.trim();
      if (_espanol.hasMatch(texto) || !_ingles.hasMatch(texto)) return texto;
    }
  }
  return Sincronia.motivoDe(e);
}

/// Hace la petición y, si el servidor la rechaza con una explicación propia,
/// la deja en el error para que el aviso de abajo la muestre. Los errores de
/// red pasan tal cual: así `optimista` sabe que puede reintentar solo.
Future<T> conMotivo<T>(Future<T> Function() pedido) async {
  try {
    return await pedido();
  } on ApiException catch (e) {
    final m = motivoServidor(e);
    if (m == e.message) rethrow;
    throw ApiException(e.statusCode, m, raw: e.raw);
  }
}

/// Acción que debe esperar al servidor antes de mostrarse como hecha (cambios
/// de permisos, aprobaciones, secretos que se muestran una vez). Mientras
/// tanto gira el indicador de la esquina; nunca se repite sola. Si falla,
/// explica el motivo abajo y, si se da [reintentar], ofrece hacerlo a mano
/// (o la acción propia [accion], por ejemplo "Revisar").
///
/// Devuelve true si el servidor la aceptó.
Future<bool> esperarServidor({
  required Future<void> Function() tarea,
  required String queFallo,
  VoidCallback? reintentar,
  bool reintentarSoloSinRed = false,
  String? accion,
  VoidCallback? alAccion,
  void Function(Object error)? alFallar,
}) async {
  try {
    await Sincronia.I.seguir(conMotivo(tarea));
    return true;
  } catch (e) {
    alFallar?.call(e);
    final propia = accion != null && alAccion != null;
    final ofrecer = !propia &&
        reintentar != null &&
        (!reintentarSoloSinRed || Sincronia.esDeRed(e));
    Sincronia.I.avisarFallo(
      queFallo,
      e,
      accion: propia ? accion : (ofrecer ? 'Reintentar' : null),
      alAccion: propia ? alAccion : (ofrecer ? reintentar : null),
    );
    return false;
  }
}

/// Aviso breve de algo que el servidor ya confirmó. Va en los avisos de toda
/// la app, así se ve aunque la pantalla que lo pidió ya se haya cerrado.
void avisarListo(String texto) {
  final m = Sincronia.avisos.currentState;
  if (m == null) return;
  m
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(texto), duration: const Duration(seconds: 3)));
}

/// Tras un refresco fallido con datos ya en pantalla: los datos se quedan; si
/// fue la red, se devuelve true para mostrar el aviso discreto de sin
/// conexión, y cualquier otro error se explica abajo.
bool refrescoFallido(Object e, {bool avisar = true}) {
  if (Sincronia.esDeRed(e)) return true;
  if (avisar) Sincronia.I.avisarFallo('No se pudo actualizar', e);
  return false;
}

/// Un contexto con navegador para abrir algo cuando la pantalla que lo pidió
/// ya se cerró (por ejemplo, el enlace de una invitación que se creó mientras
/// la persona ya estaba en otra parte).
BuildContext? contextoRaiz() => navegadorRaiz.currentState?.overlay?.context;

/// Pregunta antes de una acción que no se deshace fácil.
Future<bool> confirmarAccion(
  BuildContext context, {
  required String titulo,
  required String texto,
  required String boton,
  bool peligro = true,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(titulo),
      content: Text(texto),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancelar'),
        ),
        TextButton(
          style: peligro ? TextButton.styleFrom(foregroundColor: GemPalette.danger) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(boton),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Rueda pequeña con un texto ("Quitando…", "Aprobando…") para lo que espera
/// al servidor dentro de una tarjeta. Con las animaciones apagadas queda
/// quieta pero visible.
class EtiquetaEnCurso extends StatelessWidget {
  const EtiquetaEnCurso(this.texto, {super.key, this.color});

  final String texto;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? GemPalette.textMuted;
    return Semantics(
      liveRegion: true,
      label: texto,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: c,
              value: animacionesActivas(context) ? null : 0.7,
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              texto,
              style: TextStyle(color: c, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Rueda del tamaño de un ícono, para botones que esperan al servidor.
class RuedaBoton extends StatelessWidget {
  const RuedaBoton({super.key, this.color, this.tamano = 16});

  final Color? color;
  final double tamano;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: tamano,
      height: tamano,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: color,
        value: animacionesActivas(context) ? null : 0.7,
      ),
    );
  }
}
