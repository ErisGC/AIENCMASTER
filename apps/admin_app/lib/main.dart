import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'core/ajustes/ajustes_app.dart';
import 'core/config/app_config.dart';
import 'core/router.dart';
import 'core/security/capa_bloqueo.dart';
import 'core/security/enlaces.dart';
import 'core/security/pantalla_segura.dart';
import 'core/state/auth_state.dart';
import 'core/state/locator.dart';
import 'core/sync/indicador_sincronia.dart';
import 'core/sync/sincronia.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/gem_palette.dart';
import 'core/theme/theme_controller.dart';
import 'features/auth/lock_screen.dart';
import 'member/bloqueo_hermanos.dart';
import 'member/member_session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Fuera de depuración, la API va por HTTPS o la app no arranca. Se revisa
  // antes de crear los clientes y de leer cookies o tokens guardados: así una
  // compilación con una dirección http nunca manda contraseñas ni la sesión
  // sin cifrar (Dio no respeta la política de tráfico en claro de Android).
  if (!AppConfig.apiUrlSegura) {
    runApp(const ConexionInsegura());
    return;
  }
  // Se registra antes que la app para que el sistema le pregunte primero:
  // con un bloqueo puesto, "atrás" no cierra el bloqueo ni cambia lo de abajo.
  WidgetsBinding.instance.addObserver(GuardiaAtras(_hayBloqueo));
  await initializeDateFormatting('es');
  // Locator.init carga primero la tonalidad guardada y ajusta las barras del
  // sistema (ver ThemeController), así la app no arranca con la otra.
  await Locator.init();
  SystemChrome.setSystemUIOverlayStyle(
    ThemeController.overlayStyleFor(GemPalette.current),
  );
  switch (Locator.modo.mode) {
    case AppMode.admin:
      await Locator.authState.bootstrap();
    case AppMode.member:
      await Locator.member.bootstrap();
    case null:
      break;
  }
  runApp(const AdminApp());
}

/// Qué bloqueo va encima de todo ahora mismo.
BloqueoVisible _bloqueoVisible() {
  switch (Locator.modo.mode) {
    case AppMode.admin:
      return Locator.authState.phase == AuthPhase.locked
          ? BloqueoVisible.administracion
          : BloqueoVisible.ninguno;
    case AppMode.member:
      return BloqueoHermanos.I.bloqueado.value
          ? BloqueoVisible.hermano
          : BloqueoVisible.ninguno;
    case null:
      return BloqueoVisible.ninguno;
  }
}

bool _hayBloqueo() => _bloqueoVisible() != BloqueoVisible.ninguno;

/// La app se compiló con una dirección de la API sin HTTPS: no arranca.
class ConexionInsegura extends StatelessWidget {
  const ConexionInsegura({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(28),
              child: Text(
                'Esta versión de la app no usa una conexión segura (HTTPS) '
                'con el servidor, así que no se abre para proteger tus datos. '
                'Instala la versión oficial de AIENC.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, height: 1.5),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AdminApp extends StatefulWidget {
  const AdminApp({super.key});

  @override
  State<AdminApp> createState() => _AdminAppState();
}

class _AdminAppState extends State<AdminApp> with WidgetsBindingObserver {
  late final GoRouter _router;
  late final AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSub;

  /// Momento en que la app pasó a segundo plano. Se usa para exigir
  /// re-autenticación local si vuelve tras más de [_inactivityThreshold].
  DateTime? _pausedAt;

  /// Tiempo fuera de la app tras el cual el modo administración pide el PIN o
  /// la huella. Se elige en Ajustes, con dos minutos como máximo.
  Duration get _inactivityThreshold =>
      Duration(seconds: Ajustes.I.adminBloqueoTras);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Locator.theme.addListener(_onThemeChanged);
    Ajustes.I.addListener(_onAjustesChanged);
    _modoAnterior = Locator.modo.mode;
    Locator.modo.addListener(_onModoChanged);
    // El bloqueo del hermano se pinta en la capa de arriba (ver build).
    BloqueoHermanos.I.pantallaEnCapa = true;
    _router = buildRouter();
    _appLinks = AppLinks();

    // Capturas y vista previa de Recientes: ver PantallaSegura.
    PantallaSegura.politica = _pantallaPrivada;
    for (final l in _cambiosDePantalla) {
      l.addListener(PantallaSegura.aplicar);
    }
    PantallaSegura.aplicar();

    // Un enlace que llegó mientras había un bloqueo o la sesión arrancaba se
    // aplica cuando se pueda (ver _handleDeepLink).
    for (final l in _cambiosDeBloqueo) {
      l.addListener(_consumePendingLink);
    }

    // Enlace inicial (la app se abrió con un enlace de invitación).
    _appLinks.getInitialLink().then((uri) {
      if (uri != null) _handleDeepLink(uri);
    });
    // Deep link entrante mientras la app está corriendo. Se guarda la
    // suscripción para poder cancelarla: sin eso, un remontaje del widget raíz
    // dejaría dos escuchas activas y cada enlace se procesaría por duplicado.
    _linkSub = _appLinks.uriLinkStream.listen(_handleDeepLink);
  }

  @override
  void dispose() {
    _linkSub?.cancel();
    Locator.theme.removeListener(_onThemeChanged);
    Ajustes.I.removeListener(_onAjustesChanged);
    Locator.modo.removeListener(_onModoChanged);
    for (final l in _cambiosDePantalla) {
      l.removeListener(PantallaSegura.aplicar);
    }
    for (final l in _cambiosDeBloqueo) {
      l.removeListener(_consumePendingLink);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Lo que puede poner o quitar un bloqueo.
  List<Listenable> get _cambiosDeBloqueo => [
    Locator.authState,
    Locator.modo,
    BloqueoHermanos.I.bloqueado,
  ];

  /// Lo que cambia si la pantalla debe protegerse de capturas.
  List<Listenable> get _cambiosDePantalla => [
    ..._cambiosDeBloqueo,
    _router.routerDelegate,
  ];

  /// Modo administración: siempre protegida. Modo hermano: en los chats y
  /// pantallas privadas, y mientras está el bloqueo.
  bool _pantallaPrivada() {
    if (Locator.modo.mode != AppMode.member) return true;
    if (BloqueoHermanos.I.bloqueado.value) return true;
    try {
      return rutaPrivadaDelHermano(_router.state.uri.path);
    } catch (_) {
      return true;
    }
  }

  AppMode? _modoAnterior;

  /// Al volver al modo administración desde el del hermano, la sesión de
  /// administración pudo quedar "autenticada" en memoria: hasta que el
  /// arranque decida (y pida el PIN o la huella), no se muestra el panel.
  void _onModoChanged() {
    final modo = Locator.modo.mode;
    if (modo == AppMode.admin && _modoAnterior != AppMode.admin) {
      Locator.authState.prepararEntrada();
    }
    _modoAnterior = modo;
  }

  /// El teléfono pasó de claro a oscuro o al revés (tema automático).
  @override
  void didChangePlatformBrightness() {
    Locator.theme.brilloCambio();
  }

  /// Letra en negrita o animaciones: se vuelve a pintar todo.
  void _onAjustesChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // Se guarda solo la PRIMERA salida. Al volver, Android pasa otra vez
      // por "hidden" justo antes de "resumed"; antes eso reiniciaba la hora
      // y el bloqueo por inactividad nunca llegaba a activarse.
      _pausedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      if (Locator.modo.mode == AppMode.member) {
        Locator.member.refreshUnread();
      }
      final pausedAt = _pausedAt;
      _pausedAt = null;
      if (pausedAt != null &&
          DateTime.now().difference(pausedAt) >= _inactivityThreshold) {
        // Volvió tras >2 min fuera: exigir re-autenticación local.
        if (Locator.modo.mode == AppMode.admin) {
          Locator.authState.lockForInactivity();
        }
      }
      // Trae permisos e iglesias al día (como mucho una vez por minuto). En
      // modo hermano la sesión de administración no se toca.
      if (Locator.modo.mode == AppMode.admin) {
        Locator.authState.refrescarSesion();
      }
    }
  }

  /// Enlace recibido antes de que terminara el arranque o con un bloqueo
  /// puesto. Ver [_handleDeepLink].
  DestinoEnlace? _pendingLink;

  /// Mientras la sesión arranca, el router manda CUALQUIER ruta a /splash: si
  /// navegáramos ahora, el destino con el token se perdería. Con un bloqueo
  /// puesto (administración o hermano) tampoco se navega: se aplica al
  /// desbloquear.
  bool _debeEsperarEnlace() {
    if (_hayBloqueo()) return true;
    final fase = Locator.authState.phase;
    return Locator.modo.mode != AppMode.member &&
        (fase == AuthPhase.loading || fase == AuthPhase.locked);
  }

  void _handleDeepLink(Uri uri) {
    // Solo enlaces de AIENC: aiencadmin://... o https://<sitio>/admin/invite/.
    // El token de invitación se trata como no confiable (otra app pudo abrir
    // el enlace): la pantalla de invitación pide confirmar antes de seguir.
    final destino = destinoDeEnlace(uri, sitioWeb: AppConfig.webBaseUrl);
    if (destino == null) return;
    if (_debeEsperarEnlace()) {
      _pendingLink = destino;
      return;
    }
    _navigateForLink(destino);
  }

  void _consumePendingLink() {
    final destino = _pendingLink;
    if (destino == null || _debeEsperarEnlace()) return;
    _pendingLink = null;
    _navigateForLink(destino);
  }

  void _navigateForLink(DestinoEnlace destino) {
    switch (destino) {
      case AbrirInvitacion(:final token):
        _router.go('/invite?token=${Uri.encodeQueryComponent(token)}');
      case AbrirApp():
        _router.go('/');
    }
  }

  /// Cambio de tonalidad. Los colores de GemPalette no son constantes ni
  /// dependen del Theme, así que se marca para reconstruir todo el árbol
  /// (como hace un hot reload): cada pantalla se vuelve a pintar con la nueva
  /// tonalidad sin perder su estado ni la navegación.
  void _onThemeChanged() {
    setState(() {});
    void reconstruir(Element el) {
      el.markNeedsBuild();
      el.visitChildren(reconstruir);
    }

    (context as Element).visitChildren(reconstruir);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'AIENC',
      debugShowCheckedModeBanner: false,
      // Personalización del hermano y, con el amanecer encendido, textos
      // apagados más firmes.
      theme: AppTheme.build(Locator.theme.colorsFor(Brightness.light)),
      darkTheme: AppTheme.build(Locator.theme.colorsFor(Brightness.dark)),
      // Avisos de toda la app: los fallos de lo que se guardaba por detrás se
      // anuncian aunque la pantalla que lo pidió ya se haya cerrado.
      scaffoldMessengerKey: Sincronia.avisos,
      // Tamaño y grosor de letra y animaciones elegidos en Apariencia, y el
      // indicador de la esquina encima de todas las pantallas.
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final escala = Locator.theme.escalaTexto;
        final ajustes = Ajustes.I;
        return MediaQuery(
          data: mq.copyWith(
            textScaler: escala == 1.0
                ? mq.textScaler
                : TextScaler.linear(mq.textScaler.scale(1) * escala),
            boldText: mq.boldText || ajustes.negrita,
            disableAnimations:
                mq.disableAnimations || ajustes.reducirAnimaciones,
          ),
          // Los bloqueos van ENCIMA del navegador: ningún diálogo, hoja,
          // aviso o pantalla que se abra mientras tanto puede taparlos.
          child: CapaDeBloqueo(
            escuchar: _cambiosDeBloqueo,
            cual: _bloqueoVisible,
            pantalla: (cual) => cual == BloqueoVisible.hermano
                ? PantallaBloqueoHermanos(control: BloqueoHermanos.I)
                : const LockScreen(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                child ?? const SizedBox.shrink(),
                const IndicadorSincronia(),
              ],
            ),
          ),
        );
      },
      themeMode: Locator.theme.mode,
      // El cambio es inmediato: si el Theme se animara, una parte de la
      // pantalla fundiría colores y otra (GemPalette) saltaría de golpe.
      themeAnimationDuration: Duration.zero,
      routerConfig: _router,
      // Forzamos español-Colombia en TODA la UI del sistema (date pickers,
      // diálogos, tooltips de Material, mensajes de accesibilidad, etc.).
      // Sin esto, los componentes del SDK salen en inglés cuando el idioma
      // del dispositivo es inglés u otro.
      locale: const Locale('es', 'CO'),
      supportedLocales: const [
        Locale('es', 'CO'),
        Locale('es'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
    );
  }
}
