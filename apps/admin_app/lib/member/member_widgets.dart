import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/theme/gem_palette.dart';

/// Foto de la persona o sus iniciales sobre un color estable (el mismo
/// nombre siempre da el mismo color).
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.name, this.url, this.size = 42});

  final String name;
  final String? url;
  final double size;

  static const _colores = [
    Color(0xFF2A6BB5),
    Color(0xFF0E7C70),
    Color(0xFF7656AE),
    Color(0xFFB23A54),
    Color(0xFF8A6512),
    Color(0xFF1E78A6),
  ];

  String get _iniciales {
    final partes = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (partes.isEmpty) return '?';
    final a = partes.first.characters.first;
    final b = partes.length > 1 ? partes.last.characters.first : '';
    return (a + b).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final color = _colores[name.hashCode.abs() % _colores.length];
    final iniciales = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Text(
        _iniciales,
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: size * 0.38,
        ),
      ),
    );
    if (url == null) return iniciales;
    return ClipOval(
      child: Image.network(
        url!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => iniciales,
        loadingBuilder: (c, child, p) => p == null ? child : iniciales,
      ),
    );
  }
}

/// "ahora", "hace 5 min", "hace 3 h", "ayer", "12 nov".
String haceCuanto(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inSeconds < 50) return 'ahora';
  if (d.inMinutes < 60) return 'hace ${d.inMinutes} min';
  if (d.inHours < 24) return 'hace ${d.inHours} h';
  if (d.inDays == 1) return 'ayer';
  if (d.inDays < 7) return 'hace ${d.inDays} días';
  final mismoAno = t.year == DateTime.now().year;
  return DateFormat(mismoAno ? "d 'de' MMM" : "d MMM y", 'es').format(t);
}

/// Mensaje de pantalla vacía o de error, con acción opcional.
class Vacio extends StatelessWidget {
  const Vacio({
    super.key,
    required this.icon,
    required this.titulo,
    this.texto,
    this.accion,
    this.onAccion,
  });

  final IconData icon;
  final String titulo;
  final String? texto;
  final String? accion;
  final VoidCallback? onAccion;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: GemPalette.sapphireWeak,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 34, color: GemPalette.sapphire),
            ),
            const SizedBox(height: 16),
            Text(
              titulo,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: GemPalette.textPrimary,
              ),
            ),
            if (texto != null) ...[
              const SizedBox(height: 8),
              Text(
                texto!,
                textAlign: TextAlign.center,
                style: TextStyle(color: GemPalette.textMuted, height: 1.45),
              ),
            ],
            if (accion != null && onAccion != null) ...[
              const SizedBox(height: 18),
              FilledButton(onPressed: onAccion, child: Text(accion!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Aviso corto abajo de la pantalla.
void avisar(BuildContext context, String texto) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(texto)));
}

/// Pide confirmación antes de algo que no se puede deshacer.
Future<bool> confirmar(
  BuildContext context, {
  required String titulo,
  required String texto,
  String si = 'Sí',
  bool peligroso = false,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(titulo),
      content: Text(texto),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
        FilledButton(
          style: peligroso ? FilledButton.styleFrom(backgroundColor: GemPalette.danger) : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(si),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Etiqueta pequeña (Urgente, Petición de oración…).
class Etiqueta extends StatelessWidget {
  const Etiqueta(this.texto, {super.key, required this.color, this.icon});
  final String texto;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            texto,
            style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

/// Cuadrícula de fotos de una publicación (1 a 4).
class FotosPublicacion extends StatelessWidget {
  const FotosPublicacion({super.key, required this.urls});
  final List<String> urls;

  void _abrir(BuildContext context, int i) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _VisorFotos(urls: urls, inicial: i),
        fullscreenDialog: true,
      ),
    );
  }

  Widget _foto(BuildContext context, int i, {double? alto}) => GestureDetector(
        onTap: () => _abrir(context, i),
        child: Hero(
          tag: urls[i],
          child: Image.network(
            urls[i],
            fit: BoxFit.cover,
            height: alto,
            width: double.infinity,
            errorBuilder: (_, _, _) => Container(color: GemPalette.chip, height: alto),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (urls.isEmpty) return const SizedBox.shrink();
    final r = BorderRadius.circular(16);
    Widget contenido;
    if (urls.length == 1) {
      contenido = AspectRatio(aspectRatio: 4 / 3, child: _foto(context, 0));
    } else {
      contenido = AspectRatio(
        aspectRatio: urls.length == 2 ? 2 : 4 / 3,
        child: GridView.count(
          crossAxisCount: 2,
          mainAxisSpacing: 3,
          crossAxisSpacing: 3,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: urls.length == 2 ? 1 : (urls.length == 3 ? 1 : 4 / 3),
          children: [for (var i = 0; i < urls.length; i++) _foto(context, i)],
        ),
      );
    }
    return ClipRRect(borderRadius: r, child: contenido);
  }
}

class _VisorFotos extends StatelessWidget {
  const _VisorFotos({required this.urls, required this.inicial});
  final List<String> urls;
  final int inicial;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: PageView.builder(
        controller: PageController(initialPage: inicial),
        itemCount: urls.length,
        itemBuilder: (_, i) => InteractiveViewer(
          maxScale: 4,
          child: Center(child: Hero(tag: urls[i], child: Image.network(urls[i]))),
        ),
      ),
    );
  }
}
