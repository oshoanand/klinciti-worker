import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../auth/providers/auth_provider.dart';
import '../../jobs/providers/job_provider.dart';
import '../../profile/providers/profile_provider.dart';
import '../data/review_models.dart';

/// Tracks job IDs where the worker clicked "Не сейчас" during this session
final dismissedReviewPromptsProvider = StateProvider<Set<String>>((ref) => {});

final jobReviewStatusProvider = FutureProvider.autoDispose
    .family<JobReviewStatus, String>((ref, jobId) async {
      final isAuthenticated = ref.watch(isAuthenticatedProvider);
      final userId = ref.watch(
        currentUserProvider.select((u) => u?['id']?.toString().trim()),
      );
      ref.watch(authSessionEpochProvider);

      final cleanId = jobId.trim();
      if (!isAuthenticated ||
          userId == null ||
          userId.isEmpty ||
          cleanId.isEmpty) {
        return Completer<JobReviewStatus>().future;
      }

      try {
        final api = ref.watch(apiClientProvider);
        final res = await api.dio.get('/reviews/job/$cleanId/status');
        final data = res.data is Map
            ? Map<String, dynamic>.from(res.data as Map)
            : const <String, dynamic>{};
        return JobReviewStatus.fromJson(data);
      } catch (e) {
        throw ApiException.fromDioException(e);
      }
    });

final reviewControllerProvider = Provider<ReviewController>(
  (ref) => ReviewController(ref),
);

class ReviewController {
  final Ref _ref;

  ReviewController(this._ref);

  void _invalidateAfterMutation(String jobId, {bool refreshProfile = false}) {
    _ref.invalidate(jobReviewStatusProvider(jobId));
    _ref.invalidate(jobDetailProvider(jobId));
    if (refreshProfile) {
      _ref.invalidate(workerProfileProvider);
    }
  }

  /// POST /api/reviews (Private Worker -> Customer rating)
  Future<String> submitReview({
    required String jobId,
    required int rating,
    required List<String> tags,
    String? comment,
  }) async {
    try {
      final api = _ref.read(apiClientProvider);
      final cleanComment = comment?.trim();
      final res = await api.dio.post(
        '/reviews',
        data: {
          'jobId': jobId,
          'rating': rating,
          'tags': tags,
          if (cleanComment != null && cleanComment.isNotEmpty)
            'comment': cleanComment,
        },
      );
      // Submitting may unlock a double-blind Customer -> Worker review & update profile rating
      _invalidateAfterMutation(jobId, refreshProfile: true);
      final map = res.data is Map
          ? Map<String, dynamic>.from(res.data as Map)
          : const <String, dynamic>{};
      return (map['message'] ?? 'Спасибо за вашу оценку!').toString();
    } catch (e) {
      throw ApiException.fromDioException(e);
    }
  }

  /// PATCH /api/reviews/:reviewId (Edit Worker's own private rating)
  Future<String> editReview({
    required String reviewId,
    required String jobId,
    required int rating,
    required List<String> tags,
    String? comment,
  }) async {
    try {
      final api = _ref.read(apiClientProvider);
      final cleanComment = comment?.trim();
      final res = await api.dio.patch(
        '/reviews/$reviewId',
        data: {
          'rating': rating,
          'tags': tags,
          'comment': (cleanComment != null && cleanComment.isNotEmpty)
              ? cleanComment
              : null,
        },
      );
      _invalidateAfterMutation(jobId);
      final map = res.data is Map
          ? Map<String, dynamic>.from(res.data as Map)
          : const <String, dynamic>{};
      return (map['message'] ?? 'Отзыв обновлен').toString();
    } catch (e) {
      throw ApiException.fromDioException(e);
    }
  }

  /// DELETE /api/reviews/:reviewId (Soft-delete own private rating; blocked if admin replied)
  Future<String> softDeleteReview({
    required String reviewId,
    required String jobId,
  }) async {
    try {
      final api = _ref.read(apiClientProvider);
      final res = await api.dio.delete('/reviews/$reviewId');
      _invalidateAfterMutation(jobId);
      final map = res.data is Map
          ? Map<String, dynamic>.from(res.data as Map)
          : const <String, dynamic>{};
      return (map['message'] ?? 'Отзыв удален').toString();
    } catch (e) {
      throw ApiException.fromDioException(e);
    }
  }

  /// POST /api/reviews/:reviewId/reply (One-time public reply to Customer's review)
  Future<String> replyToReview({
    required String reviewId,
    required String jobId,
    required String replyText,
  }) async {
    try {
      final api = _ref.read(apiClientProvider);
      final res = await api.dio.post(
        '/reviews/$reviewId/reply',
        data: {'replyText': replyText.trim()},
      );
      _invalidateAfterMutation(jobId);
      final map = res.data is Map
          ? Map<String, dynamic>.from(res.data as Map)
          : const <String, dynamic>{};
      return (map['message'] ?? 'Ответ опубликован').toString();
    } catch (e) {
      throw ApiException.fromDioException(e);
    }
  }

  /// POST /api/reviews/:reviewId/appeal (Avito-style appeal against unfair Customer review)
  Future<String> appealReview({
    required String reviewId,
    required String jobId,
    required String reason,
    required String details,
  }) async {
    try {
      final api = _ref.read(apiClientProvider);
      final res = await api.dio.post(
        '/reviews/$reviewId/appeal',
        data: {'reason': reason, 'details': details.trim()},
      );
      _invalidateAfterMutation(jobId);
      final map = res.data is Map
          ? Map<String, dynamic>.from(res.data as Map)
          : const <String, dynamic>{};
      return (map['message'] ?? 'Жалоба отправлена на рассмотрение модератору')
          .toString();
    } catch (e) {
      throw ApiException.fromDioException(e);
    }
  }
}
