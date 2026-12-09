import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import 'worker_wallet_models.dart';

final workerWalletRepositoryProvider = Provider<WorkerWalletRepository>((ref) {
  return WorkerWalletRepository(ref.watch(apiClientProvider));
});

class WorkerWalletRepository {
  final ApiClient _api;

  WorkerWalletRepository(this._api);

  /// GET /api/workers/:workerId/ledger
  Future<WorkerWalletLedgerResponse> fetchWalletLedger(
    String workerId, {
    int limit = 50,
    int offset = 0,
  }) async {
    final cleanWorkerId = workerId.trim();
    if (cleanWorkerId.isEmpty) {
      throw ApiException('Некорректный идентификатор исполнителя');
    }

    final safeLimit = limit.clamp(1, 100);
    final safeOffset = offset < 0 ? 0 : offset;

    try {
      final response = await _api.dio.get(
        '/workers/${Uri.encodeComponent(cleanWorkerId)}/ledger',
        queryParameters: {'limit': safeLimit, 'offset': safeOffset},
      );
      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};
      return WorkerWalletLedgerResponse.fromJson(body);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// POST /api/jobs/:jobId/worker-confirm-cash
  Future<WorkerConfirmCashResult> confirmCashReceived(String jobId) async {
    final cleanJobId = jobId.trim();
    if (cleanJobId.isEmpty) {
      throw ApiException('Некорректный идентификатор заказа');
    }

    try {
      final response = await _api.dio.post(
        '/jobs/${Uri.encodeComponent(cleanJobId)}/worker-confirm-cash',
        data: const <String, dynamic>{},
      );
      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};
      return WorkerConfirmCashResult.fromJson(body);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }
}
