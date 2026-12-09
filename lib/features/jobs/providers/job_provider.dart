import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exceptions.dart';
import '../../auth/providers/auth_provider.dart';
import '../data/job_model.dart';
import '../data/job_repository.dart';

bool _watchActiveWorkerSession(Ref ref) {
  final isAuthenticated = ref.watch(isAuthenticatedProvider);
  final userId = ref.watch(
    currentUserProvider.select(
      (u) => (u?['id'] ?? u?['user_id'] ?? u?['userId'])?.toString().trim(),
    ),
  );
  ref.watch(authSessionEpochProvider);
  return isAuthenticated && userId != null && userId.isNotEmpty;
}

// 1. Worker Job Stats Provider
final jobStatsProvider = FutureProvider.autoDispose<JobStatsModel>((ref) async {
  if (!_watchActiveWorkerSession(ref)) {
    return Completer<JobStatsModel>().future;
  }
  return ref.watch(jobRepositoryProvider).fetchWorkerStats();
});

// 2. Jobs List by Status Provider
final jobsByStatusProvider = FutureProvider.autoDispose
    .family<PaginatedJobsResponse, String>((ref, status) async {
      if (!_watchActiveWorkerSession(ref)) {
        return Completer<PaginatedJobsResponse>().future;
      }
      return ref.watch(jobRepositoryProvider).fetchJobsByStatus(status: status);
    });

// 3. Single Job Detail Provider
final jobDetailProvider = FutureProvider.autoDispose.family<JobModel, String>((
  ref,
  jobId,
) async {
  if (!_watchActiveWorkerSession(ref) || jobId.trim().isEmpty) {
    return Completer<JobModel>().future;
  }
  return ref.watch(jobRepositoryProvider).fetchSingleJob(jobId);
});

// 4. Job Action Controller (Accept, Reject, Complete, Dispute)
final jobActionControllerProvider =
    StateNotifierProvider.autoDispose<JobActionController, AsyncValue<void>>((
      ref,
    ) {
      ref.watch(authSessionEpochProvider);
      return JobActionController(ref);
    });

class JobActionController extends StateNotifier<AsyncValue<void>> {
  final Ref _ref;

  JobActionController(this._ref) : super(const AsyncValue.data(null));

  JobRepository get _repo => _ref.read(jobRepositoryProvider);

  void _refreshAll(String jobId) {
    if (!mounted) return;
    _ref.invalidate(jobStatsProvider);
    _ref.invalidate(jobsByStatusProvider);
    _ref.invalidate(jobDetailProvider(jobId));
  }

  Future<bool> _runAction(String jobId, Future<void> Function() action) async {
    if (state.isLoading) return false;

    final startEpoch = _ref.read(authSessionEpochProvider);

    // Keep provider alive until upload/mutation + invalidations complete
    final keepAliveLink = _ref.keepAlive();
    state = const AsyncValue.loading();
    try {
      await action();
      final sameSession =
          mounted && _ref.read(authSessionEpochProvider) == startEpoch;
      if (sameSession) {
        _refreshAll(jobId);
        state = const AsyncValue.data(null);
      }
      return true;
    } catch (e, st) {
      if (mounted && _ref.read(authSessionEpochProvider) == startEpoch) {
        state = AsyncValue.error(e, st);
      }
      return false;
    } finally {
      keepAliveLink.close();
    }
  }

  Future<bool> acceptJob({
    required String jobId,
    required double agreedBudget,
    required String commentary,
  }) {
    return _runAction(
      jobId,
      () => _repo.acceptJob(
        jobId: jobId,
        agreedBudget: agreedBudget,
        commentary: commentary,
      ),
    );
  }

  Future<bool> rejectJob(String jobId) {
    return _runAction(jobId, () => _repo.rejectJob(jobId));
  }

  Future<bool> completeJob({
    required String jobId,
    required List<File> localPhotos,
    String? commentary,
  }) {
    return _runAction(jobId, () async {
      if (localPhotos.isEmpty) {
        throw ApiException('Прикрепите хотя бы одно фото выполненной работы');
      }

      // Upload sequentially to avoid native image-compression OOM spikes on mobile
      final uploadedUrls = <String>[];
      for (final file in localPhotos) {
        final url = await _repo.uploadCompletionPhoto(file, jobId);
        uploadedUrls.add(url);
      }

      await _repo.completeJob(
        jobId: jobId,
        photos: uploadedUrls,
        commentary: commentary,
      );
    });
  }

  Future<bool> disputeJob(String jobId) {
    return _runAction(jobId, () => _repo.disputeJob(jobId));
  }
}
