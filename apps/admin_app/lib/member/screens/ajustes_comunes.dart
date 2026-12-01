import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/theme/gem_palette.dart';
import '../member_widgets.dart';

/// Piezas comunes de las pantallas de ajustes del hermano.

/// Título de una sección dentro de una pantalla de ajustes.
class SeccionAjustes extends StatelessWidget {
  const SeccionAjustes(this.texto, {super.key});
  final String texto;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 6),
        child: Text(texto, style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.sapphire)),
      );
}

/// Texto de ayuda debajo de un control.
class AyudaAjuste extends StatelessWidget {
  const AyudaAjuste(this.texto, {super.key});
  final String texto;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
        child: Text(texto, style: TextStyle(color: GemPalette.textMuted, height: 1.4, fontSize: 13)),
      );
}

/// Varias opciones para un mismo ajuste (una sola elegida). Se acomodan en
/// varias líneas si no caben, así sirve en teléfonos angostos.
class OpcionesAjuste<T> extends StatelessWidget {
  const OpcionesAjuste({
    super.key,
    required this.titulo,
    required this.opciones,
    required this.valor,
    required this.onCambio,
    this.ayuda,
    this.activo = true,
  });

  final String titulo;
  final Map<T, String> opciones;
  final T valor;
  final ValueChanged<T> onCambio;
  final String? ayuda;
  final bool activo;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            titulo,
            style: TextStyle(
              fontSize: 15.5,
              color: activo ? GemPalette.textPrimary : GemPalette.textMuted,
            ),
          ),
          if (ayuda != null) ...[
            const SizedBox(height: 2),
            Text(ayuda!, style: TextStyle(color: GemPalette.textMuted, fontSize: 13, height: 1.35)),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final o in opciones.entries)
                ChoiceChip(
                  label: Text(o.value),
                  selected: o.key == valor,
                  onSelected: !activo
                      ? null
                      : (s) {
                          if (s && o.key != valor) onCambio(o.key);
                        },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// URL de la foto de perfil al tamaño en que se muestra (más liviana con el
/// ahorro de datos).
String urlAvatar(String url, double tamano) =>
    Ajustes.I.foto(url, ancho: (tamano * 3).round().clamp(120, 600));

/// Mi foto: la que se está subiendo (el archivo del teléfono) mientras el
/// servidor la confirma, o la guardada.
class AvatarYo extends StatelessWidget {
  const AvatarYo({super.key, this.size = 42});
  final double size;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Locator.member,
      builder: (context, _) {
        final yo = Locator.member.yo;
        if (yo == null) return SizedBox(width: size, height: size);
        final normal = Avatar(
          name: yo.displayName,
          url: yo.photoUrl == null ? null : urlAvatar(yo.photoUrl!, size),
          size: size,
        );
        final local = Locator.member.fotoLocal;
        if (local == null) return normal;
        return ClipOval(
          key: const ValueKey('foto-local'),
          child: Image.file(
            File(local),
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => normal,
          ),
        );
      },
    );
  }
}

/// "350 KB", "2,4 MB".
String tamanoLegible(int bytes) {
  if (bytes < 1024) return bytes == 0 ? '0 KB' : '1 KB';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.round()} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1).replaceAll('.', ',')} MB';
  return '${(mb / 1024).toStringAsFixed(1).replaceAll('.', ',')} GB';
}

/* ───────────── Memoria local de las listas ───────────── */

/// Quita elementos (por id) de una lista guardada en el teléfono, para que al
/// volver a abrir la pantalla no reaparezca lo que ya se quitó.
Future<void> quitarDeListaGuardada(String ruta, Set<String> ids) async {
  final clave = CacheLocal.claveDe(ruta);
  try {
    final l = await CacheLocal.hermano.leer(clave);
    if (l is! List) return;
    CacheLocal.hermano.guardar(clave, [
      for (final e in l)
        if (!(e is Map && ids.contains(e['id']))) e,
    ]);
  } catch (_) {
    // Si no se pudo, el siguiente refresco lo corrige.
  }
}

/// Cambia un objeto guardado en el teléfono (por ejemplo, el perfil de alguien
/// que acabo de desbloquear).
Future<void> parcharGuardado(String ruta, void Function(Map<String, dynamic> j) cambio) async {
  final clave = CacheLocal.claveDe(ruta);
  try {
    final g = await CacheLocal.hermano.leer(clave);
    if (g is! Map) return;
    final copia = Map<String, dynamic>.from(g);
    cambio(copia);
    CacheLocal.hermano.guardar(clave, copia);
  } catch (_) {
    // Ver arriba.
  }
}
