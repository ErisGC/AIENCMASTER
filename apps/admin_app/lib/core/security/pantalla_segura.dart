import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Protección de la pantalla contra capturas, grabaciones y la vista previa
/// de "Recientes" (Android: FLAG_SECURE; ver MainActivity.kt).
///
/// La ventana arranca protegida desde el código nativo (antes del primer
/// cuadro) y aquí se decide en cada momento si puede dejar de estarlo:
///   - Modo administración: siempre protegida (enlaces de invitación,
///     contraseñas temporales, códigos de registro, datos de las iglesias).
///   - Modo hermano: protegida en los chats, al escribir, en el respaldo, la
///     cuenta, la seguridad y mientras está el bloqueo; el resto (muro,
///     anuncios, eventos) se puede capturar para compartir.
/// Además, en Android 13 o más nuevo la tarjeta de Recientes nunca muestra
/// el contenido de la app.
///
/// En iPhone no se pueden impedir las capturas; el contenido se tapa al salir
/// de la app (AppDelegate.swift) para que no quede en el selector de apps.
class PantallaSegura {
  PantallaSegura._();

  static const canal = MethodChannel('co.aienc.admin/pantalla');

  /// Qué pide la app según dónde está. main.dart la conecta con el modo, la
  /// ruta y los bloqueos.
  static bool Function() politica = () => true;

  static int _zonas = 0;
  static bool? _ultima;

  /// Si ahora mismo se pidió proteger la pantalla (pruebas y diagnóstico).
  static bool? get ultima => _ultima;

  /// Vuelve a decidir y, si cambió, se lo dice al sistema.
  static void aplicar() {
    bool segura;
    try {
      segura = politica() || _zonas > 0;
    } catch (_) {
      segura = true;
    }
    if (segura == _ultima) return;
    _ultima = segura;
    canal.invokeMethod<void>('segura', segura).catchError((Object _) {
      // Sin código nativo (pruebas, escritorio): nada que hacer.
    });
  }

  /// Una pantalla con datos privados se abre (ver [ZonaSegura]).
  static void pedir() {
    _zonas++;
    aplicar();
  }

  static void soltar() {
    if (_zonas > 0) _zonas--;
    aplicar();
  }

  /// Copia un secreto (enlace de invitación, contraseña temporal, código) al
  /// portapapeles marcado como sensible: Android 13+ no lo muestra en la
  /// vista previa al copiar y los teclados no lo guardan en su historial.
  /// Donde no se puede marcar, se copia normal.
  static Future<void> copiarSensible(String texto) async {
    try {
      await canal.invokeMethod<void>('copiarSensible', texto);
      return;
    } catch (_) {
      // Sin código nativo: copia normal.
    }
    await Clipboard.setData(ClipboardData(text: texto));
  }

  @visibleForTesting
  static void reiniciar() {
    _zonas = 0;
    _ultima = null;
    politica = () => true;
  }
}

/// ¿Esta ruta del modo hermano muestra cosas privadas (conversaciones,
/// contraseñas, el PIN del respaldo, las sesiones)?
bool rutaPrivadaDelHermano(String ruta) {
  const prefijos = [
    '/m/chat',
    '/m/escribir',
    '/m/ajustes/respaldo',
    '/m/ajustes/cuenta',
    '/m/ajustes/seguridad',
    '/m/ajustes/chats',
    '/m/cambiar-clave',
  ];
  return prefijos.any((p) => ruta == p || ruta.startsWith('$p/'));
}

/// Protege la pantalla mientras [child] está a la vista. Para pantallas con
/// datos privados que no tienen ruta propia (por ejemplo, la lista de chats
/// dentro de la pestaña Mensajes).
class ZonaSegura extends StatefulWidget {
  const ZonaSegura({super.key, required this.child});

  final Widget child;

  @override
  State<ZonaSegura> createState() => _ZonaSeguraState();
}

class _ZonaSeguraState extends State<ZonaSegura> {
  @override
  void initState() {
    super.initState();
    PantallaSegura.pedir();
  }

  @override
  void dispose() {
    PantallaSegura.soltar();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
