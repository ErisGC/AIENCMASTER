import 'package:flutter/material.dart';

/// Ajustes de la app en el modo administración (apariencia, uso y bloqueo).
class AdminSettingsScreen extends StatelessWidget {
  const AdminSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes de la app')),
      body: const SizedBox.shrink(),
    );
  }
}
