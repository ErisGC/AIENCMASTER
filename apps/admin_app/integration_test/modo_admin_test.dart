// Modo administración contra la API local: entrar, publicar un anuncio y
// comprobar que se ve enseguida (con el indicador de la esquina) aunque el
// servidor todavía no haya respondido, y luego borrarlo.
//
// La API local debe correr con ADMIN_DEVICE_VERIFICATION_DISABLED=true (solo
// se acepta en desarrollo y con la base en localhost) para no tener que
// aprobar el emulador desde otro dispositivo.
//
// flutter test integration_test/modo_admin_test.dart -d <emulador> \
//   --dart-define=AIENC_API_BASE_URL=http://10.0.2.2:3001 \
//   --dart-define=ADMIN_USUARIO=admin.aienc --dart-define=ADMIN_CLAVE=...
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/gem_widgets.dart';
import 'package:admin_app/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const usuario = String.fromEnvironment('ADMIN_USUARIO');
const clave = String.fromEnvironment('ADMIN_CLAVE');

Future<void> esperar(WidgetTester t, Finder f, {int segundos = 30}) async {
  final fin = DateTime.now().add(Duration(seconds: segundos));
  while (DateTime.now().isBefore(fin)) {
    await t.pump(const Duration(milliseconds: 250));
    if (f.evaluate().isNotEmpty) return;
  }
  throw TestFailure('No apareció: $f');
}

Future<void> tocar(WidgetTester t, Finder f) async {
  await esperar(t, f);
  await t.ensureVisible(f.first);
  await t.tap(f.first, warnIfMissed: false);
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> escribir(WidgetTester t, String etiqueta, String texto) async {
  final campo = find.widgetWithText(TextField, etiqueta);
  await esperar(t, campo);
  await t.ensureVisible(campo.first);
  await t.enterText(campo.first, texto);
  await t.pump(const Duration(milliseconds: 200));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('el administrador publica y borra un anuncio sin esperar al servidor', (t) async {
    expect(usuario, isNotEmpty, reason: 'falta --dart-define=ADMIN_USUARIO');
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await prefs.setString('aienc_modo', 'admin');
    await prefs.setString('local_lock_mode', 'none');
    await prefs.setBool('local_lock_choice_made', true);
    await prefs.setBool('aienc_tutorial_seen_v1', true);
    app.main();

    await tocar(t, find.text('Iniciar sesión'));
    await escribir(t, 'Usuario', usuario);
    await escribir(t, 'Contraseña', clave);
    await tocar(t, find.text('Entrar'));

    // Panel: pestaña Anuncios.
    await esperar(t, find.text('Anuncios'), segundos: 45);
    await tocar(t, find.text('Anuncios'));
    await tocar(t, find.text('Nuevo anuncio'));

    final titulo = 'Vigilia de oración ${DateTime.now().millisecondsSinceEpoch % 100000}';
    await escribir(t, 'Título', titulo);
    await escribir(t, 'Quién firma (nombre completo)', 'Obed Gutiérrez');
    await escribir(t, 'Cargo de quien firma', 'Presidente');
    await escribir(t, 'Descripción', 'Los esperamos el viernes a las 7 de la noche en la sede.');
    await tocar(t, find.text('Publicar anuncio'));

    // El anuncio aparece de una vez, mientras la esquina trabaja.
    await esperar(t, find.text(titulo), segundos: 3);
    expect(
      Sincronia.I.fase == FaseSincronia.trabajando || Sincronia.I.fase == FaseSincronia.lista,
      isTrue,
      reason: 'el indicador de la esquina acompaña la publicación',
    );

    // El servidor lo confirma: la esquina termina sin fallo.
    final fin = DateTime.now().add(const Duration(seconds: 30));
    while (Sincronia.I.fase == FaseSincronia.trabajando && DateTime.now().isBefore(fin)) {
      await t.pump(const Duration(milliseconds: 250));
    }
    expect(Sincronia.I.fase, isNot(FaseSincronia.fallo));
    expect(find.text(titulo), findsWidgets);

    // Borrarlo: se pliega enseguida y no vuelve.
    final tarjeta = find.ancestor(of: find.text(titulo).first, matching: find.byType(GemCard));
    await tocar(t, find.descendant(of: tarjeta.first, matching: find.text('Eliminar')));
    await tocar(t, find.descendant(of: find.byType(AlertDialog), matching: find.text('Eliminar')));
    final hasta = DateTime.now().add(const Duration(seconds: 30));
    while (find.text(titulo).evaluate().isNotEmpty && DateTime.now().isBefore(hasta)) {
      await t.pump(const Duration(milliseconds: 250));
    }
    expect(find.text(titulo), findsNothing);

    // Los ajustes nuevos del panel se abren desde Seguridad.
    await tocar(t, find.text('Seguridad'));
    await tocar(t, find.text('Ajustes de la app'));
    await esperar(t, find.text('Automático'));
  });
}
