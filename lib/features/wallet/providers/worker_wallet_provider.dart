import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../core/socket/socket_service.dart';
import '../../auth/providers/auth_provider.dart';
import '../../jobs/providers/job_provider.dart';
import '../../payments/providers/payment_provider.dart'
    show
        linkedCardsByPurposeProvider,
        linkedCardsProvider,
        workerPayoutWalletProvider;

import '../../reviews/providers/review_provider.dart';
import '../data/worker_wallet_models.dart';
import '../data/worker_wallet_repository.dart';

export '../data/worker_wallet_models.dart';

const WorkerWalletLedgerResponse _emptyWalletLedgerResponse =
    WorkerWalletLedgerResponse(
      wallet: WorkerWalletSnapshot(
        workerId: '',
        balanceKopeks: 0,
        debtLimitKopeks: 0,
        canAcceptCash: false,
        manualCashBan: false,
      ),
      entries: <WorkerLedgerEntry>[],
    );

Map<String, dynamic>? _decodeSocketMap(dynamic raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
  }
  return null;
}

String _resolveWorkerId(Ref ref, [String? explicitWorkerId]) {
  final clean = explicitWorkerId?.trim() ?? '';
  if (clean.isNotEmpty) return clean;
  try {
    final user = ref.read(currentUserProvider);
    return (user?['id'] ?? user?['user_id'] ?? user?['userId'] ?? '')
        .toString()
        .trim();
  } catch (_) {
    return '';
  }
}

/// Fetches the worker's live wallet snapshot and immutable ledger history,
/// auto-refreshing (debounced) whenever a WORKER-scoped commission, wallet,
/// cash, card, or payout alert arrives.
final workerWalletLedgerProvider = FutureProvider.autoDispose
    .family<WorkerWalletLedgerResponse, String>((ref, workerId) async {
      final isAuthenticated = ref.watch(isAuthenticatedProvider);
      final currentUserId = ref.watch(
        currentUserProvider.select(
          (u) => (u?['id'] ?? u?['user_id'] ?? u?['userId'])?.toString().trim(),
        ),
      );
      ref.watch(authSessionEpochProvider);

      if (!isAuthenticated || currentUserId == null || currentUserId.isEmpty) {
        return _emptyWalletLedgerResponse;
      }

      final cleanWorkerId = workerId.trim();
      if (cleanWorkerId.isEmpty) {
        throw ApiException('Некорректный идентификатор исполнителя');
      }

      final socket = ref.watch(socketServiceProvider);
      Timer? invalidateDebounce;

      void scheduleWalletRefresh() {
        invalidateDebounce?.cancel();
        invalidateDebounce = Timer(const Duration(milliseconds: 350), () {
          ref.invalidateSelf();
          ref.invalidate(workerPayoutWalletProvider);
        });
      }

      void onNotification(dynamic payload) {
        final map = _decodeSocketMap(payload);
        if (map == null) return;

        final nested = _decodeSocketMap(map['data']);
        final rawCtx =
            (map['appContext'] ??
                    map['app_context'] ??
                    nested?['appContext'] ??
                    nested?['app_context'])
                ?.toString()
                .trim()
                .toUpperCase();

        // Ignore Customer-app notifications for dual-role users
        if (rawCtx != null && rawCtx.isNotEmpty && rawCtx != kAppContext) {
          return;
        }

        // Ignore events explicitly targeted at another worker
        final payloadWorkerId =
            (nested?['workerId'] ??
                    nested?['worker_id'] ??
                    map['workerId'] ??
                    map['worker_id'])
                ?.toString()
                .trim();
        if (payloadWorkerId != null &&
            payloadWorkerId.isNotEmpty &&
            payloadWorkerId != cleanWorkerId) {
          return;
        }

        final subType = (nested?['subType'] ?? map['subType'] ?? '')
            .toString()
            .trim()
            .toUpperCase();
        final type = (nested?['type'] ?? map['type'] ?? '')
            .toString()
            .trim()
            .toUpperCase();

        if (type == 'CARD_LINKED' || subType == 'CARD_LINKED') {
          ref.invalidate(linkedCardsProvider);
          ref.invalidate(linkedCardsByPurposeProvider);
          ref.invalidate(workerPayoutWalletProvider);
          return;
        }

        if (subType.startsWith('COMMISSION_') ||
            subType.startsWith('CASH_MANUAL_') ||
            subType.startsWith('TOPUP_') ||
            subType.contains('WALLET') ||
            subType.contains('DEBT') ||
            subType == 'CASH_CONFIRMED' ||
            subType == 'ADMIN_CASH_DISPUTE' ||
            subType == 'WORKER_CASH_BLOCKED' ||
            subType == 'WORKER_CASH_UNBLOCKED' ||
            subType == 'WORKER_CASH_WARNING' ||
            subType == 'ACCOUNT_UNSUSPENDED' ||
            type == 'PAYOUT' ||
            type == 'PAYOUT_CONTROL' ||
            type == 'PAYMENT' ||
            type == 'WALLET') {
          scheduleWalletRefresh();
        }
      }

      socket.listen('notification', onNotification);
      ref.onDispose(() {
        invalidateDebounce?.cancel();
        socket.stopListening('notification', onNotification);
      });

      return ref
          .watch(workerWalletRepositoryProvider)
          .fetchWalletLedger(cleanWorkerId);
    });

final workerCashMutationProvider =
    StateNotifierProvider<WorkerCashMutationNotifier, bool>((ref) {
      ref.watch(authSessionEpochProvider);
      return WorkerCashMutationNotifier(ref);
    });

class WorkerCashMutationNotifier extends StateNotifier<bool> {
  final Ref _ref;

  WorkerCashMutationNotifier(this._ref) : super(false);

  void _invalidateJobWalletAndReviewState({
    required String jobId,
    String? workerId,
  }) {
    if (!mounted) return;

    final resolvedWorkerId = _resolveWorkerId(_ref, workerId);
    if (resolvedWorkerId.isNotEmpty) {
      _ref.invalidate(workerWalletLedgerProvider(resolvedWorkerId));
    }
    _ref.invalidate(jobDetailProvider(jobId));
    _ref.invalidate(jobStatsProvider);
    _ref.invalidate(jobsByStatusProvider);
    _ref.invalidate(jobReviewStatusProvider(jobId));
  }

  /// POST /api/jobs/:jobId/worker-confirm-cash
  Future<WorkerConfirmCashResult> confirmCashReceived({
    required String jobId,
    String? workerId,
  }) async {
    if (state) {
      throw ApiException('Подтверждение уже выполняется');
    }
    if (!_ref.read(isAuthenticatedProvider)) {
      throw ApiException('Необходима авторизация');
    }

    final cleanJobId = jobId.trim();
    if (cleanJobId.isEmpty) {
      throw ApiException('Некорректный идентификатор заказа');
    }

    final startEpoch = _ref.read(authSessionEpochProvider);
    state = true;
    try {
      final result = await _ref
          .read(workerWalletRepositoryProvider)
          .confirmCashReceived(cleanJobId);

      if (mounted && _ref.read(authSessionEpochProvider) == startEpoch) {
        _invalidateJobWalletAndReviewState(
          jobId: cleanJobId,
          workerId: workerId,
        );
      }
      return result;
    } finally {
      if (mounted) state = false;
    }
  }

  /// Convenience refresh for pull-to-refresh on JobDetailScreen
  void refreshJobAndWalletState({required String jobId, String? workerId}) {
    final cleanJobId = jobId.trim();
    if (cleanJobId.isEmpty) return;
    _invalidateJobWalletAndReviewState(jobId: cleanJobId, workerId: workerId);
  }
}
