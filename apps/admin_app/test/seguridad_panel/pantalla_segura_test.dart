// S21: sin capturas ni vista previa en Recientes en administración, en los
// chats del hermano y con un bloqueo puesto; en iPhone se tapa al salir.
import 'dart:io';

import 'package:admin_app/core/security/pantalla_segura.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final llamadas = <MethodCall>[];

  setUp(() {
    llamadas.clear();
    PantallaSegura.reiniciar();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PantallaSegura.canal, (call) async {
          llamadas.add(call);
          return null;
        });
  });

  bool? ultimaPedida() {
    final s = llamadas.where((c) => c.method == 'segura').toList();
    return s.isEmpty ? null : s.last.arguments as bool;
  }

  test('administración: siempre protegida', () {
    var modoAdmin = true;
    PantallaSegura.politica = () => modoAdmin;
    PantallaSegura.aplicar();
    expect(ultimaPedida(), isTrue);
    modoAdmin = false;
    PantallaSegura.aplicar();
    expect(ultimaPedida(), isFalse);
  });

  test('no repite la orden si nada cambió', () {
    PantallaSegura.politica = () => true;
    PantallaSegura.aplicar();
    PantallaSegura.aplicar();
    expect(llamadas.where((c) => c.method == 'segura'), hasLength(1));
  });

  test('si la política falla, queda protegida', () {
    PantallaSegura.politica = () => throw StateError('aún arrancando');
    PantallaSegura.aplicar();
    expect(ultimaPedida(), isTrue);
  });

  test('rutas privadas del modo hermano', () {
    for (final r in [
      '/m/chat/abc',
      '/m/chat/abc/info',
      '/m/escribir/h1',
      '/m/ajustes/respaldo',
      '/m/ajustes/cuenta',
      '/m/ajustes/seguridad',
      '/m/cambiar-clave',
    ]) {
      expect(rutaPrivadaDelHermano(r), isTrue, reason: r);
    }
    for (final r in [
      '/m',
      '/m/anuncio/1',
      '/m/post/2',
      '/m/ajustes/apariencia',
      '/m/chats-falsos',
    ]) {
      expect(rutaPrivadaDelHermano(r), isFalse, reason: r);
    }
  });

  testWidgets('ZonaSegura protege mientras está a la vista', (t) async {
    PantallaSegura.politica = () => false;
    PantallaSegura.aplicar();
    expect(ultimaPedida(), isFalse);
    await t.pumpWidget(
      const MaterialApp(home: ZonaSegura(child: Text('Mis chats'))),
    );
    expect(ultimaPedida(), isTrue);
    await t.pumpWidget(const MaterialApp(home: Text('Muro')));
    expect(ultimaPedida(), isFalse);
  });

  test('copiar un secreto lo marca como sensible', () async {
    await PantallaSegura.copiarSensible('https://aienc.org/admin/invite/TOKEN');
    final c = llamadas.singleWhere((c) => c.method == 'copiarSensible');
    expect(c.arguments, 'https://aienc.org/admin/invite/TOKEN');
  });

  test(
    'Android: la ventana nace protegida y Recientes no muestra el contenido',
    () {
      final k = File(
        'android/app/src/main/kotlin/co/aienc/admin/MainActivity.kt',
      ).readAsStringSync();
      final onCreate = RegExp(
        r'override fun onCreate[\s\S]*?\n    }',
      ).firstMatch(k)!.group(0)!;
      expect(
        onCreate,
        contains('addFlags(WindowManager.LayoutParams.FLAG_SECURE)'),
      );
      expect(onCreate, contains('setRecentsScreenshotEnabled(false)'));
      expect(k, contains('"${PantallaSegura.canal.name}"'));
      expect(k, contains('EXTRA_IS_SENSITIVE'));
    },
  );

  test('iPhone: el contenido se tapa al salir de la app', () {
    final s = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect(s, contains('willResignActiveNotification'));
    expect(s, contains('didBecomeActiveNotification'));
  });
}
