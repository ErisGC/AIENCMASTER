// Chat cifrado de punta a punta: la interfaz de un hermano en el teléfono y,
// en la misma prueba, el motor de otro hermano como si fuera su teléfono.
//
// flutter test integration_test/chat_test.dart -d <emulador> \
//   --dart-define=AIENC_API_BASE_URL=http://10.0.2.2:3001 --dart-define=CODIGO_PRUEBA=XXXX-XXXX-XXXX
import 'dart:io';

import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/main.dart' as app;
import 'package:admin_app/member/chat/chat_engine.dart';
import 'package:admin_app/member/chat/chat_storage.dart';
import 'package:admin_app/member/member_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const codigo = String.fromEnvironment('CODIGO_PRUEBA');
const capturas = bool.fromEnvironment('CAPTURAS');

/// Pausa para tomar una captura desde fuera (adb), solo si se pide.
Future<void> captura(WidgetTester t, String nombre) async {
  if (!capturas) return;
  debugPrint('CAPTURA:$nombre');
  for (var i = 0; i < 40; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

Future<void> esperar(WidgetTester t, Finder f, {int segundos = 25}) async {
  final fin = DateTime.now().add(Duration(seconds: segundos));
  while (DateTime.now().isBefore(fin)) {
    await t.pump(const Duration(milliseconds: 250));
    if (f.evaluate().isNotEmpty) return;
  }
  throw TestFailure('No apareció: $f');
}

Future<void> hasta(WidgetTester t, bool Function() c, String que, {int segundos = 25}) async {
  final fin = DateTime.now().add(Duration(seconds: segundos));
  while (DateTime.now().isBefore(fin)) {
    await t.pump(const Duration(milliseconds: 250));
    if (c()) return;
  }
  throw TestFailure('No pasó: $que');
}

/// El ícono de estado del mensaje (los chulitos).
Finder chulito(String estado) =>
    find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == estado);

Future<void> tocar(WidgetTester t, Finder f) async {
  await esperar(t, f);
  await t.tap(f.first, warnIfMissed: false);
  await t.pump(const Duration(milliseconds: 400));
}

Future<(MemberApi, String)> registrar(String nombre) async {
  final api = await MemberApi.create();
  final r = await api.post<Map<String, dynamic>>('/m/auth/register', {
    'displayName': nombre,
    'email': '${nombre.split(' ').first.toLowerCase()}${DateTime.now().microsecondsSinceEpoch}@prueba.co',
    'password': 'Clave2026segura',
    'adult': true,
    'acceptTerms': true,
    'code': codigo,
  });
  return (api, r['token'] as String);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('dos hermanos se escriben con cifrado de punta a punta', (t) async {
    // El otro teléfono: Raquel, con su propio motor y su propia carpeta.
    // Nombre único por corrida: el directorio guarda a los de corridas anteriores.
    final raquel = 'Raquel Núñez ${DateTime.now().millisecondsSinceEpoch % 100000}';
    final (apiR, tokenR) = await registrar(raquel);
    await apiR.setToken(tokenR);
    final idR = ((await apiR.get<Map<String, dynamic>>('/m/me'))['id']) as String;
    final tmp = await getTemporaryDirectory();
    final motorR = ChatEngine(
      apiR,
      abrirAlmacen: (m) => ChatStorage.enCarpeta(Directory('${tmp.path}/raquel_$m'), List.filled(32, 7)),
    );
    await motorR.iniciar(idR);

    // Este teléfono: Samuel entra ya con su sesión.
    final (_, tokenS) = await registrar('Samuel Ortiz');
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await prefs.setString('aienc_modo', 'member');
    // El token vive en el almacén seguro del teléfono, que comparten todas
    // las instancias: se deja el de Samuel (el motor de Raquel conserva el
    // suyo en memoria).
    await (await MemberApi.create()).setToken(tokenS);
    app.main();

    await tocar(t, find.text('Mensajes'));
    try {
      await esperar(t, find.text('Tus mensajes'), segundos: 40);
    } catch (_) {
      final textos = find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().take(25).toList();
      debugPrint('DIAG lista listo=${Locator.chat.listo} error=${Locator.chat.error} textos=$textos');
      rethrow;
    }
    await tocar(t, find.byTooltip('Nuevo mensaje'));
    await tocar(t, find.text('Mensaje a un hermano'));
    await t.enterText(find.byType(TextField).last, raquel.split(' ').last);
    await tocar(t, find.text(raquel));

    // Conversación abierta: aviso de cifrado y envío inmediato.
    await esperar(t, find.textContaining('cifrados de punta a punta'));
    await t.enterText(find.widgetWithText(TextField, 'Mensaje'), 'Hola Raquel, ¿oramos el jueves?');
    await t.pump(const Duration(milliseconds: 300));
    await tocar(t, find.byTooltip('Enviar'));
    await esperar(t, find.text('Hola Raquel, ¿oramos el jueves?'));

    // A Raquel le llega descifrado; aquí pasa a entregado.
    final chatId = Locator.chat.chatAbierto!;
    try {
      await hasta(t, () => motorR.mensajesCargados(chatId).any((m) => m.texto == 'Hola Raquel, ¿oramos el jueves?'),
          'que Raquel lo reciba');
    } catch (e) {
      final mios = Locator.chat.mensajesCargados(chatId).map((m) => '${m.tipo}:${m.estado.name}:${m.texto}').toList();
      debugPrint('DIAG samuel conectado=${Locator.chat.conectado} error=${Locator.chat.error} mensajes=$mios');
      final pendientes = await apiR.get<List<dynamic>>('/m/chat/inbox');
      debugPrint('DIAG raquel bandeja en el servidor: ${pendientes.length}');
      debugPrint('DIAG raquel conectado=${motorR.conectado} listo=${motorR.listo} error=${motorR.error} '
          'chats=${motorR.chats.map((c) => c.id).toList()} mensajes=${motorR.mensajesCargados(chatId).map((m) => '${m.tipo}:${m.texto}').toList()}');
      rethrow;
    }
    await esperar(t, chulito('Entregado'));

    // Raquel lo lee: chulitos azules. Y responde.
    motorR.chatAbierto = chatId;
    await motorR.marcarLeido(chatId);
    await esperar(t, chulito('Leído'));
    await motorR.enviar(chatId, tipo: 'texto', texto: 'Claro, a las 7');
    await esperar(t, find.text('Claro, a las 7'));
    await motorR.enviar(chatId, tipo: 'texto', texto: 'Llevo la lista de motivos que nos pidieron en el culto del domingo.');
    await esperar(t, find.textContaining('Llevo la lista'));
    await captura(t, 'chat');
    expect(motorR.mensajesCargados(chatId).where((m) => m.tipo == 'error'), isEmpty);

    // De vuelta en la lista: la vista previa es la del mensaje descifrado.
    await t.binding.handlePopRoute();
    await esperar(t, find.textContaining('Llevo la lista'));
    await captura(t, 'lista');
    motorR.detener();
  });
}
