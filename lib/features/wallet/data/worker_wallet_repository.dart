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
    try {
      final response = await _api.dio.get(
        '/workers/$workerId/ledger',
        queryParameters: {'limit': limit, 'offset': offset},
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
    try {
      final response = await _api.dio.post(
        '/jobs/$jobId/worker-confirm-cash',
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

  /// GET /api/workers/:workerId/wallet/cards : Fetch worker's linked bank cards
  Future<List<WorkerSavedCard>> fetchSavedCards(String workerId) async {
    try {
      final response = await _api.dio.get('/workers/$workerId/wallet/cards');
      final raw = response.data;
      final List<dynamic> list = raw is List
          ? raw
          : (raw is Map && raw['cards'] is List)
          ? raw['cards'] as List<dynamic>
          : (raw is Map && raw['data'] is List)
          ? raw['data'] as List<dynamic>
          : const [];

      return list
          .whereType()
          .map((e) => WorkerSavedCard.fromJson(JsonMap.from(e)))
          .where((c) => c.id.isNotEmpty)
          .toList();
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// POST /api/workers/:workerId/wallet/pay-debt
  /// If `cardId` is null, initiates a new-card T-Bank payment and returns `paymentUrl`.
  /// If `cardId` is provided, charges the linked card (or returns 3-DS `paymentUrl`).
  Future<WorkerDebtPaymentResult> payDebtByCard({
    required String workerId,
    required int amountKopeks,
    String? cardId,
    bool saveCard = false,
  }) async {
    try {
      final response = await _api.dio.post(
        '/workers/$workerId/wallet/pay-debt',
        data: {
          'amountKopeks': amountKopeks,
          if (cardId != null && cardId.isNotEmpty) 'cardId': cardId,
          'saveCard': saveCard,
        },
      );
      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};
      return WorkerDebtPaymentResult.fromJson(body);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }
}
