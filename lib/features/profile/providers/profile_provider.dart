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

class ProfileUpdateResult {
  final String message;
  final bool emailOtpSent;
  final bool phoneOtpSent;

  const ProfileUpdateResult({
    required this.message,
    this.emailOtpSent = false,
    this.phoneOtpSent = false,
  });
}

// ==========================================
// 1. FETCH WORKER PROFILE PROVIDER (SESSION SCOPED)
// ==========================================
final workerProfileProvider = FutureProvider.autoDispose<WorkerProfileModel>((
  ref,
) async {
  final isAuthenticated = ref.watch(isAuthenticatedProvider);
  final userId = ref.watch(
    currentUserProvider.select((u) => u?['id']?.toString().trim()),
  );
  ref.watch(authSessionEpochProvider);

  if (!isAuthenticated || userId == null || userId.isEmpty) {
    return Completer<WorkerProfileModel>().future;
  }

  try {
    final api = ref.watch(apiClientProvider);
    final response = await api.dio.get('/workers/profile');
    final raw = response.data;
    final JsonMap map = raw is Map ? JsonMap.from(raw) : JsonMap();
    return WorkerProfileModel.fromJson(map);
  } catch (e) {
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
      throw ApiException.fromDioException(e);
    }
  }

  /// Updates worker personal, legal, banking, professional, vehicle, and category details
  Future<ProfileUpdateResult> updateProfile(JsonMap payload) async {
    if (state) {
      throw ApiException('Сохранение уже выполняется');
    }

    final expectedUserId = _ref.read(currentUserProvider)?['id']?.toString();
    final keepAliveLink = _ref.keepAlive();
    state = true;

    try {
      final api = _ref.read(apiClientProvider);
      final response = await api.dio.patch('/workers/profile', data: payload);

      _ref.invalidate(workerProfileProvider);

      // Sync updated fields into currentUserProvider & secure storage if still same user
      final currentUser = _ref.read(currentUserProvider);
      if (currentUser != null &&
          (expectedUserId == null ||
              currentUser['id']?.toString() == expectedUserId)) {
        final effectiveLast = payload.containsKey('lastName')
            ? payload['lastName']
            : currentUser['last_name'];
        final effectiveFirst = payload.containsKey('firstName')
            ? payload['firstName']
            : currentUser['first_name'];
        final effectiveMiddle = payload.containsKey('middleName')
            ? payload['middleName']
            : currentUser['middle_name'];

        final updatedName = [effectiveLast, effectiveFirst, effectiveMiddle]
            .where((s) => s != null && s.toString().trim().isNotEmpty)
            .map((s) => s.toString().trim())
            .join(' ');

        await _ref.read(authControllerProvider).updateCurrentUser({
          if (updatedName.isNotEmpty) 'name': updatedName,
          if (payload.containsKey('firstName'))
            'first_name': payload['firstName'],
          if (payload.containsKey('middleName'))
            'middle_name': payload['middleName'],
          if (payload.containsKey('lastName')) 'last_name': payload['lastName'],
          if (payload.containsKey('email')) 'email': payload['email'],
          if (payload.containsKey('mobile')) 'mobile': payload['mobile'],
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

      final data = response.data is Map
          ? JsonMap.from(response.data as Map)
          : JsonMap();

      return ProfileUpdateResult(
        message: data['message']?.toString() ?? 'Профиль успешно сохранен',
        emailOtpSent: data['emailOtpSent'] == true,
        phoneOtpSent: data['phoneOtpSent'] == true,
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
  Future<void> verifyContactOtp({
    required String type, // 'EMAIL' or 'MOBILE'
    required String target,
    required String otp,
  }) async {
    final keepAliveLink = _ref.keepAlive();
    try {
      final api = _ref.read(apiClientProvider);
      await api.dio.post(
        '/workers/profile/verify-contact',
        data: {'type': type, 'target': target.trim(), 'otp': otp.trim()},
      );

      _ref.invalidate(workerProfileProvider);
    } catch (e) {
      throw ApiException.fromDioException(e);
    } finally {
      keepAliveLink.close();
    }
  }

  /// Resend `profile_otp` with 50-second cooldown
  Future<void> resendContactOtp({
    required String type, // 'EMAIL' or 'MOBILE'
    required String target,
  }) async {
    try {
      final api = _ref.read(apiClientProvider);
      await api.dio.post(
        '/workers/profile/resend-contact-otp',
        data: {'type': type, 'target': target.trim()},
      );
    } catch (e) {
      throw ApiException.fromDioException(e);
    }
  }

  /// Uploads avatar to MinIO, persists it via PATCH /workers/profile, and returns the public URL
  Future<String> uploadAndSetAvatar(File file) async {
    if (state) {
      throw ApiException('Загрузка фото уже выполняется');
    }

    final expectedUserId = _ref.read(currentUserProvider)?['id']?.toString();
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
      await api.dio.patch(
        '/workers/profile',
        data: {'image': publicUrl, 'avatarUrl': publicUrl},
      );

      _ref.invalidate(workerProfileProvider);

      final currentUser = _ref.read(currentUserProvider);
      if (currentUser != null &&
          (expectedUserId == null ||
              currentUser['id']?.toString() == expectedUserId)) {
        await _ref.read(authControllerProvider).updateCurrentUser({
          'image': publicUrl,
        });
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
