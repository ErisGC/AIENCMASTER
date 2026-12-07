import 'package:package_info_plus/package_info_plus.dart';

import '../ajustes/ajustes_app.dart';
import '../sync/cache_local.dart';
import '../api/api_client.dart';
import '../config/app_config.dart';
import '../services/auth_service.dart';
import '../services/data_services.dart';
import '../services/device_identity_service.dart';
import '../services/linked_devices_service.dart';
import '../services/local_auth_service.dart';
import '../services/monitoring_service.dart';
import '../services/stats_service.dart';
import '../theme/amanecer.dart';
import '../theme/theme_controller.dart';
import '../../member/chat/chat_engine.dart';
import '../../member/member_api.dart';
import '../../member/member_service.dart';
import '../../member/member_session.dart';
import 'auth_state.dart';

/// Locator manual. Suficiente para un MVP — evita añadir get_it/riverpod.
class Locator {
  Locator._();

  static late final AuthService auth;
  static late final DeviceIdentityService device;
  static late final LocalAuthService localAuth;
  static late final ChurchService churches;
  static late final DirectorService directors;
  static late final StudyService studies;
  static late final AnnouncementService announcements;
  static late final ReportService reports;
  static late final SecurityService security;
  static late final InvitationService invitations;
  static late final SupportService support;
  static late final EventService events;
  static late final LinkedDevicesService linkedDevices;
  static late final StatsService stats;
  static late final MonitoringService monitoring;
  static late final AuthState authState;

  /// Tonalidad clara u oscura. Se crea y carga antes que todo lo demás para
  /// que la primera pantalla ya salga con la tonalidad guardada.
  static final ThemeController theme = ThemeController();

  /// Amanecer de fondo (se carga junto con la tonalidad, antes de pintar).
  static final AmanecerController amanecer = AmanecerController(theme);

  // Modo feligrés.
  static late final MemberApi memberApi;
  static late final MemberSession member;
  static late final MemberService m;
  static late final ChatEngine chat;
  static final AppModeController modo = AppModeController();

  static Future<void> init() async {
    // La versión real se resuelve ANTES de crear el cliente HTTP, que la usa
    // en su user-agent. Antes iba escrita a mano y se quedó en 0.1 mientras la
    // app iba por la 0.3, de modo que los registros del servidor mentían sobre
    // qué versión usaba cada administrador — justo el dato que hace falta
    // cuando alguien reporta un fallo. Si la lectura falla, se sigue adelante
    // con el valor de respaldo.
    try {
      final info = await PackageInfo.fromPlatform();
      AppConfig.establecerVersion('${info.version}+${info.buildNumber}');
    } catch (_) {
      // Sin versión legible: no es motivo para impedir el arranque.
    }

    await theme.load();
    await Ajustes.I.load();
    await amanecer.load();
    AmanecerFondo.global = amanecer;

    await ApiClient.init();
    device = DeviceIdentityService();
    auth = AuthService(ApiClient.I, device);
    localAuth = LocalAuthService();
    churches = ChurchService(ApiClient.I);
    directors = DirectorService(ApiClient.I);
    studies = StudyService(ApiClient.I);
    announcements = AnnouncementService(ApiClient.I);
    reports = ReportService(ApiClient.I);
    security = SecurityService(ApiClient.I);
    invitations = InvitationService(ApiClient.I);
    support = SupportService(ApiClient.I);
    events = EventService(ApiClient.I);
    linkedDevices = LinkedDevicesService(ApiClient.I);
    stats = StatsService(ApiClient.I);
    monitoring = MonitoringService(ApiClient.I);
    authState = AuthState(auth: auth, localAuth: localAuth);

    memberApi = await MemberApi.create();
    member = MemberSession(memberApi);
    m = MemberService(memberApi);
    chat = ChatEngine(memberApi);
    // Al cerrar sesión se borran las claves y los mensajes de este teléfono,
    // y lo que recordaba de las listas.
    member.alCerrar = () => olvidarHermano(chat.olvidar, CacheLocal.hermano);
    // La memoria local de las listas va por cuenta: se abre la de quien entra.
    member.addListener(() {
      final yo = member.yo;
      if (yo != null) CacheLocal.hermano.usarCuenta(yo.id);
    });
    authState.addListener(() {
      final cuenta = authState.account;
      if (cuenta != null) CacheLocal.admin.usarCuenta(cuenta.id);
    });
    // Quien ya configuró el bloqueo de la app de administración la venía
    // usando: sigue entrando directo a ese modo.
    await modo.load(tieneAdmin: await localAuth.lockChoiceMade());
    onAdminSessionExpired = () => authState.sessionExpired();
  }

  /// Borra lo del hermano en este teléfono al cerrar su sesión: el chat
  /// cifrado ([chat]) y la memoria de las listas ([listas]). Lo segundo no
  /// depende de lo primero: si borrar el chat falla (por ejemplo, un archivo
  /// en uso), la memoria de las listas se borra igual y el error sigue su
  /// curso.
  static Future<void> olvidarHermano(
    Future<void> Function() chat,
    CacheLocal listas,
  ) async {
    try {
      await chat();
    } finally {
      await listas.olvidar();
    }
  }
}
