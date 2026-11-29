import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../core/notifications/notification_service.dart';
import '../../../core/router/route_names.dart';
import '../../../core/socket/socket_service.dart';
import '../../chat/providers/active_chat_provider.dart';
import '../data/auth_repository.dart';

typedef UserMap = Map<String, dynamic>;

// ==========================================
// 1. GLOBAL AUTH STATE
// ==========================================
final isAuthenticatedProvider = StateProvider<bool>((ref) => false);
final currentUserProvider = StateProvider<UserMap?>((ref) => null);

/// Incremented on every login, account switch, or logout so user-scoped
/// providers (chat, jobs, wallet, notifications) automatically dispose and
/// refetch without introducing circular imports.
final authSessionEpochProvider = StateProvider<int>((ref) => 0);

final workerModerationStatusProvider = Provider<String>((ref) {
  final user = ref.watch(currentUserProvider);
  return (user?['moderationStatus'] ??
          user?['moderation_status'] ??
          'INCOMPLETE')
      .toString()
      .trim()
      .toUpperCase();
});

final requiresWorkerOnboardingProvider = Provider<bool>((ref) {
  final isAuth = ref.watch(isAuthenticatedProvider);
  final user = ref.watch(currentUserProvider);
  if (!isAuth || user == null) return false;

  final modStatus = ref.watch(workerModerationStatusProvider);
  if (modStatus == 'APPROVED') return false;

  if (user['requiresOnboarding'] == true ||
      user['onboardingCompleted'] == false ||
      user['onboarding_completed'] == false) {
    return true;
  }
  return modStatus == 'INCOMPLETE';
});

// ==========================================
// 2. AUTH CONTROLLER PROVIDER
// ==========================================
final authControllerProvider = Provider<AuthController>((ref) {
  final controller = AuthController(
    ref.watch(apiClientProvider),
    ref.watch(authRepositoryProvider),
    ref,
  );

  // Auto-persist direct mutations to `currentUserProvider` from onboarding/profile screens
  ref.listen<UserMap?>(currentUserProvider, (previous, next) {
    if (next != null) {
      unawaited(controller.persistUserDataSilently(next));
    }
  });

  return controller;
});

// ==========================================
// 3. AUTH CONTROLLER IMPLEMENTATION (WORKER APP)
// ==========================================
class AuthController {
  static const String _jwtKey = StorageKeys.jwtToken;
  static const String _userIdKey = StorageKeys.userId;
  static const String _userDataKey = StorageKeys.userData;

  final ApiClient _api;
  final WorkerAuthRepository _repo;
  final Ref _ref;

  String? _lastPersistedUserJson;

  AuthController(this._api, this._repo, this._ref);

  void _debugLog(String message) {
    if (kDebugMode) {
      log(message, name: 'WorkerAuthController');
    }
  }

  void _bumpSessionEpoch() {
    _ref.read(authSessionEpochProvider.notifier).state++;
  }

  /// Normalizes Russian phone numbers to `7XXXXXXXXXX` or lowercases emails.
  String normalizeIdentifier(String raw) => _repo.normalizeIdentifier(raw);

  Future<void> persistUserDataSilently(UserMap userData) async {
    try {
      final encoded = jsonEncode(userData);
      if (encoded == _lastPersistedUserJson) return;
      _lastPersistedUserJson = encoded;
      await _api.storage.write(key: _userDataKey, value: encoded);
    } catch (_) {
      // Non-fatal storage error
    }
  }

  bool _isValidWorkerSessionUser(UserMap userData) {
    final activeRole = (userData['activeRole'] ?? userData['role'] ?? '')
        .toString()
        .trim()
        .toUpperCase();
    if (activeRole == kAppContext) return true;

    final rawRoles = userData['roles'];
    if (rawRoles is List) {
      final hasWorker = rawRoles.any(
        (r) => r?.toString().trim().toUpperCase() == kAppContext,
      );
      if (hasWorker && activeRole.isEmpty) return true;
    }
    return false;
  }

  // ==========================================
  // SESSION INITIALIZATION & PERSISTENCE
  // ==========================================

  Future<void> checkInitialAuth() async {
    try {
      final results = await Future.wait([
        _api.storage.read(key: _jwtKey),
        _api.storage.read(key: _userIdKey),
        _api.storage.read(key: _userDataKey),
      ]);

      final token = results[0];
      final userId = results[1];
      final userDataStr = results[2];

      if (token != null &&
          token.isNotEmpty &&
          userId != null &&
          userId.isNotEmpty &&
          userDataStr != null &&
          userDataStr.isNotEmpty) {
        final decoded = jsonDecode(userDataStr);
        if (decoded is! Map) {
          throw const FormatException('Corrupt user_data format');
        }

        final userData = Map<String, dynamic>.from(decoded);
        if (!_isValidWorkerSessionUser(userData)) {
          _debugLog(
            '⚠️ Stored session does not match $kAppContext activeRole; clearing.',
          );
          await clearSession();
          return;
        }

        _lastPersistedUserJson = userDataStr;
        _ref.read(currentUserProvider.notifier).state = userData;
        _ref.read(isAuthenticatedProvider.notifier).state = true;
        _bumpSessionEpoch();

        // Refresh live moderation/onboarding status & start FCM/Socket non-blockingly
        unawaited(_syncLiveWorkerStatus(expectedUserId: userId));
        unawaited(_initRealtimeServices(userId));
      } else {
        await clearSession();
      }
    } catch (e) {
      _debugLog('⚠️ Worker initial auth check failed, clearing session: $e');
      await clearSession();
    }
  }

  Future<void> saveAuthSession(WorkerAuthSessionResult result) async {
    final token = (result.token ?? '').trim();
    final userId = (result.userId ?? result.user?['id']?.toString() ?? '')
        .trim();

    if (token.isEmpty || userId.isEmpty) {
      throw ApiException('Сервер не вернул токен или ID пользователя');
    }

    if (result.activeRole != kAppContext) {
      throw ApiException(
        'Этот аккаунт не активирован как исполнитель. Пройдите подключение профиля исполнителя.',
        statusCode: 403,
        code: ApiException.roleNotEnabledCode,
      );
    }

    // Tear down any previous user's socket room before switching credentials
    final previousUserId = _ref.read(currentUserProvider)?['id']?.toString();
    if (previousUserId != null && previousUserId != userId) {
      _ref.read(socketServiceProvider).disconnect();
    }

    final normalizedUser = result.toNormalizedUserMap();
    final encodedUser = jsonEncode(normalizedUser);

    await Future.wait([
      _api.storage.write(key: _jwtKey, value: token),
      _api.storage.write(key: _userIdKey, value: userId),
      _api.storage.write(key: _userDataKey, value: encodedUser),
    ]);

    _lastPersistedUserJson = encodedUser;
    _ref.read(activeChatSessionProvider.notifier).state = null;
    _ref.read(currentUserProvider.notifier).state = normalizedUser;
    _ref.read(isAuthenticatedProvider.notifier).state = true;
    _bumpSessionEpoch();

    // Fetch live moderation/onboarding step right after login if available
    await _syncLiveWorkerStatus(expectedUserId: userId);
    unawaited(_initRealtimeServices(userId));
  }

  Future<void> saveSession(Map<String, dynamic> data) async {
    final result = WorkerAuthSessionResult.fromJson(data);
    await saveAuthSession(result);
  }

  Future<void> _syncLiveWorkerStatus({required String expectedUserId}) async {
    final statusData = await _repo.fetchWorkerOnboardingStatus();
    if (statusData == null) return;

    // Abort if the user logged out or switched accounts while request was in flight
    final current = _ref.read(currentUserProvider);
    if (current == null || current['id']?.toString() != expectedUserId) {
      return;
    }

    final modStatus =
        (statusData['moderationStatus'] ?? statusData['moderation_status'])
            ?.toString()
            .trim()
            .toUpperCase();
    final step = statusData['currentStep'] ?? statusData['onboardingStep'];
    final reason =
        statusData['rejectionReason'] ?? statusData['rejection_reason'];
    final onboardingCompleted =
        statusData['onboardingCompleted'] ?? statusData['onboarding_completed'];

    await updateCurrentUser({
      if (modStatus != null && modStatus.isNotEmpty) ...{
        'moderationStatus': modStatus,
        'moderation_status': modStatus,
      },
      if (onboardingCompleted is bool) ...{
        'onboardingCompleted': onboardingCompleted,
        'onboarding_completed': onboardingCompleted,
        'requiresOnboarding': !onboardingCompleted && modStatus != 'APPROVED',
      },
      if (step != null) 'onboardingStep': step,
      'rejectionReason': reason,
    });
  }

  /// Syncs Riverpod state and secure storage after profile, avatar, or INN/payout edits.
  Future<void> updateCurrentUser(Map<String, dynamic> updatedFields) async {
    final current = _ref.read(currentUserProvider);
    if (current == null) return;

    final merged = <String, dynamic>{...current, ...updatedFields};
    final encoded = jsonEncode(merged);

    _lastPersistedUserJson = encoded;
    _ref.read(currentUserProvider.notifier).state = merged;
    await _api.storage.write(key: _userDataKey, value: encoded);
  }

  // ==========================================
  // AUTH, REGISTRATION & OTP FLOWS
  // ==========================================

  /// Returns `true` when authenticated immediately, or `false` when OTP verification is required.
  /// Throws `ApiException` with `isRoleNotEnabled == true` if a Customer-only user logs in.
  Future<bool> login(String identifier, String password) async {
    final result = await _repo.login(
      identifier: identifier,
      password: password,
    );

    if (result.needsVerification || !result.isAuthenticated) {
      return false;
    }

    await saveAuthSession(result);
    return true;
  }

  Future<WorkerRegisterResult> register({
    required String identifier,
    required String password,
    required String firstName,
    required String lastName,
    String middleName = '',
    bool termsAccepted = true,
  }) {
    return _repo.register(
      identifier: identifier,
      password: password,
      firstName: firstName,
      lastName: lastName,
      middleName: middleName,
      termsAccepted: termsAccepted,
    );
  }

  Future<void> verifyOtp(
    String identifier,
    String otp,
    String contextStr,
  ) async {
    final validContext = _repo.normalizeOtpContext(contextStr);
    final result = await _repo.verifyOtp(
      identifier: identifier,
      otp: otp,
      contextStr: validContext,
    );

    if (validContext == 'RESET') return;

    await saveAuthSession(result);
  }

  Future<OtpDispatchResult> resendOtp({
    required String identifier,
    required String contextStr,
  }) {
    return _repo.resendOtp(identifier: identifier, contextStr: contextStr);
  }

  Future<String> forgotPassword(String identifier) {
    return _repo.forgotPassword(identifier);
  }

  Future<String> resetPassword(
    String identifier,
    String otp,
    String newPassword,
  ) {
    return _repo.resetPassword(
      identifier: identifier,
      otp: otp,
      newPassword: newPassword,
    );
  }

  // ==========================================
  // LOGOUT & TEARDOWN
  // ==========================================

  Future<void> logout(BuildContext context) async {
    try {
      final currentUser = _ref.read(currentUserProvider);
      final notifService = _ref.read(notificationServiceProvider);

      await notifService.unregisterTokenOnLogout();

      final mobile = currentUser?['mobile']?.toString();
      if (mobile != null && mobile.isNotEmpty) {
        await notifService.unsubscribeFromTopics(mobile);
      }
    } catch (e) {
      _debugLog('⚠️ Worker FCM logout cleanup error (ignored): $e');
    } finally {
      await clearSession();

      if (context.mounted) {
        context.go(AppRoutes.login);
      }
    }
  }

  /// Context-free local teardown (usable from 401 interceptors and corrupt-storage recovery).
  Future<void> clearSession() async {
    _ref.read(socketServiceProvider).disconnect();

    await Future.wait([
      _api.storage.delete(key: _jwtKey),
      _api.storage.delete(key: _userIdKey),
      _api.storage.delete(key: _userDataKey),
    ]);

    _lastPersistedUserJson = null;
    _ref.read(activeChatSessionProvider.notifier).state = null;
    _ref.read(isAuthenticatedProvider.notifier).state = false;
    _ref.read(currentUserProvider.notifier).state = null;
    _bumpSessionEpoch();
  }

  // ==========================================
  // REAL-TIME SERVICES (DECOUPLED)
  // ==========================================

  Future<void> _initRealtimeServices(String userId) async {
    await Future.wait([
      _ref
          .read(notificationServiceProvider)
          .registerTokenAfterLogin()
          .catchError((Object e) {
            _debugLog('⚠️ Worker FCM token registration skipped: $e');
          }),
      _ref.read(socketServiceProvider).connect(userId).catchError((Object e) {
        _debugLog('⚠️ Worker Socket connection skipped: $e');
      }),
    ]);
  }
}
