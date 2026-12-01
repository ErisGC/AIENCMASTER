import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/theme/gem_palette.dart';
import '../member_widgets.dart';
import 'ajustes_comunes.dart';

/// Datos y almacenamiento: ahorro de datos y cuánto ocupa la app en este
/// teléfono. Liberar memoria nunca borra mensajes del chat.
class AjustesDatosScreen extends StatefulWidget {
  const AjustesDatosScreen({super.key});

  /// Carpeta del chat de una cuenta (la misma que usa `ChatStorage.abrir`).
  static Future<Directory> carpetaChat(String memberId) async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}${Platform.pathSeparator}chat${Platform.pathSeparator}$memberId');
  }

  @override
  State<AjustesDatosScreen> createState() => _AjustesDatosScreenState();
}

class _AjustesDatosScreenState extends State<AjustesDatosScreen> {
  int? _chat;
  int? _listas;
  bool _liberando = false;

  @override
  void initState() {
    super.initState();
    _medir();
  }

  Future<void> _medir() async {
    final id = Locator.member.yo?.id;
    final r = await Future.wait([
      id == null
          ? Future.value(0)
          : AjustesDatosScreen.carpetaChat(id).then(CacheLocal.tamanoDe).catchError((Object _) => 0),
      CacheLocal.hermano.tamano().catchError((Object _) => 0),
    ]);
    if (!mounted) return;
    setState(() {
      _chat = r[0];
      _listas = r[1];
    });
  }

  Future<void> _liberar() async {
    if (_liberando) return;
    final ok = await confirmar(
      context,
      titulo: 'Liberar memoria',
      texto: 'Se borra lo que la app guarda para abrir rápido las listas y las fotos que tiene en memoria. '
          'Tus mensajes y archivos del chat no se tocan. La próxima vez que abras cada pantalla se vuelve a traer.',
      si: 'Liberar',
    );
    if (!ok || !mounted) return;
    setState(() => _liberando = true);
    final antes = _listas ?? 0;
    try {
      await CacheLocal.hermano.vaciar();
    } catch (_) {
      // Lo que no se pudo borrar se reemplaza en el siguiente refresco.
    }
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    Ajustes.I.tocar();
    await _medir();
    if (!mounted) return;
    setState(() => _liberando = false);
    final liberado = (antes - (_listas ?? 0)).clamp(0, 1 << 40);
    avisar(context, liberado > 0 ? 'Listo. Liberaste ${tamanoLegible(liberado)}.' : 'Listo. La memoria quedó limpia.');
  }

  Widget _fila(IconData icono, String titulo, String sub, int? bytes) => ListTile(
        leading: Icon(icono),
        title: Text(titulo),
        subtitle: Text(sub),
        trailing: bytes == null
            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(tamanoLegible(bytes), style: const TextStyle(fontWeight: FontWeight.w800)),
      );

  @override
  Widget build(BuildContext context) {
    final a = Ajustes.I;
    final total = _chat == null || _listas == null ? null : _chat! + _listas!;
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Datos y almacenamiento')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            const SeccionAjustes('Datos móviles'),
            SwitchListTile(
              title: const Text('Ahorro de datos'),
              subtitle: const Text(
                'Las fotos del muro y de los perfiles se ven más livianas, y los archivos del chat '
                'se bajan solo cuando los tocas.',
              ),
              value: a.ahorroDatos,
              onChanged: a.setAhorroDatos,
            ),
            const SeccionAjustes('Espacio en este teléfono'),
            _fila(Icons.forum_outlined, 'Mensajes y archivos del chat', 'Solo existen en tu teléfono', _chat),
            _fila(Icons.bolt_rounded, 'Memoria para abrir rápido', 'Lo último que viste de cada lista', _listas),
            Divider(height: 1, indent: 16, endIndent: 16, color: GemPalette.borderSoft),
            ListTile(
              title: const Text('En total', style: TextStyle(fontWeight: FontWeight.w800)),
              trailing: total == null
                  ? null
                  : Text(tamanoLegible(total), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: OutlinedButton.icon(
                onPressed: _liberando ? null : _liberar,
                icon: _liberando
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.cleaning_services_outlined),
                label: Text(_liberando ? 'Liberando' : 'Liberar memoria'),
              ),
            ),
            const AyudaAjuste(
              'Liberar memoria no borra tus mensajes. Para guardarlos fuera del teléfono usa la copia de seguridad del chat.',
            ),
          ],
        ),
      ),
    );
  }
}
