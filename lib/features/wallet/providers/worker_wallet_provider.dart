import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/socket/socket_service.dart';
import '../../auth/providers/auth_provider.dart';
import '../../jobs/providers/job_provider.dart';
import '../../reviews/providers/review_provider.dart';
import '../data/worker_wallet_models.dart';
import '../data/worker_wallet_repository.dart';

export '../data/worker_wallet_models.dart';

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
/// auto-refreshing whenever a WORKER-scoped commission, cash, or payout alert arrives.
final workerWalletLedgerProvider = FutureProvider.autoDispose
    .family<WorkerWalletLedgerResponse, String>((ref, workerId) {
      final isAuthenticated = ref.watch(isAuthenticatedProvider);
      final currentUserId = ref.watch(
        currentUserProvider.select((u) => u?['id']?.toString().trim()),
      );
      ref.watch(authSessionEpochProvider);

      final cleanWorkerId = workerId.trim();
      if (!isAuthenticated ||
          currentUserId == null ||
          currentUserId.isEmpty ||
          cleanWorkerId.isEmpty) {
        return Completer<WorkerWalletLedgerResponse>().future;
      }

      final socket = ref.watch(socketServiceProvider);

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

        final subType = (nested?['subType'] ?? map['subType'] ?? '')
            .toString()
            .trim()
            .toUpperCase();
        final type = (nested?['type'] ?? map['type'] ?? '')
            .toString()
            .trim()
            .toUpperCase();

        if (subType.startsWith('COMMISSION_') ||
            subType.startsWith('CASH_MANUAL_') ||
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
            type == 'PAYMENT') {
          ref.invalidateSelf();
        }
      }

      socket.listen('notification', onNotification);
      ref.onDispose(() {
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
  /// `workerId` is optional and defaults to the currently authenticated worker.
  Future<WorkerConfirmCashResult> confirmCashReceived({
    required String jobId,
    String? workerId,
  }) async {
    if (state) {
      throw StateError('Подтверждение уже выполняется');
    }

    state = true;
    try {
      final result = await _ref
          .read(workerWalletRepositoryProvider)
          .confirmCashReceived(jobId);

      _invalidateJobWalletAndReviewState(jobId: jobId, workerId: workerId);
      return result;
    } finally {
      if (mounted) state = false;
    }
  }

  /// Convenience refresh for pull-to-refresh on JobDetailScreen
  void refreshJobAndWalletState({required String jobId, String? workerId}) {
    _invalidateJobWalletAndReviewState(jobId: jobId, workerId: workerId);
  }
}

/// Fetches linked bank cards available for paying commission debt
final workerSavedCardsProvider =
    FutureProvider.autoDispose<List<WorkerSavedCard>>((ref) async {
      final isAuthenticated = ref.watch(isAuthenticatedProvider);
      final user = ref.watch(currentUserProvider);
      ref.watch(authSessionEpochProvider);

      if (!isAuthenticated) return const [];

      final workerId =
          (user?['id'] ?? user?['user_id'] ?? user?['userId'] ?? '')
              .toString()
              .trim();

      if (workerId.isEmpty) return const [];

      return ref
          .watch(workerWalletRepositoryProvider)
          .fetchSavedCards(workerId);
    });

final workerDebtPaymentProvider =
    StateNotifierProvider.autoDispose<WorkerDebtPaymentNotifier, bool>((ref) {
      ref.watch(authSessionEpochProvider);
      return WorkerDebtPaymentNotifier(ref);
    });

class WorkerDebtPaymentNotifier extends StateNotifier<bool> {
  final Ref _ref;

  WorkerDebtPaymentNotifier(this._ref) : super(false);

  Future<WorkerDebtPaymentResult> payDebt({
    required String workerId,
    required int amountKopeks,
    String? cardId,
    bool saveCard = false,
  }) async {
    if (state) {
      throw StateError('Оплата уже выполняется');
    }

    final keepAliveLink = _ref.keepAlive();
    state = true;
    try {
      final result = await _ref
          .read(workerWalletRepositoryProvider)
          .payDebtByCard(
            workerId: workerId,
            amountKopeks: amountKopeks,
            cardId: cardId,
            saveCard: saveCard,
          );

      if (mounted) {
        _ref.invalidate(workerWalletLedgerProvider(workerId));
        if (saveCard) {
          _ref.invalidate(workerSavedCardsProvider);
        }
      }
      return result;
    } finally {
      keepAliveLink.close();
      if (mounted) state = false;
    }
  }
}
