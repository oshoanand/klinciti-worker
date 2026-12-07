import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';

typedef JsonMap = Map<String, dynamic>;

final authRepositoryProvider = Provider<WorkerAuthRepository>((ref) {
  return WorkerAuthRepository(ref.watch(apiClientProvider));
});

/// Typed response for `/auth/login` and `/auth/verify-otp` in the Worker App.
class WorkerAuthSessionResult {
  final String? token;
  final String activeRole;
  final List<String> roles;
  final bool needsVerification;
  final String? verificationMethod; // 'email' | 'mobile'
  final bool requiresOnboarding;
  final bool onboardingCompleted;
  final String
  moderationStatus; // 'INCOMPLETE' | 'PENDING' | 'APPROVED' | 'REJECTED'
  final String? userId;
  final String? message;
  final JsonMap? user;

  const WorkerAuthSessionResult({
    this.token,
    this.activeRole = kAppContext,
    this.roles = const [kAppContext],
    this.needsVerification = false,
    this.verificationMethod,
    this.requiresOnboarding = false,
    this.onboardingCompleted = false,
    this.moderationStatus = 'INCOMPLETE',
    this.userId,
    this.message,
    this.user,
  });

  bool get isAuthenticated =>
      !needsVerification && token != null && token!.isNotEmpty;

  bool get needsWorkerOnboarding =>
      moderationStatus != 'APPROVED' &&
      (requiresOnboarding ||
          !onboardingCompleted ||
          moderationStatus == 'INCOMPLETE');

  /// Normalized user map ready for `currentUserProvider` & secure storage.
  JsonMap toNormalizedUserMap() {
    final uid = (userId ?? user?['id']?.toString() ?? '').trim();
    final authStatus = (user?['auth_status'] ?? user?['authStatus'] ?? 'ACTIVE')
        .toString()
        .trim()
        .toUpperCase();

    return <String, dynamic>{
      ...?user,
      if (uid.isNotEmpty) 'id': uid,
      'role': activeRole,
      'activeRole': activeRole,
      'roles': roles,
      'auth_status': authStatus,
      'authStatus': authStatus,
      'moderationStatus': moderationStatus,
      'moderation_status': moderationStatus,
      'onboardingCompleted': onboardingCompleted,
      'onboarding_completed': onboardingCompleted,
      'requiresOnboarding': requiresOnboarding,
    };
  }

  factory WorkerAuthSessionResult.fromJson(JsonMap rawJson) {
    final json = rawJson['data'] is Map
        ? JsonMap.from(rawJson['data'] as Map)
        : rawJson;

    final userMap = json['user'] is Map
        ? JsonMap.from(json['user'] as Map)
        : null;

    final rawRoles = userMap?['roles'] ?? json['roles'];
    final parsedRoles = rawRoles is List
        ? rawRoles
              .map((e) => e?.toString().trim().toUpperCase() ?? '')
              .where((e) => e.isNotEmpty)
              .toList()
        : <String>[];

    final activeRole =
        (json['activeRole'] ??
                userMap?['activeRole'] ??
                userMap?['role'] ??
                json['role'] ??
                kAppContext)
            .toString()
            .trim()
            .toUpperCase();

    final moderationStatus =
        (userMap?['moderationStatus'] ??
                userMap?['moderation_status'] ??
                json['moderationStatus'] ??
                'INCOMPLETE')
            .toString()
            .trim()
            .toUpperCase();

    final bool rawOnboardingCompleted = userMap?['onboardingCompleted'] is bool
        ? userMap!['onboardingCompleted'] as bool
        : (userMap?['onboarding_completed'] is bool
              ? userMap!['onboarding_completed'] as bool
              : moderationStatus != 'INCOMPLETE');

    final bool onboardingCompleted =
        moderationStatus == 'APPROVED' || rawOnboardingCompleted;

    final bool requiresOnboarding = moderationStatus == 'APPROVED'
        ? false
        : (json['requiresOnboarding'] is bool
              ? json['requiresOnboarding'] as bool
              : !onboardingCompleted);

    final needsVerification =
        json['needsVerification'] == true ||
        json['requiresOtp'] == true ||
        userMap?['needsVerification'] == true;

    return WorkerAuthSessionResult(
      token: (json['accessToken'] ?? json['token'])?.toString().trim(),
      activeRole: activeRole,
      roles: parsedRoles.isNotEmpty ? parsedRoles : <String>[activeRole],
      needsVerification: needsVerification,
      verificationMethod: json['method']?.toString().trim(),
      requiresOnboarding: requiresOnboarding,
      onboardingCompleted: onboardingCompleted,
      moderationStatus: moderationStatus,
      userId: (userMap?['id'] ?? json['id'] ?? json['userId'])
          ?.toString()
          .trim(),
      message: json['message']?.toString(),
      user: userMap,
    );
  }
}

/// Typed response for `POST /auth/register` (brand-new worker or Customer-to-Worker upgrade).
class WorkerRegisterResult {
  final String userId;
  final String role;
  final bool isRoleUpgrade;
  final String message;

  const WorkerRegisterResult({
    required this.userId,
    required this.role,
    required this.isRoleUpgrade,
    required this.message,
  });

  factory WorkerRegisterResult.fromJson(JsonMap json) {
    return WorkerRegisterResult(
      userId: (json['userId'] ?? json['id'] ?? '').toString().trim(),
      role: (json['role'] ?? kAppContext).toString().trim().toUpperCase(),
      isRoleUpgrade: json['isRoleUpgrade'] == true,
      message:
          json['message']?.toString() ?? 'Регистрация успешна. Код отправлен.',
    );
  }
}

class OtpDispatchResult {
  final String message;
  final int cooldownSeconds;

  const OtpDispatchResult({required this.message, this.cooldownSeconds = 50});

  factory OtpDispatchResult.fromJson(JsonMap json) {
    final cd = json['cooldownSeconds'] is num
        ? (json['cooldownSeconds'] as num).toInt()
        : int.tryParse(json['cooldownSeconds']?.toString() ?? '') ?? 50;
    return OtpDispatchResult(
      message:
          json['message']?.toString() ?? 'Новый код подтверждения отправлен',
      cooldownSeconds: cd,
    );
  }
}

class WorkerAuthRepository {
  static const String appContext = kAppContext;

  /// Marks public `/auth/*` requests so `ApiClient` never attaches stale Bearer JWTs
  /// or triggers session-expiry logouts on expected 401 credential failures.
  static final Options _publicAuthOptions = Options(
    extra: const <String, dynamic>{'skipAuth': true},
  );

  final ApiClient _api;

  WorkerAuthRepository(this._api);

  JsonMap _asMap(dynamic raw) {
    if (raw is JsonMap) return raw;
    if (raw is Map) return JsonMap.from(raw);
    return <String, dynamic>{};
  }

  /// Normalizes Russian phone numbers to `7XXXXXXXXXX` or lowercases emails.
  String normalizeIdentifier(String raw) {
    final trimmed = raw.trim();
    if (trimmed.contains('@')) {
      return trimmed.toLowerCase();
    }
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 10) return '7$digits';
    if (digits.length == 11 && digits.startsWith('8')) {
      return '7${digits.substring(1)}';
    }
    return digits;
  }

  /// Strictly maps OTP context to backend Zod enum: `AUTH` | `REGISTER` | `RESET`.
  String normalizeOtpContext(String contextStr) {
    final upper = contextStr.trim().toUpperCase();
    if (upper == 'REGISTER') return 'REGISTER';
    if (upper == 'RESET') return 'RESET';
    return 'AUTH';
  }

  // ==========================================
  // 1. LOGIN & REGISTRATION
  // ==========================================

  /// POST /api/auth/login
  /// Throws `ApiException` with `isRoleNotEnabled == true` if a Customer-only
  /// account tries to sign into the Worker app.
  Future<WorkerAuthSessionResult> login({
    required String identifier,
    required String password,
  }) async {
    try {
      final response = await _api.dio.post(
        '/auth/login',
        data: {
          'identifier': normalizeIdentifier(identifier),
          'password': password,
          'appContext': appContext,
        },
        options: _publicAuthOptions,
      );
      if (response.data is! Map) {
        throw ApiException('Некорректный ответ сервера при входе');
      }
      return WorkerAuthSessionResult.fromJson(_asMap(response.data));
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// POST /api/auth/register
  /// Creates a new Worker OR initiates OTP-verified Customer-to-Worker upgrade
  /// on the same mobile/email.
  Future<WorkerRegisterResult> register({
    required String identifier,
    required String password,
    required String firstName,
    required String lastName,
    String? middleName,
    bool termsAccepted = true,
  }) async {
    try {
      final cleanMiddle = middleName?.trim();
      final response = await _api.dio.post(
        '/auth/register',
        data: {
          'identifier': normalizeIdentifier(identifier),
          'password': password,
          'firstName': firstName.trim(),
          'lastName': lastName.trim(),
          if (cleanMiddle != null && cleanMiddle.isNotEmpty)
            'middleName': cleanMiddle,
          'role': appContext,
          'appContext': appContext,
          'termsAccepted': termsAccepted,
        },
        options: _publicAuthOptions,
      );
      return WorkerRegisterResult.fromJson(_asMap(response.data));
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  // ==========================================
  // 2. OTP VERIFICATION & RESEND
  // ==========================================

  /// POST /api/auth/verify-otp
  Future<WorkerAuthSessionResult> verifyOtp({
    required String identifier,
    required String otp,
    required String contextStr,
  }) async {
    try {
      final validContext = normalizeOtpContext(contextStr);
      final response = await _api.dio.post(
        '/auth/verify-otp',
        data: {
          'identifier': normalizeIdentifier(identifier),
          'otp': otp.trim(),
          'context': validContext,
          'appContext': appContext,
        },
        options: _publicAuthOptions,
      );
      return WorkerAuthSessionResult.fromJson(_asMap(response.data));
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// POST /api/auth/resend-otp
  Future<OtpDispatchResult> resendOtp({
    required String identifier,
    required String contextStr,
  }) async {
    try {
      final validContext = normalizeOtpContext(contextStr);
      final response = await _api.dio.post(
        '/auth/resend-otp',
        data: {
          'identifier': normalizeIdentifier(identifier),
          'context': validContext,
          'appContext': appContext,
        },
        options: _publicAuthOptions,
      );
      return OtpDispatchResult.fromJson(_asMap(response.data));
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  // ==========================================
  // 3. PASSWORD RECOVERY
  // ==========================================

  /// POST /api/auth/forgot-password
  Future<String> forgotPassword(String identifier) async {
    try {
      final response = await _api.dio.post(
        '/auth/forgot-password',
        data: {'identifier': normalizeIdentifier(identifier)},
        options: _publicAuthOptions,
      );
      return _asMap(response.data)['message']?.toString() ??
          'Код для сброса пароля отправлен';
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// POST /api/auth/reset-password
  Future<String> resetPassword({
    required String identifier,
    required String otp,
    required String newPassword,
  }) async {
    try {
      final response = await _api.dio.post(
        '/auth/reset-password',
        data: {
          'identifier': normalizeIdentifier(identifier),
          'otp': otp.trim(),
          'newPassword': newPassword,
        },
        options: _publicAuthOptions,
      );
      return _asMap(response.data)['message']?.toString() ??
          'Пароль успешно изменен';
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  // ==========================================
  // 4. LIVE WORKER ONBOARDING / MODERATION SYNC
  // ==========================================

  /// GET /api/workers/onboarding/status
  /// Authenticated request (intentionally omits `_publicAuthOptions`).
  /// Returns null on transient errors so login/startup never hard-fails.
  Future<JsonMap?> fetchWorkerOnboardingStatus() async {
    try {
      final response = await _api.dio.get('/workers/onboarding/status');
      if (response.data is! Map) return null;
      final body = _asMap(response.data);
      return body['data'] is Map ? _asMap(body['data']) : body;
    } catch (_) {
      return null;
    }
  }
}
