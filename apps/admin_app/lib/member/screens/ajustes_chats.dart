import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import '../fondos_chat.dart';
import 'ajustes_comunes.dart';

/// Ajustes de los chats en este teléfono. Se aplican al tocar; el chat los
/// lee de `Ajustes.I`.
class AjustesChatsScreen extends StatelessWidget {
  const AjustesChatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final a = Ajustes.I;
    return ListenableBuilder(
      listenable: Listenable.merge([a, Locator.theme]),
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Chats')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            const SeccionAjustes('Al escribir'),
            SwitchListTile(
              title: const Text('Enter envía el mensaje'),
              subtitle: const Text('Si lo apagas, Enter hace un salto de línea y envías con el botón.'),
              value: a.enterEnvia,
              onChanged: a.setEnterEnvia,
            ),
            SwitchListTile(
              title: const Text('Sonidos en el chat'),
              subtitle: const Text('Un sonido corto al enviar y al recibir con la conversación abierta.'),
              value: a.sonidosChat,
              onChanged: a.setSonidosChat,
            ),
            const SeccionAjustes('Fotos y notas de voz'),
            OpcionesAjuste<String>(
              titulo: 'Calidad de las fotos que envías',
              opciones: const {'normal': 'Normal, más liviana', 'alta': 'Alta'},
              valor: a.calidadFotos,
              onCambio: a.setCalidadFotos,
              ayuda: 'La normal se ve bien en el teléfono y gasta menos datos.',
            ),
            OpcionesAjuste<double>(
              titulo: 'Velocidad de las notas de voz',
              opciones: {1.0: '1x', 1.5: '1,5x', 2.0: '2x'},
              valor: a.velocidadVoz,
              onCambio: a.setVelocidadVoz,
            ),
            const SeccionAjustes('Fondo de las conversaciones'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Wrap(
                spacing: 12,
                runSpacing: 14,
                children: [
                  for (final f in Ajustes.fondosChat.entries)
                    _MuestraFondo(
                      id: f.key,
                      nombre: f.value,
                      elegido: a.fondoChat == f.key,
                      onTap: () => a.setFondoChat(f.key),
                    ),
                ],
              ),
            ),
            const SeccionAjustes('Respaldo'),
            ListTile(
              leading: const Icon(Icons.cloud_sync_outlined),
              title: const Text('Copia de seguridad del chat'),
              subtitle: const Text('Cifrada con una clave que solo tú sabes'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/m/ajustes/respaldo'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Muestra pequeña de un fondo, con dos burbujas para ver cómo se lee.
class _MuestraFondo extends StatelessWidget {
  const _MuestraFondo({required this.id, required this.nombre, required this.elegido, required this.onTap});

  final String id;
  final String nombre;
  final bool elegido;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final oscuro = GemPalette.current.isDark;
    Widget burbuja(bool mia, double ancho) => Align(
          alignment: mia ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: ancho,
            height: 9,
            margin: const EdgeInsets.symmetric(vertical: 3),
            decoration: BoxDecoration(
              color: mia ? GemPalette.sapphire.withValues(alpha: 0.85) : GemPalette.surface,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        );
    return Semantics(
      button: true,
      selected: elegido,
      label: 'Fondo $nombre',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: 86,
          child: Column(
            children: [
              Container(
                key: ValueKey('fondo-$id'),
                width: 86,
                height: 104,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: GemPalette.background,
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: elegido ? GemPalette.sapphire : GemPalette.borderSoft,
                    width: elegido ? 2.5 : 1,
                  ),
                ),
                child: DecoratedBox(
                  decoration: fondoDeChat(id, oscuro: oscuro),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [burbuja(false, 40), burbuja(true, 46), burbuja(false, 30)],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (elegido) ...[
                    Icon(Icons.check_rounded, size: 15, color: GemPalette.sapphire),
                    const SizedBox(width: 3),
                  ],
                  Flexible(
                    child: Text(
                      nombre,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: elegido ? FontWeight.w800 : FontWeight.w500,
                        color: GemPalette.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
