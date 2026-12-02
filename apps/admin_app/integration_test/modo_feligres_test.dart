// Recorrido del modo feligrés contra una API local de prueba.
//
// flutter test integration_test/modo_feligres_test.dart -d <emulador> \
//   --dart-define=AIENC_API_BASE_URL=http://10.0.2.2:3001 \
//   --dart-define=CODIGO_PRUEBA=XXXX-XXXX-XXXX --dart-define=CORREO_PRUEBA=x@y.co
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const codigo = String.fromEnvironment('CODIGO_PRUEBA');
const correo = String.fromEnvironment('CORREO_PRUEBA', defaultValue: 'app@prueba.co');

/// Espera (sin pumpAndSettle, que no termina con animaciones continuas).
Future<void> esperar(WidgetTester t, Finder f, {int segundos = 20}) async {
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
  await t.pump(const Duration(milliseconds: 200));
  await t.tap(f.first, warnIfMissed: false);
  await t.pump(const Duration(milliseconds: 400));
}

/// Atrás del sistema (como el botón de Android).
Future<void> volver(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pump(const Duration(milliseconds: 700));
}

Future<void> escribir(WidgetTester t, String etiqueta, String texto) async {
  final f = find.widgetWithText(TextField, etiqueta);
  await esperar(t, f);
  await t.ensureVisible(f.first);
  await t.enterText(f.first, texto);
  await t.pump(const Duration(milliseconds: 200));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('un hermano se registra, pide oración, comenta y recorre la app', (t) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    app.main();

    // Elegir modo
    await tocar(t, find.text('Soy hermano'));
    await esperar(t, find.text('Bienvenido, hermano'));

    // Registro con código
    await tocar(t, find.text('Soy nuevo: crear mi cuenta'));
    await escribir(t, 'Código de tu iglesia', codigo.toLowerCase());
    await escribir(t, 'Nombre completo', 'Marta Gómez');
    await esperar(t, find.textContaining('Código de Iglesia Betania'));
    await escribir(t, 'Correo', correo);
    await escribir(t, 'Celular (opcional)', '3015550000');
    await escribir(t, 'Contraseña', 'MartaClave2026');
    await tocar(t, find.text('Soy mayor de edad'));
    await tocar(t, find.text('Acepto los términos y la política de tratamiento de datos'));
    await tocar(t, find.widgetWithText(FilledButton, 'Crear mi cuenta'));

    // Inicio
    await esperar(t, find.widgetWithText(FloatingActionButton, 'Publicar'));
    expect(find.text('Inicio'), findsWidgets);

    // Pedir oración (con urgencia)
    await tocar(t, find.widgetWithText(FloatingActionButton, 'Publicar'));
    await tocar(t, find.text('Pedir oración'));
    await esperar(t, find.textContaining('¿Por qué quieres que oremos?'));
    await t.enterText(find.byType(TextField).last, 'Prueba de oración desde la app\nPor la salud de mi papá');
    await tocar(t, find.text('Pedir que sea urgente'));
    await tocar(t, find.widgetWithText(FilledButton, 'Publicar'));
    await esperar(t, find.textContaining('Prueba de oración desde la app'));
    expect(find.text('Urgencia en revisión'), findsWidgets);

    // Estoy orando (responde al toque)
    await tocar(t, find.text('Orar'));
    await esperar(t, find.text('Orando · 1'));

    // Detalle y comentario
    await tocar(t, find.textContaining('Prueba de oración desde la app'));
    await esperar(t, find.text('Petición de oración'));
    await t.enterText(find.widgetWithText(TextField, 'Escribe un comentario…'), 'Gracias, hermanos');
    await tocar(t, find.byTooltip('Enviar'));
    await esperar(t, find.text('Gracias, hermanos'));
    await volver(t);

    // Iglesia: anuncios con firma
    await tocar(t, find.text('Iglesia'));
    await esperar(t, find.text('Asamblea general'));
    expect(find.text('Firma: Obed Ely Gutierrez Arias, Representante legal'), findsOneWidget);
    await tocar(t, find.text('Eventos'));
    await t.pump(const Duration(seconds: 1));

    // Hermanos: directorio y perfil
    await tocar(t, find.text('Hermanos'));
    await esperar(t, find.text('Ana Pérez'));
    await tocar(t, find.text('Ana Pérez'));
    await esperar(t, find.text('Llamar'));
    await volver(t);

    // Yo: notificaciones
    await tocar(t, find.text('Yo'));
    await esperar(t, find.text('Marta Gómez'));
    await tocar(t, find.text('Notificaciones'));
    // Cada interruptor se guarda al tocarlo: la esquina trabaja y termina
    // sin fallo (ya no hay botón Guardar).
    await tocar(t, find.text('Eventos nuevos'));
    final fin = DateTime.now().add(const Duration(seconds: 20));
    while (Sincronia.I.fase == FaseSincronia.trabajando && DateTime.now().isBefore(fin)) {
      await t.pump(const Duration(milliseconds: 250));
    }
    expect(Sincronia.I.fase, isNot(FaseSincronia.fallo));
    await volver(t);

    // Yo: apariencia, con el tema automático y un color principal propio
    // (antes, elegir un color rompía los botones con degradado).
    await tocar(t, find.text('Apariencia'));
    await esperar(t, find.text('Color principal'));
    await tocar(t, find.text('Automático'));
    final muestras = find.bySemanticsLabel('Color');
    if (muestras.evaluate().isNotEmpty) {
      await t.tap(muestras.at(1), warnIfMissed: false);
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(t.takeException(), isNull);
    await volver(t);
  });
}
