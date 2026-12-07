import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../features/auth/welcome_screen.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/invite_screen.dart';
import '../features/auth/reauth_screen.dart';
import '../features/auth/setup_lock_screen.dart';
import '../features/churches/church_edit_screen.dart';
import '../features/members/admin_members_screen.dart';
import '../features/monitoring/monitoring_admin_screen.dart';
import '../features/monitoring/monitoring_screen.dart';
import '../features/reports/new_report_screen.dart';
import '../features/shell/home_shell.dart';
import 'theme/gem_palette.dart';
import 'state/auth_state.dart';
import 'state/locator.dart';
import '../member/member_session.dart';
import '../member/screens/entrada.dart';
import '../member/screens/member_routes.dart';

/// Página con transición fade + slide-up suave. Da el "flujo" cinematográfico
/// al moverse entre pantallas sin alterar el destino ni la lógica del router.
/// Respeta MediaQuery.disableAnimations (accesibilidad).
CustomTransitionPage<void> _page(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 320),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    transitionsBuilder: (context, animation, secondary, child) {
      final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
      if (reduce) return child;

      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.018),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Navegador de toda la app. Sirve para abrir una pantalla desde un aviso
/// (por ejemplo, "Revisar" cuando algo que se guardaba por detrás falló y la
/// pantalla que lo pidió ya se cerró).
final GlobalKey<NavigatorState> navegadorRaiz = GlobalKey<NavigatorState>();

GoRouter buildRouter() {
  return GoRouter(
    navigatorKey: navegadorRaiz,
    initialLocation: '/',
    refreshListenable: Listenable.merge([
      Locator.authState,
      Locator.member,
      Locator.modo,
    ]),
    redirect: (context, state) {
      final loc = state.matchedLocation;
      final modo = Locator.modo.mode;
      // Primera vez: elegir cómo se entra.
      if (modo == null) return loc == '/modo' ? null : '/modo';
      if (loc == '/modo') return modo == AppMode.member ? '/m' : '/';
      if (modo == AppMode.member) return _redirectMember(loc);
      if (loc == '/m' || loc.startsWith('/m/')) return '/';

      final phase = Locator.authState.phase;

      // Splash mientras bootstrap corre.
      if (phase == AuthPhase.loading) return '/splash';

      // Sin sesión: sólo accesibles welcome/login/invite/splash.
      if (phase == AuthPhase.signedOut) {
        final allowed = {'/welcome', '/login', '/invite', '/splash'};
        if (allowed.contains(loc)) return null;
        return '/welcome';
      }

      // Locked: la pantalla de bloqueo va en la capa de main.dart, ENCIMA del
      // navegador (nada que se abra después puede taparla). Si se bloqueó por
      // inactividad con todo abierto, lo de abajo se queda como estaba (tapado
      // y sin recibir toques). En un arranque, debajo solo va /lock, una
      // pantalla vacía: el panel no se construye ni pide datos sin desbloquear.
      if (phase == AuthPhase.locked) {
        if (Locator.authState.lockedInPlace) return null;
        if (loc == '/lock') return null;
        return '/lock';
      }

      // Falta confirmar la contraseña de la cuenta: forzar /reauth.
      if (phase == AuthPhase.needsPassword) {
        if (loc == '/reauth') return null;
        return '/reauth';
      }

      // Authenticated: prohibir pantallas de auth.
      final authPaths = {
        '/welcome',
        '/login',
        '/invite',
        '/splash',
        '/lock',
        '/reauth',
      };
      if (authPaths.contains(loc)) return '/';
      return null;
    },
    routes: [
      GoRoute(
        path: '/modo',
        pageBuilder: (_, state) => _page(state, const ModeSelectScreen()),
      ),
      ...memberRoutes(_page),
      GoRoute(
        path: '/splash',
        pageBuilder: (_, state) => _page(state, const _Splash()),
      ),
      GoRoute(
        path: '/welcome',
        pageBuilder: (_, state) => _page(state, const WelcomeScreen()),
      ),
      GoRoute(
        path: '/login',
        pageBuilder: (_, state) => _page(state, const LoginScreen()),
      ),
      GoRoute(
        path: '/invite',
        pageBuilder: (context, state) {
          final token = state.uri.queryParameters['token'];
          return _page(state, InviteScreen(initialToken: token));
        },
      ),
      GoRoute(
        path: '/lock',
        pageBuilder: (_, state) => _page(state, const _FondoBloqueado()),
      ),
      GoRoute(
        path: '/reauth',
        pageBuilder: (_, state) => _page(state, const ReauthScreen()),
      ),
      GoRoute(
        path: '/setup-lock',
        pageBuilder: (_, state) => _page(state, const SetupLockScreen()),
      ),
      GoRoute(
        path: '/',
        pageBuilder: (_, state) => _page(state, const HomeShell()),
      ),
      GoRoute(
        path: '/hermanos',
        pageBuilder: (_, state) => _page(state, const AdminMembersScreen()),
      ),
      GoRoute(
        path: '/reports/new',
        pageBuilder: (_, state) => _page(state, const NewReportScreen()),
      ),
      // Monitoreo de administradores (solo el dispositivo principal; la API
      // responde 403 a cualquier otro y la pantalla lo muestra).
      GoRoute(
        path: '/monitoring',
        pageBuilder: (_, state) => _page(state, const MonitoringScreen()),
      ),
      GoRoute(
        path: '/monitoring/:id',
        pageBuilder: (_, state) => _page(
          state,
          MonitoringAdminScreen(
            adminId: state.pathParameters['id']!,
            nombre: state.extra is String ? state.extra as String : null,
          ),
        ),
      ),
      GoRoute(
        path: '/churches/:id/edit',
        pageBuilder: (_, state) => _page(
          state,
          ChurchEditScreen(churchId: state.pathParameters['id']!),
        ),
      ),
    ],
  );
}

/// Adónde va el modo feligrés según el estado de la cuenta.
String? _redirectMember(String loc) {
  final ph = Locator.member.phase;
  const entrada = {'/m/entrar', '/m/registro'};
  switch (ph) {
    case MemberPhase.loading:
      return loc == '/splash' ? null : '/splash';
    case MemberPhase.signedOut:
      return entrada.contains(loc) ? null : '/m/entrar';
    case MemberPhase.pending:
      return loc == '/m/pendiente' ? null : '/m/pendiente';
    case MemberPhase.mustChangePassword:
      return loc == '/m/cambiar-clave' ? null : '/m/cambiar-clave';
    case MemberPhase.active:
      final dentro = loc == '/m' || loc.startsWith('/m/');
      if (!dentro ||
          entrada.contains(loc) ||
          loc == '/m/pendiente' ||
          loc == '/m/cambiar-clave') {
        return '/m';
      }
      return null;
  }
}

/// Lo que queda debajo de la pantalla de bloqueo en un arranque: solo fondo.
class _FondoBloqueado extends StatelessWidget {
  const _FondoBloqueado();

  @override
  Widget build(BuildContext context) => ColoredBox(
    key: const ValueKey('fondo-bloqueado'),
    color: GemPalette.background,
  );
}

/// Splash con marca: logo "A" sobre gradiente de gemas + loader sutil.
class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                gradient: GemPalette.primaryGradient,
                borderRadius: BorderRadius.circular(26),
                boxShadow: [
                  BoxShadow(
                    color: GemPalette.sapphire.withValues(alpha: 0.4),
                    blurRadius: 28,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: const Text(
                'A',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 46,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1,
                ),
              ),
            ),
            const SizedBox(height: 28),
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                valueColor: AlwaysStoppedAnimation(GemPalette.emerald),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
