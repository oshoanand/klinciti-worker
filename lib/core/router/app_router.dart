import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/auth/presentation/auth_screen.dart';
import '../../features/auth/providers/auth_provider.dart';
import '../../features/chat/data/models/chat_session_model.dart';
import '../../features/chat/presentation/screens/chat_detail_screen.dart';
import '../../features/chat/presentation/screens/chat_inbox_screen.dart';
import '../../features/home/presentation/home_screen.dart';
import '../../features/jobs/presentation/job_dashboard_screen.dart';
import '../../features/jobs/presentation/job_detail_screen.dart';
import '../../features/jobs/presentation/job_list_screen.dart';
import '../../features/notifications/presentation/notifications_screen.dart';
import '../../features/onboarding/onboarding_screen.dart';
import '../../features/payments/presentation/linked_cards_screen.dart';
import '../../features/payments/presentation/transactions_screen.dart';
import '../../features/profile/presentation/profile_edit_screen.dart';
import '../../features/registration/presentation/onboarding_resolver_screen.dart';
import '../../features/registration/presentation/pending_review_screen.dart';
import '../../features/registration/presentation/rejected_screen.dart';
import '../../features/registration/presentation/step2_screen.dart';
import '../../features/registration/presentation/step3_screen.dart';
import '../../features/registration/presentation/step4_screen.dart';
import '../../features/wallet/presentation/worker_wallet_screen.dart';
import '../../shared/layouts/main_scaffold.dart';
import 'route_names.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

const _registrationRoutes = <String>[
  AppRoutes.workerResolve,
  AppRoutes.workerStep2,
  AppRoutes.workerStep3,
  AppRoutes.workerStep4,
  AppRoutes.workerPendingReview,
  AppRoutes.workerRejected,
];

const _restrictedPrefixes = <String>[
  AppRoutes.jobDashboard,
  AppRoutes.jobList,
  AppRoutes.jobDetail,
  '/jobs',
  AppRoutes.chatList,
  AppRoutes.chatDetail,
  AppRoutes.notifications,
  AppRoutes.profileEdit,
  AppRoutes.support,
  AppRoutes.workerWallet,
  AppRoutes.paymentMethods,
  AppRoutes.workerTransactions,
  ..._registrationRoutes,
];

String _extractUserId(UserMap? user) {
  if (user == null) return '';
  return (user['id'] ?? user['user_id'] ?? user['userId'] ?? '')
      .toString()
      .trim();
}

bool _matchesRoutePrefix(String location, String prefix) {
  return location == prefix || location.startsWith('$prefix/');
}

bool _isRestrictedLocation(String location) {
  return _restrictedPrefixes.any((p) => _matchesRoutePrefix(location, p));
}

bool _isRegistrationLocation(String location) {
  return _registrationRoutes.any((r) => _matchesRoutePrefix(location, r));
}

/// Validates `?from=` redirect targets to prevent open redirects or auth/onboarding loops.
String? _sanitizeFromRedirect(String? rawFrom) {
  if (rawFrom == null) return null;
  final trimmed = rawFrom.trim();
  if (trimmed.isEmpty ||
      !trimmed.startsWith('/') ||
      trimmed.startsWith('//') ||
      trimmed.contains('\\')) {
    return null;
  }

  final parsed = Uri.tryParse(trimmed);
  if (parsed == null || parsed.hasScheme || parsed.host.isNotEmpty) {
    return null;
  }

  final path = parsed.path;
  if (path.split('/').contains('..')) {
    return null;
  }

  if (_matchesRoutePrefix(path, AppRoutes.login) ||
      _matchesRoutePrefix(path, AppRoutes.onboarding)) {
    return null;
  }

  // Approved workers should not be bounced back into onboarding steps via stale `?from=`
  if (_isRegistrationLocation(path) &&
      !_matchesRoutePrefix(path, AppRoutes.workerStep4)) {
    return null;
  }

  return parsed.hasQuery ? '$path?${parsed.query}' : path;
}

/// Notifies GoRouter to re-evaluate `redirect` when onboarding, auth, user ID,
/// or worker moderation status changes without destroying the navigation stack.
class _RouterRefreshNotifier extends ChangeNotifier {
  final List<ProviderSubscription<dynamic>> _subscriptions = [];

  _RouterRefreshNotifier(Ref ref) {
    _subscriptions.addAll([
      ref.listen<bool?>(
        hasSeenOnboardingProvider,
        (_, __) => notifyListeners(),
      ),
      ref.listen<bool>(isAuthenticatedProvider, (_, __) => notifyListeners()),
      ref.listen<String>(
        workerModerationStatusProvider,
        (_, __) => notifyListeners(),
      ),
      ref.listen<bool>(
        requiresWorkerOnboardingProvider,
        (_, __) => notifyListeners(),
      ),
      ref.listen<UserMap?>(currentUserProvider, (prev, next) {
        final prevId = _extractUserId(prev);
        final nextId = _extractUserId(next);
        final prevAuth = prev?['auth_status'] ?? prev?['authStatus'];
        final nextAuth = next?['auth_status'] ?? next?['authStatus'];
        final prevStep = prev?['onboardingStep'];
        final nextStep = next?['onboardingStep'];

        if (prevId != nextId || prevAuth != nextAuth || prevStep != nextStep) {
          notifyListeners();
        }
      }),
    ]);
  }

  @override
  void dispose() {
    for (final sub in _subscriptions) {
      sub.close();
    }
    _subscriptions.clear();
    super.dispose();
  }
}

String? _evaluateRedirect(
  Ref ref,
  GoRouterState state,
  bool hasSeenOnboarding,
) {
  final location = state.matchedLocation;
  final fullUri = state.uri.toString();

  // 1. Show intro onboarding on very first launch
  if (!hasSeenOnboarding && location != AppRoutes.onboarding) {
    return AppRoutes.onboarding;
  }

  // Prevent returning to intro onboarding once completed
  if (hasSeenOnboarding && location == AppRoutes.onboarding) {
    return AppRoutes.home;
  }

  final isAuthenticated = ref.read(isAuthenticatedProvider);
  final currentUser = ref.read(currentUserProvider);
  final hasValidSession =
      isAuthenticated && _extractUserId(currentUser).isNotEmpty;

  // 2. Protect restricted routes when unauthenticated (preserve deep link)
  if (_isRestrictedLocation(location) && !hasValidSession) {
    final encodedFrom = Uri.encodeComponent(fullUri);
    return '${AppRoutes.login}?from=$encodedFrom';
  }

  // 3. Authenticated user routing & onboarding/moderation/account-status guard
  if (hasValidSession && currentUser != null) {
    final modStatus = ref.read(workerModerationStatusProvider);
    final needsOnboarding = ref.read(requiresWorkerOnboardingProvider);
    final authStatus =
        (currentUser['authStatus'] ?? currentUser['auth_status'] ?? 'ACTIVE')
            .toString()
            .trim()
            .toUpperCase();

    final isAccountRestricted =
        authStatus == 'BLOCKED' || authStatus == 'PENDING';
    final isUnapprovedWorker =
        modStatus != 'APPROVED' || needsOnboarding || isAccountRestricted;

    // Already signed in and sitting on /login -> restore safe deep link or enter app
    if (location == AppRoutes.login) {
      if (isUnapprovedWorker) return AppRoutes.workerResolve;
      final safeFrom = _sanitizeFromRedirect(state.uri.queryParameters['from']);
      return safeFrom ?? AppRoutes.home;
    }

    // Approved live by admin while on a registration/review screen -> enter app.
    // Step 4 remains accessible so approved workers can edit payout/INN details.
    if (!isUnapprovedWorker &&
        _isRegistrationLocation(location) &&
        !_matchesRoutePrefix(location, AppRoutes.workerStep4)) {
      return AppRoutes.home;
    }

    // Unapproved or blocked workers can only access registration, support, and chat detail
    final isAllowedForUnapproved =
        _isRegistrationLocation(location) ||
        _matchesRoutePrefix(location, AppRoutes.support) ||
        _matchesRoutePrefix(location, AppRoutes.chatDetail);

    if (isUnapprovedWorker && !isAllowedForUnapproved) {
      return AppRoutes.workerResolve;
    }
  }

  return null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = _RouterRefreshNotifier(ref);

  Future<bool>? inFlightOnboardingRead;

  Future<bool> resolveHasSeenOnboarding() {
    final cached = ref.read(hasSeenOnboardingProvider);
    if (cached != null) return Future<bool>.value(cached);

    return inFlightOnboardingRead ??= SharedPreferences.getInstance()
        .then<bool>((prefs) {
          // First launch has no key yet -> strictly false (must show OnboardingScreen)
          final seen = prefs.getBool(kHasSeenOnboardingKey) ?? false;
          ref.read(hasSeenOnboardingProvider.notifier).state = seen;
          return seen;
        })
        .catchError((Object _) {
          // Only fall back to true if SharedPreferences itself failed to open
          ref.read(hasSeenOnboardingProvider.notifier).state = true;
          return true;
        })
        .whenComplete(() {
          inFlightOnboardingRead = null;
        });
  }

  final initialSeen = ref.read(hasSeenOnboardingProvider);

  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: initialSeen == false
        ? AppRoutes.onboarding
        : AppRoutes.home,
    refreshListenable: refreshNotifier,

    redirect: (context, state) {
      final cachedSeen = ref.read(hasSeenOnboardingProvider);
      if (cachedSeen != null) {
        return _evaluateRedirect(ref, state, cachedSeen);
      }

      return resolveHasSeenOnboarding().then(
        (hasSeen) => _evaluateRedirect(ref, state, hasSeen),
      );
    },

    errorBuilder: (context, state) => _WorkerRouteNotFoundScreen(
      uri: state.uri.toString(),
      isAuthenticated: ref.read(isAuthenticatedProvider),
    ),

    routes: [
      // ==========================================
      // BOTTOM NAVIGATION SHELL (TABS 0, 1, 2)
      // Native IndexedStack avoids FadeTransition saveLayer ANRs on Android
      // ==========================================
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return MainScaffold(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.home,
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.jobDashboard,
                builder: (context, state) => const JobDashboardScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.chatList,
                builder: (context, state) => const ChatInboxScreen(),
              ),
            ],
          ),
        ],
      ),

      // ==========================================
      // JOBS FLOW PUSH ROUTES (LIST & DETAIL)
      // ==========================================
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.jobList,
        builder: (context, state) {
          final status = (state.uri.queryParameters['status'] ?? 'ACCEPTED')
              .trim()
              .toUpperCase();
          return JobListScreen(status: status.isEmpty ? 'ACCEPTED' : status);
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '${AppRoutes.jobDetail}/:id',
        builder: (context, state) {
          final jobId = (state.pathParameters['id'] ?? '').trim();
          if (jobId.isEmpty) {
            return _WorkerRouteNotFoundScreen(
              uri: state.uri.toString(),
              isAuthenticated: ref.read(isAuthenticatedProvider),
            );
          }
          return JobDetailScreen(jobId: jobId);
        },
      ),

      // ==========================================
      // FINANCES, CARDS & WALLET ROUTES
      // ==========================================
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.paymentMethods,
        builder: (context, state) => const LinkedCardsScreen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.workerTransactions,
        builder: (context, state) => const WorkerTransactionsScreen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.workerWallet,
        name: 'workerWallet',
        builder: (context, state) {
          return Consumer(
            builder: (context, ref, _) {
              final workerId = _extractUserId(ref.watch(currentUserProvider));
              if (workerId.isEmpty) {
                return const Scaffold(
                  backgroundColor: Color(0xFFF8FAFC),
                  body: Center(
                    child: CircularProgressIndicator(color: Color(0xFF0F172A)),
                  ),
                );
              }

              return WorkerWalletScreen(
                key: ValueKey(workerId),
                workerId: workerId,
              );
            },
          );
        },
      ),

      // ==========================================
      // CHAT DETAIL & SUPPORT ROUTES
      // ==========================================
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '${AppRoutes.chatDetail}/:sessionId',
        builder: (context, state) {
          final rawSessionId = (state.pathParameters['sessionId'] ?? '').trim();
          final query = state.uri.queryParameters;

          final extraSession = state.extra is ChatSessionModel
              ? state.extra as ChatSessionModel
              : null;
          final extraMap = state.extra is Map
              ? Map<String, dynamic>.from(state.extra as Map)
              : null;

          final resolvedSessionId = (extraSession?.id ?? rawSessionId).trim();
          if (resolvedSessionId.isEmpty) {
            return _WorkerRouteNotFoundScreen(
              uri: state.uri.toString(),
              isAuthenticated: ref.read(isAuthenticatedProvider),
            );
          }

          final resolvedPartnerId =
              (extraSession != null && extraSession.partnerId.isNotEmpty)
              ? extraSession.partnerId
              : (extraMap?['partnerId']?.toString() ??
                    query['partnerId'] ??
                    '');

          final resolvedPartnerName =
              extraSession?.partnerName ??
              extraMap?['partnerName']?.toString() ??
              query['partnerName'];

          final resolvedPartnerAvatar =
              extraSession?.partnerAvatar ??
              extraMap?['partnerAvatar']?.toString() ??
              query['partnerAvatar'];

          return ChatDetailScreen(
            sessionId: resolvedSessionId,
            partnerId: resolvedPartnerId,
            partnerName: resolvedPartnerName,
            partnerAvatar: resolvedPartnerAvatar,
            jobId: query['jobId'] ?? extraMap?['jobId']?.toString(),
            jobTitle: query['jobTitle'] ?? extraMap?['jobTitle']?.toString(),
          );
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.support,
        builder: (context, state) => const ChatDetailScreen(
          sessionId: 'new_admin',
          partnerId: 'admin',
          partnerName: 'Служба поддержки',
        ),
      ),

      // ==========================================
      // NOTIFICATIONS & PROFILE EDIT ROUTES
      // ==========================================
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.notifications,
        builder: (context, state) => const NotificationsScreen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.profileEdit,
        builder: (context, state) => const ProfileEditScreen(),
      ),

      // ==========================================
      // AUTH & WORKER ONBOARDING ROUTES
      // ==========================================
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.onboarding,
        builder: (context, state) => const OnboardingScreen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.login,
        builder: (context, state) => const AuthScreen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.workerResolve,
        builder: (context, state) => const OnboardingResolverScreen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.workerStep2,
        builder: (context, state) => const Step2Screen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.workerStep3,
        builder: (context, state) => const Step3Screen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.workerStep4,
        builder: (context, state) => const Step4Screen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.workerPendingReview,
        builder: (context, state) => const PendingReviewScreen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.workerRejected,
        builder: (context, state) {
          final reason = state.extra is String ? state.extra as String : null;
          return RejectedScreen(initialReason: reason);
        },
      ),
    ],
  );

  ref.onDispose(() {
    router.dispose();
    refreshNotifier.dispose();
  });

  return router;
});

class _WorkerRouteNotFoundScreen extends StatelessWidget {
  final String uri;
  final bool isAuthenticated;

  const _WorkerRouteNotFoundScreen({
    required this.uri,
    required this.isAuthenticated,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        title: const Text('Страница не найдена'),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.explore_off_outlined,
                size: 52,
                color: Color(0xFF94A3B8),
              ),
              const SizedBox(height: 14),
              const Text(
                'Маршрут не найден',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                kDebugMode ? uri : 'Запрошенная страница недоступна.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
              ),
              const SizedBox(height: 20),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF0F172A),
                ),
                onPressed: () => context.go(
                  isAuthenticated ? AppRoutes.home : AppRoutes.login,
                ),
                child: Text(isAuthenticated ? 'На главную' : 'Ко входу'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
