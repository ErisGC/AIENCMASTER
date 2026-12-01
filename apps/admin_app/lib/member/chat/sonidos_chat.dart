import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/ajustes/ajustes_app.dart';

/// Sonidos cortos y suaves del chat: al enviar un mensaje y al recibir uno
/// con esa conversación abierta. Respetan el ajuste "Sonidos del chat".
class SonidosChat {
  SonidosChat._();

  static const enviado = 'assets/sonidos/enviado.wav';
  static const recibido = 'assets/sonidos/recibido.wav';

  /// Cómo suena un archivo. Las pruebas lo cambian para no tocar el audio
  /// del sistema.
  @visibleForTesting
  static Future<void> Function(String asset) reproducir = _conJustAudio;

  static final Map<String, AudioPlayer> _reproductores = {};
  static final Map<String, DateTime> _ultimaVez = {};

  static void alEnviar() => _sonar(enviado);
  static void alRecibir() => _sonar(recibido);

  static void _sonar(String asset) {
    if (!Ajustes.I.sonidosChat) return;
    final ahora = DateTime.now();
    final antes = _ultimaVez[asset];
    // Varios mensajes juntos (por ejemplo, al reconectar) suenan una sola vez.
    if (antes != null && ahora.difference(antes) < const Duration(milliseconds: 600)) return;
    _ultimaVez[asset] = ahora;
    unawaited(Future.sync(() => reproducir(asset)).catchError((Object _) {}));
  }

  static Future<void> _conJustAudio(String asset) async {
    var p = _reproductores[asset];
    if (p == null) {
      // Sin pedir el foco de audio: el sonido no pausa la música que la
      // persona esté escuchando.
      p = AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
        androidApplyAudioAttributes: false,
      );
      _reproductores[asset] = p;
      try {
        await p.setAsset(asset);
        await p.setVolume(0.7);
      } catch (_) {
        _reproductores.remove(asset);
        unawaited(p.dispose());
        rethrow;
      }
    } else {
      await p.seek(Duration.zero);
    }
    await p.play();
  }

  /// Para pruebas: olvida cuándo sonó cada uno.
  @visibleForTesting
  static void reiniciar() => _ultimaVez.clear();
}
