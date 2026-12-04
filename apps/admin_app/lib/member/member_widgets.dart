import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/ajustes/ajustes_app.dart';
import '../core/sync/sincronia.dart';
import '../core/theme/gem_palette.dart';
import '../core/widgets/fluidez.dart';

/// Aviso fijo del área: lo que se escribe aquí no es un canal formal.
const avisoNoEsCanalFormal =
    'El área de miembros no es un canal formal de la AIENC. Las solicitudes formales se envían '
    'al correo oficial aienc.iglesias@gmail.com.';

/// El mismo aviso como franja discreta, para el pie de las pantallas donde se
/// lee o se escribe dentro del área.
class AvisoNoEsCanalFormal extends StatelessWidget {
  const AvisoNoEsCanalFormal({super.key, this.relleno = const EdgeInsets.fromLTRB(16, 8, 16, 10)});

  final EdgeInsets relleno;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      child: Padding(
        padding: relleno,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.info_outline_rounded, size: 16, color: GemPalette.textMuted),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                avisoNoEsCanalFormal,
                style: TextStyle(color: GemPalette.textMuted, fontSize: 12.5, height: 1.4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// ¿Es una foto que todavía está en el teléfono (recién elegida y sin subir)?
bool esFotoLocal(String ruta) =>
    !(ruta.startsWith('http://') ||
        ruta.startsWith('https://') ||
        ruta.startsWith('blob:') ||
        ruta.startsWith('data:'));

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
    final u = url;
    if (u == null) return iniciales;
    // Una foto recién elegida se muestra desde el teléfono mientras sube.
    if (esFotoLocal(u)) {
      final px = (size * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 2)).round();
      return ClipOval(
        child: Image.file(
          File(u),
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: px,
          errorBuilder: (_, _, _) => iniciales,
        ),
      );
    }
    return ClipOval(
      child: Image.network(
        // Con el ahorro de datos, la nube la entrega pequeña.
        Ajustes.I.foto(u, ancho: 200),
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

/// Aviso que sobrevive al cierre de la pantalla (por ejemplo, el de
/// "Bloqueaste a…" justo cuando se cierra el perfil), con botón opcional.
void avisarSiempre(String texto, {String? accion, VoidCallback? alAccion}) {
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
///
/// [locales]: las mismas fotos guardadas en el teléfono (recién publicadas),
/// que se prefieren a las de la nube para no gastar datos ni parpadear.
class FotosPublicacion extends StatelessWidget {
  const FotosPublicacion({super.key, required this.urls, this.locales = const []});
  final List<String> urls;
  final List<String> locales;

  /// Lo que se carga para cada foto: la del teléfono si la hay, si no la de
  /// la nube (más liviana con el ahorro de datos).
  String _fuente(int i) => i < locales.length ? locales[i] : urls[i];

  void _abrir(BuildContext context, int i) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _VisorFotos(fuentes: [for (var j = 0; j < urls.length; j++) _fuente(j)], inicial: i),
        fullscreenDialog: true,
      ),
    );
  }

  Widget _foto(BuildContext context, int i, {double? alto}) => GestureDetector(
        onTap: () => _abrir(context, i),
        child: Semantics(
          image: true,
          label: 'Foto ${i + 1} de ${urls.length}',
          child: Hero(
            tag: _fuente(i),
            child: ImagenPublicacion(
              _fuente(i),
              nube: urls[i],
              height: alto,
              width: double.infinity,
            ),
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

/// Una foto del muro: del teléfono (Image.file) o de la nube (Image.network,
/// con el ancho que pide el ahorro de datos). Aparece con un fundido suave.
class ImagenPublicacion extends StatelessWidget {
  const ImagenPublicacion(
    this.fuente, {
    super.key,
    this.nube,
    this.height,
    this.width,
    this.fit = BoxFit.cover,
    this.ancho = 1080,
  });

  final String fuente;

  /// La de la nube, por si la del teléfono ya no está.
  final String? nube;
  final double? height;
  final double? width;
  final BoxFit fit;
  final int ancho;

  @override
  Widget build(BuildContext context) {
    final fondo = Container(color: GemPalette.chip, height: height, width: width);
    final d = duracionSuave(context, 200);
    Widget aparecer(BuildContext c, Widget child, int? frame, bool sincrona) =>
        sincrona ? child : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: d, child: child);
    Widget deLaNube(String u) => Image.network(
          Ajustes.I.foto(u, ancho: ancho),
          fit: fit,
          height: height,
          width: width,
          frameBuilder: aparecer,
          errorBuilder: (_, _, _) => fondo,
        );
    if (!esFotoLocal(fuente)) return deLaNube(fuente);
    return Image.file(
      File(fuente),
      fit: fit,
      height: height,
      width: width,
      cacheWidth: ancho,
      frameBuilder: aparecer,
      errorBuilder: (_, _, _) {
        final n = nube;
        return n != null && !esFotoLocal(n) ? deLaNube(n) : fondo;
      },
    );
  }
}

class _VisorFotos extends StatelessWidget {
  const _VisorFotos({required this.fuentes, required this.inicial});
  final List<String> fuentes;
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
        itemCount: fuentes.length,
        itemBuilder: (_, i) => InteractiveViewer(
          maxScale: 4,
          child: Center(
            child: Hero(
              tag: fuentes[i],
              child: ImagenPublicacion(fuentes[i], fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }
}
