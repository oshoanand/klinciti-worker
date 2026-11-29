import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../core/network/uploader_service.dart' hide JsonMap;
import 'job_model.dart';

final jobRepositoryProvider = Provider<JobRepository>((ref) {
  return JobRepository(
    ref.watch(apiClientProvider),
    ref.watch(uploaderServiceProvider),
  );
});

class JobRepository {
  final ApiClient _api;
  final UploaderService _uploader;

  JobRepository(this._api, this._uploader);

  /// GET /jobs/for-worker/by-stats
  Future<JobStatsModel> fetchWorkerStats() async {
    try {
      final response = await _api.dio.get('/jobs/for-worker/by-stats');
      final raw = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};
      return JobStatsModel.fromJson(raw);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// GET /jobs/for-worker/by-status?status=...&page=...&limit=...
  Future<PaginatedJobsResponse> fetchJobsByStatus({
    required String status,
    int page = 1,
    int limit = 20,
  }) async {
    try {
      final response = await _api.dio.get(
        '/jobs/for-worker/by-status',
        queryParameters: {
          'status': status,
          'page': page.toString(),
          'limit': limit.toString(),
        },
      );
      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};
      return PaginatedJobsResponse.fromJson(body);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// GET /jobs/for-worker/single/:jobId
  Future<JobModel> fetchSingleJob(String jobId) async {
    try {
      final response = await _api.dio.get('/jobs/for-worker/single/$jobId');
      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};
      return JobModel.fromJson(body);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// PATCH /jobs/for-worker/:jobId/accept
  Future<void> acceptJob({
    required String jobId,
    required double agreedBudget,
    required String commentary,
  }) async {
    try {
      await _api.dio.patch(
        '/jobs/for-worker/$jobId/accept',
        data: {'agreedBudget': agreedBudget, 'commentary': commentary.trim()},
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// PATCH /jobs/for-worker/:jobId/reject
  Future<void> rejectJob(String jobId) async {
    try {
      await _api.dio.patch(
        '/jobs/for-worker/$jobId/reject',
        data: const <String, dynamic>{},
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// PATCH /jobs/for-worker/:jobId/complete
  Future<void> completeJob({
    required String jobId,
    required List<String> photos,
    String? commentary,
  }) async {
    try {
      await _api.dio.patch(
        '/jobs/for-worker/$jobId/complete',
        data: {
          'photos': photos,
          if (commentary != null && commentary.trim().isNotEmpty)
            'commentary': commentary.trim(),
        },
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// PATCH /jobs/for-worker/:jobId/dispute
  Future<void> disputeJob(String jobId) async {
    try {
      await _api.dio.patch(
        '/jobs/for-worker/$jobId/dispute',
        data: const <String, dynamic>{},
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// Uploads a completion proof photo to MinIO/S3
  Future<String> uploadCompletionPhoto(File file, String jobId) async {
    try {
      return await _uploader.uploadFileDirectly(
        file: file,
        endpoint: '/workers/profile/upload-url',
        payloadData: {'folder': 'jobs/$jobId/completion'},
        compress: true,
        imageContext: 'jobs',
        isGetRequest: false,
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }
}
