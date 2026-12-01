import 'package:flutter/material.dart';

import '../core/ajustes/ajustes_app.dart';
import '../core/theme/gem_palette.dart';

/// Fondos de las conversaciones (Ajustes > Chats). Lo usan la pantalla de
/// ajustes, para las muestras, y el chat, para pintar detrás de los mensajes.
///
/// Son degradados suaves y con poco contraste, para que las burbujas se sigan
/// leyendo igual de bien. "Liso" es el fondo normal de la app.

/// Colores de cada fondo: de arriba hacia abajo, en tema claro y oscuro.
const Map<String, ({List<Color> claro, List<Color> oscuro})> coloresFondoChat = {
  'cielo': (
    claro: [Color(0xFFE6F0FA), Color(0xFFF4F8FD)],
    oscuro: [Color(0xFF0F1D2E), Color(0xFF0A1420)],
  ),
  'olivo': (
    claro: [Color(0xFFEBF0E1), Color(0xFFF6F8F0)],
    oscuro: [Color(0xFF151C12), Color(0xFF0E130C)],
  ),
  'arena': (
    claro: [Color(0xFFF5ECDD), Color(0xFFFBF7EF)],
    oscuro: [Color(0xFF1E1812), Color(0xFF15110C)],
  ),
  'lavanda': (
    claro: [Color(0xFFEEE7F7), Color(0xFFF8F5FC)],
    oscuro: [Color(0xFF1A1430), Color(0xFF110D20)],
  ),
  'noche': (
    claro: [Color(0xFFDCE2EE), Color(0xFFEDF0F6)],
    oscuro: [Color(0xFF0A1020), Color(0xFF04060D)],
  ),
};

/// Fondo de una conversación. [id] es uno de `Ajustes.fondosChat`; uno
/// desconocido se pinta liso.
Decoration fondoDeChat(String id, {required bool oscuro}) {
  final c = coloresFondoChat[id];
  if (c == null) return BoxDecoration(color: GemPalette.background);
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: oscuro ? c.oscuro : c.claro,
    ),
  );
}

/// El fondo elegido en Ajustes, con la tonalidad que se ve ahora.
Decoration fondoDeChatElegido() =>
    fondoDeChat(Ajustes.I.fondoChat, oscuro: GemPalette.current.isDark);
