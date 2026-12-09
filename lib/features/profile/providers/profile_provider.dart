import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../core/network/uploader_service.dart';
import '../../../shared/layouts/profile_drawer.dart';
import '../../auth/providers/auth_provider.dart';
import '../data/profile_model.dart';

typedef JsonMap = Map<String, dynamic>;

String _extractUserId(Map<String, dynamic>? user) {
  if (user == null) return '';
  return (user['id'] ?? user['user_id'] ?? user['userId'] ?? '')
      .toString()
      .trim();
}

class ProfileUpdateResult {
  final String message;
  final bool emailOtpSent;
  final bool phoneOtpSent;
  final String? pendingEmail;
  final String? pendingMobile;
  final int otpCooldownSeconds;

  const ProfileUpdateResult({
    required this.message,
    this.emailOtpSent = false,
    this.phoneOtpSent = false,
    this.pendingEmail,
    this.pendingMobile,
    this.otpCooldownSeconds = 50,
  });
}

class ContactOtpResendResult {
  final String message;
  final int cooldownSeconds;

  const ContactOtpResendResult({
    required this.message,
    this.cooldownSeconds = 50,
  });
}

// ==========================================
// 1. FETCH WORKER PROFILE PROVIDER (SESSION SCOPED)
// ==========================================
final workerProfileProvider = FutureProvider.autoDispose<WorkerProfileModel>((
  ref,
) async {
  final isAuthenticated = ref.watch(isAuthenticatedProvider);
  final userId = ref.watch(currentUserProvider.select(_extractUserId));
  ref.watch(authSessionEpochProvider);

  if (!isAuthenticated || userId.isEmpty) {
    return Completer<WorkerProfileModel>().future;
  }

  try {
    final api = ref.watch(apiClientProvider);
    final response = await api.dio.get('/workers/profile');
    final raw = response.data;
    final JsonMap map = raw is Map ? JsonMap.from(raw) : JsonMap();
    return WorkerProfileModel.fromJson(map);
  } catch (e) {
    if (e is ApiException) rethrow;
    throw ApiException.fromDioException(e);
  }
});

final customerProfileProvider = workerProfileProvider;

// ==========================================
// 2. PROFILE MUTATION NOTIFIER (All API Writes)
// ==========================================
final profileMutationProvider =
    StateNotifierProvider.autoDispose<ProfileMutationNotifier, bool>((ref) {
      ref.watch(authSessionEpochProvider);
      return ProfileMutationNotifier(ref);
    });

class ProfileMutationNotifier extends StateNotifier<bool> {
  final Ref _ref;
  bool _isVerifyingContact = false;

  ProfileMutationNotifier(this._ref) : super(false);

  /// Fetches the latest worker profile model directly for form pre-filling
  Future<WorkerProfileModel> fetchProfileForEdit() async {
    try {
      final api = _ref.read(apiClientProvider);
      final response = await api.dio.get('/workers/profile');
      final raw = response.data;
      final JsonMap map = raw is Map ? JsonMap.from(raw) : JsonMap();
      return WorkerProfileModel.fromJson(map);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// Updates worker personal, legal, banking, professional, vehicle, and category details
  Future<ProfileUpdateResult> updateProfile(JsonMap payload) async {
    if (state) {
      throw ApiException('Сохранение уже выполняется');
    }

    final startEpoch = _ref.read(authSessionEpochProvider);
    final expectedUserId = _extractUserId(_ref.read(currentUserProvider));
    final keepAliveLink = _ref.keepAlive();
    state = true;

    try {
      final api = _ref.read(apiClientProvider);
      final response = await api.dio.patch('/workers/profile', data: payload);

      final data = response.data is Map
          ? JsonMap.from(response.data as Map)
          : JsonMap();

      final bool emailOtpSent = data['emailOtpSent'] == true;
      final bool phoneOtpSent = data['phoneOtpSent'] == true;
      final String? pendingEmail = data['pendingEmail']?.toString().trim();
      final String? pendingMobile = data['pendingMobile']?.toString().trim();
      final int cooldownSeconds = data['cooldownSeconds'] is num
          ? (data['cooldownSeconds'] as num).toInt()
          : 50;

      final sameSession =
          mounted && _ref.read(authSessionEpochProvider) == startEpoch;
      if (sameSession) {
        _ref.invalidate(workerProfileProvider);

        final currentUser = _ref.read(currentUserProvider);
        if (currentUser != null &&
            (expectedUserId.isEmpty ||
                _extractUserId(currentUser) == expectedUserId)) {
          final effectiveLast = payload.containsKey('lastName')
              ? payload['lastName']
              : (currentUser['last_name'] ?? currentUser['lastName']);
          final effectiveFirst = payload.containsKey('firstName')
              ? payload['firstName']
              : (currentUser['first_name'] ?? currentUser['firstName']);
          final effectiveMiddle = payload.containsKey('middleName')
              ? payload['middleName']
              : (currentUser['middle_name'] ?? currentUser['middleName']);

          final updatedName = [effectiveLast, effectiveFirst, effectiveMiddle]
              .where((s) => s != null && s.toString().trim().isNotEmpty)
              .map((s) => s.toString().trim())
              .join(' ');

          await _ref.read(authControllerProvider).updateCurrentUser({
            if (updatedName.isNotEmpty) 'name': updatedName,
            if (payload.containsKey('firstName')) ...{
              'first_name': payload['firstName'],
              'firstName': payload['firstName'],
            },
            if (payload.containsKey('middleName')) ...{
              'middle_name': payload['middleName'],
              'middleName': payload['middleName'],
            },
            if (payload.containsKey('lastName')) ...{
              'last_name': payload['lastName'],
              'lastName': payload['lastName'],
            },
            // Only overwrite local email/mobile immediately if OTP verification is NOT pending
            if (payload.containsKey('email') && !emailOtpSent)
              'email': payload['email'],
            if (payload.containsKey('mobile') && !phoneOtpSent)
              'mobile': payload['mobile'],
            if (payload.containsKey('city')) 'city': payload['city'],
            if (payload.containsKey('address')) 'address': payload['address'],
            if (payload.containsKey('experience'))
              'experience': payload['experience'],
            if (payload.containsKey('description'))
              'description': payload['description'],
            if (payload.containsKey('legalType'))
              'legal_type': payload['legalType'],
            if (payload.containsKey('inn')) 'inn': payload['inn'],
            if (payload.containsKey('companyName'))
              'company_name': payload['companyName'],
            if (payload['image'] != null) 'image': payload['image'],
          });
        }
      }

      return ProfileUpdateResult(
        message: data['message']?.toString() ?? 'Профиль успешно сохранён',
        emailOtpSent: emailOtpSent,
        phoneOtpSent: phoneOtpSent,
        pendingEmail: pendingEmail,
        pendingMobile: pendingMobile,
        otpCooldownSeconds: cooldownSeconds,
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    } finally {
      keepAliveLink.close();
      if (mounted) state = false;
    }
  }

  /// Verify newly added/updated email or phone with `profile_otp`
  Future<String> verifyContactOtp({
    required String type, // 'EMAIL' or 'MOBILE'
    required String target,
    required String otp,
  }) async {
    if (_isVerifyingContact) {
      throw ApiException('Проверка кода уже выполняется');
    }

    final normalizedType = type.trim().toUpperCase();
    final cleanTarget = normalizedType == 'EMAIL'
        ? target.trim().toLowerCase()
        : target.trim();
    final startEpoch = _ref.read(authSessionEpochProvider);
    final expectedUserId = _extractUserId(_ref.read(currentUserProvider));
    final keepAliveLink = _ref.keepAlive();
    _isVerifyingContact = true;

    try {
      final api = _ref.read(apiClientProvider);
      final response = await api.dio.post(
        '/workers/profile/verify-contact',
        data: {
          'type': normalizedType,
          'target': cleanTarget,
          'otp': otp.trim(),
        },
      );

      final data = response.data is Map
          ? JsonMap.from(response.data as Map)
          : JsonMap();
      final verifiedAt = data['verifiedAt']?.toString();
      final savedTarget = data['target']?.toString().trim().isNotEmpty == true
          ? data['target'].toString().trim()
          : cleanTarget;

      final sameSession =
          mounted && _ref.read(authSessionEpochProvider) == startEpoch;
      if (sameSession) {
        _ref.invalidate(workerProfileProvider);

        final currentUser = _ref.read(currentUserProvider);
        if (currentUser != null &&
            (expectedUserId.isEmpty ||
                _extractUserId(currentUser) == expectedUserId)) {
          await _ref
              .read(authControllerProvider)
              .updateCurrentUser(
                normalizedType == 'EMAIL'
                    ? {
                        'email': savedTarget,
                        if (verifiedAt != null) 'email_verified': verifiedAt,
                      }
                    : {
                        'mobile': savedTarget,
                        if (verifiedAt != null) 'mobile_verified': verifiedAt,
                      },
              );
        }
      }

      return data['message']?.toString() ??
          (normalizedType == 'EMAIL'
              ? 'Email успешно подтверждён'
              : 'Номер телефона успешно подтверждён');
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    } finally {
      _isVerifyingContact = false;
      keepAliveLink.close();
    }
  }

  /// Resend `profile_otp` with 50-second cooldown
  Future<ContactOtpResendResult> resendContactOtp({
    required String type, // 'EMAIL' or 'MOBILE'
    required String target,
  }) async {
    final normalizedType = type.trim().toUpperCase();
    final cleanTarget = normalizedType == 'EMAIL'
        ? target.trim().toLowerCase()
        : target.trim();

    try {
      final api = _ref.read(apiClientProvider);
      final response = await api.dio.post(
        '/workers/profile/resend-contact-otp',
        data: {'type': normalizedType, 'target': cleanTarget},
      );

      final data = response.data is Map
          ? JsonMap.from(response.data as Map)
          : JsonMap();
      final cooldown = data['cooldownSeconds'] is num
          ? (data['cooldownSeconds'] as num).toInt()
          : 50;

      return ContactOtpResendResult(
        message:
            data['message']?.toString() ?? 'Новый код подтверждения отправлен',
        cooldownSeconds: cooldown,
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// Uploads avatar to MinIO, persists it via PATCH /workers/profile, and returns the public URL
  Future<String> uploadAndSetAvatar(File file) async {
    if (state) {
      throw ApiException('Загрузка фото уже выполняется');
    }

    final startEpoch = _ref.read(authSessionEpochProvider);
    final expectedUserId = _extractUserId(_ref.read(currentUserProvider));
    final keepAliveLink = _ref.keepAlive();
    state = true;
    _ref.read(isAvatarUploadingProvider.notifier).state = true;

    try {
      final uploader = _ref.read(uploaderServiceProvider);
      final publicUrl = await uploader.uploadFileDirectly(
        file: file,
        endpoint: '/workers/profile/upload-url',
        payloadData: {'folder': 'avatars'},
        compress: true,
        imageContext: 'avatar',
        isGetRequest: false,
      );

      final api = _ref.read(apiClientProvider);
      await api.dio.patch('/workers/profile', data: {'image': publicUrl});

      final sameSession =
          mounted && _ref.read(authSessionEpochProvider) == startEpoch;
      if (sameSession) {
        _ref.invalidate(workerProfileProvider);

        final currentUser = _ref.read(currentUserProvider);
        if (currentUser != null &&
            (expectedUserId.isEmpty ||
                _extractUserId(currentUser) == expectedUserId)) {
          await _ref.read(authControllerProvider).updateCurrentUser({
            'image': publicUrl,
          });
        }
      }

      return publicUrl;
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    } finally {
      _ref.read(isAvatarUploadingProvider.notifier).state = false;
      keepAliveLink.close();
      if (mounted) state = false;
    }
  }
}
