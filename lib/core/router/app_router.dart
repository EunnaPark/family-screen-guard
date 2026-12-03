import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/screens/login_screen.dart';
import '../../features/child/child_home_screen.dart';
import '../../features/child/child_setup_screen.dart';
import '../../features/dashboard/screens/dashboard_screen.dart';
import '../../features/device/device_screen.dart';
import '../services/auth_service.dart';
import '../services/device_identity_service.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final authState = ref.watch(authStateProvider);
  final identity = ref.watch(deviceIdentityServiceProvider);

  return GoRouter(
    initialLocation: '/login',
    redirect: (context, state) {
      final loc = state.matchedLocation;

      // 아이 기기로 등록된 경우: 항상 아이 홈으로
      if (identity.isChildDevice) {
        if (loc == '/child/home') return null;
        return '/child/home';
      }

      // 아이 기기 등록 화면은 누구나 접근 가능
      if (loc == '/child/setup') return null;

      // 일반 인증 흐름
      // The child phone's anonymous session is not a parent login.
      final user = authState.valueOrNull;
      final isLoggedIn = user != null && !user.isAnonymous;
      if (!isLoggedIn && loc != '/login') return '/login';
      if (isLoggedIn && loc == '/login') return '/dashboard';
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
      GoRoute(path: '/dashboard', builder: (_, __) => const DashboardScreen()),
      GoRoute(
        path: '/device/:id',
        builder: (_, state) =>
            DeviceScreen(deviceId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/child/setup',
        builder: (_, __) => const ChildSetupScreen(),
      ),
      GoRoute(
        path: '/child/home',
        builder: (_, __) => const ChildHomeScreen(),
      ),
    ],
  );
});
