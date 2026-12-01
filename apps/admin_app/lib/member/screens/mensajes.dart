import 'package:flutter/material.dart';

import '../member_widgets.dart';

/// Pestaña de mensajes. La mensajería cifrada de punta a punta es la fase 2
/// y reemplaza esta pantalla.
class ChatsTab extends StatelessWidget {
  const ChatsTab({super.key});

  @override
  Widget build(BuildContext context) => const Vacio(
        icon: Icons.lock_outline_rounded,
        titulo: 'Mensajes cifrados',
        texto: 'Aquí vas a poder escribirles a los hermanos y a tus grupos, con mensajes que solo ustedes pueden leer.',
      );
}

class ChatScreen extends StatelessWidget {
  const ChatScreen({super.key, required this.peerId});
  final String peerId;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Mensaje')),
        body: const ChatsTab(),
      );
}
