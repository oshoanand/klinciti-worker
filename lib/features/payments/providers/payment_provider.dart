import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exceptions.dart';
import '../../auth/providers/auth_provider.dart';
import '../../jobs/providers/job_provider.dart';
import '../../wallet/providers/worker_wallet_provider.dart';
import '../data/payment_model.dart';
import '../data/payment_repository.dart';

export '../data/payment_model.dart';
export '../data/payment_repository.dart'
    show
        HeldPayoutDeal,
        PayoutCardSummary,
        WalletTopUpResult,
        WorkerCardPurpose,
        WorkerPayoutWallet,
        WorkerPayoutWithdrawResult;

const int _minTopUpKopeks = 10000; // 100 ₽
const int _maxTopUpKopeks = 15000000; // 150 000 ₽

String _extractUserId(Map<String, dynamic>? user) {
  if (user == null) return '';
  return (user['id'] ?? user['user_id'] ?? user['userId'] ?? '')
      .toString()
      .trim();
}

bool _watchActivePaymentSession(Ref ref) {
  final isAuthenticated = ref.watch(isAuthenticatedProvider);
  final userId = ref.watch(currentUserProvider.select(_extractUserId));
  ref.watch(authSessionEpochProvider);
  return isAuthenticated && userId.isNotEmpty;
}

String _generateIdempotencyKey(String prefix, String userId) {
  final rand = Random.secure().nextInt(0x7fffffff).toRadixString(36);
  final cleanUser = userId.trim();
  final shortUser = cleanUser.length >= 8
      ? cleanUser.substring(0, 8)
      : (cleanUser.isNotEmpty ? cleanUser : 'anon');
  return '${prefix}_${shortUser}_${DateTime.now().millisecondsSinceEpoch}_$rand';
}

/// Family provider for fetching linked cards by purpose (`PAYMENT` / `PAYOUT`)
final linkedCardsByPurposeProvider = FutureProvider.autoDispose
    .family<List<LinkedCardModel>, WorkerCardPurpose>((ref, purpose) {
      if (!_watchActivePaymentSession(ref)) {
        return Future.value(const []);
      }
      return ref
          .watch(paymentRepositoryProvider)
          .fetchLinkedCards(purpose: purpose);
    });

/// Single source of truth for the worker's linked bank cards (E2C primary).
/// Used for both Safe Deal payouts and wallet top-ups (via silent backend EACQ pairing).
final linkedCardsProvider = FutureProvider.autoDispose<List<LinkedCardModel>>((
  ref,
) {
  return ref.watch(
    linkedCardsByPurposeProvider(WorkerCardPurpose.payout).future,
  );
});

/// Fetches the worker's T-Bank Nominal Account held payouts, active E2C payout cards,
/// and live estimated debt offset before withdrawal.
final workerPayoutWalletProvider =
    FutureProvider.autoDispose<WorkerPayoutWallet>((ref) {
      if (!_watchActivePaymentSession(ref)) {
        return Future.value(WorkerPayoutWallet.empty);
      }
      return ref.watch(paymentRepositoryProvider).fetchWorkerPayoutWallet();
    });

/// Tracks in-flight card, wallet top-up, payout withdrawal, or B2B invoice mutations
final paymentMutationProvider =
    StateNotifierProvider.autoDispose<PaymentMutationNotifier, bool>((ref) {
      ref.watch(authSessionEpochProvider);
      return PaymentMutationNotifier(ref);
    });

class PaymentMutationNotifier extends StateNotifier<bool> {
  final Ref _ref;

  PaymentMutationNotifier(this._ref) : super(false);

  String _requireAuthenticatedWorkerId() {
    final isAuthenticated = _ref.read(isAuthenticatedProvider);
    final workerId = _extractUserId(_ref.read(currentUserProvider));
    if (!isAuthenticated || workerId.isEmpty) {
      throw ApiException('Необходима авторизация');
    }
    return workerId;
  }

  void _invalidateCardAndWalletCaches({bool includeWallet = false}) {
    _ref.invalidate(linkedCardsByPurposeProvider);
    _ref.invalidate(linkedCardsProvider);
    _ref.invalidate(workerPayoutWalletProvider);

    if (includeWallet) {
      final workerId = _extractUserId(_ref.read(currentUserProvider));
      if (workerId.isNotEmpty) {
        _ref.invalidate(workerWalletLedgerProvider(workerId));
      }
      _ref.invalidate(workerTransactionsProvider);
    }
  }

  /// Syncs cards, commission wallet, and nominal payout wallet after returning from T-Bank 3DS
  void syncAfterBankReturn({bool includeWallet = true}) {
    if (!mounted) return;
    _invalidateCardAndWalletCaches(includeWallet: includeWallet);
  }

  Future<CardLinkInitResult> initiateCardLinking({
    WorkerCardPurpose purpose = WorkerCardPurpose.payout,
  }) async {
    if (state) {
      throw ApiException('Привязка карты уже выполняется');
    }
    _requireAuthenticatedWorkerId();

    final keepAliveLink = _ref.keepAlive();
    state = true;
    try {
      return await _ref
          .read(paymentRepositoryProvider)
          .initiateCardLinking(purpose: purpose);
    } finally {
      if (mounted) state = false;
      keepAliveLink.close();
    }
  }

  Future<WalletTopUpResult> topUpWallet({
    required int amountKopeks,
    String paymentMethod = 'CARD',
    String? cardId,
    bool saveCard = false,
    String? idempotencyKey,
  }) async {
    if (state) {
      throw ApiException('Операция оплаты уже выполняется');
    }
    if (amountKopeks < _minTopUpKopeks || amountKopeks > _maxTopUpKopeks) {
      throw ApiException('Сумма пополнения должна быть от 100 ₽ до 150 000 ₽');
    }

    final workerId = _requireAuthenticatedWorkerId();
    final startEpoch = _ref.read(authSessionEpochProvider);
    final normalizedMethod = paymentMethod.trim().toUpperCase() == 'SBP'
        ? 'SBP'
        : 'CARD';
    final normalizedCardId =
        (normalizedMethod == 'CARD' &&
            cardId != null &&
            cardId.trim().isNotEmpty)
        ? cardId.trim()
        : null;
    final effectiveKey =
        (idempotencyKey != null && idempotencyKey.trim().length >= 8)
        ? idempotencyKey.trim()
        : _generateIdempotencyKey('wtopup', workerId);

    final keepAliveLink = _ref.keepAlive();
    state = true;
    try {
      final result = await _ref
          .read(paymentRepositoryProvider)
          .topUpWorkerWallet(
            amountKopeks: amountKopeks,
            paymentMethod: normalizedMethod,
            cardId: normalizedCardId,
            saveCard:
                normalizedMethod == 'CARD' &&
                normalizedCardId == null &&
                saveCard,
            idempotencyKey: effectiveKey,
          );

      if (!result.requiresBrowserRedirect &&
          mounted &&
          _ref.read(authSessionEpochProvider) == startEpoch) {
        _invalidateCardAndWalletCaches(includeWallet: true);
      }
      return result;
    } finally {
      if (mounted) state = false;
      keepAliveLink.close();
    }
  }

  Future<WorkerPayoutWithdrawResult> withdrawNominalPayouts({
    String? cardId,
    List<String>? paymentIds,
  }) async {
    if (state) {
      throw ApiException('Вывод средств уже выполняется');
    }
    _requireAuthenticatedWorkerId();

    final startEpoch = _ref.read(authSessionEpochProvider);
    final keepAliveLink = _ref.keepAlive();
    state = true;
    try {
      final result = await _ref
          .read(paymentRepositoryProvider)
          .withdrawNominalPayouts(cardId: cardId, paymentIds: paymentIds);

      if (mounted && _ref.read(authSessionEpochProvider) == startEpoch) {
        _invalidateCardAndWalletCaches(includeWallet: true);
      }
      return result;
    } finally {
      if (mounted) state = false;
      keepAliveLink.close();
    }
  }

  Future<void> setDefaultCard(String cardId) async {
    if (state) {
      throw ApiException('Операция уже выполняется');
    }
    _requireAuthenticatedWorkerId();

    final cleanCardId = cardId.trim();
    if (cleanCardId.isEmpty) {
      throw ApiException('Некорректный идентификатор карты');
    }

    final startEpoch = _ref.read(authSessionEpochProvider);
    final keepAliveLink = _ref.keepAlive();
    state = true;
    try {
      await _ref.read(paymentRepositoryProvider).setDefaultCard(cleanCardId);
      if (mounted && _ref.read(authSessionEpochProvider) == startEpoch) {
        _invalidateCardAndWalletCaches();
      }
    } finally {
      if (mounted) state = false;
      keepAliveLink.close();
    }
  }

  Future<void> unlinkCard(String cardId) async {
    if (state) {
      throw ApiException('Удаление карты уже выполняется');
    }
    _requireAuthenticatedWorkerId();

    final cleanCardId = cardId.trim();
    if (cleanCardId.isEmpty) {
      throw ApiException('Некорректный идентификатор карты');
    }

    final startEpoch = _ref.read(authSessionEpochProvider);
    final keepAliveLink = _ref.keepAlive();
    state = true;
    try {
      await _ref.read(paymentRepositoryProvider).unlinkCard(cleanCardId);
      if (mounted && _ref.read(authSessionEpochProvider) == startEpoch) {
        _invalidateCardAndWalletCaches();
      }
    } finally {
      if (mounted) state = false;
      keepAliveLink.close();
    }
  }

  Future<B2BInvoiceResult> createB2BInvoice({
    required String jobId,
    required String payerLegalType,
    required String payerName,
    required String payerInn,
    String? payerKpp,
    String? payerEmail,
  }) async {
    if (state) {
      throw ApiException('Формирование счёта уже выполняется');
    }
    _requireAuthenticatedWorkerId();

    final cleanJobId = jobId.trim();
    if (cleanJobId.isEmpty) {
      throw ApiException('Некорректный идентификатор заказа');
    }

    final startEpoch = _ref.read(authSessionEpochProvider);
    final keepAliveLink = _ref.keepAlive();
    state = true;
    try {
      final result = await _ref
          .read(paymentRepositoryProvider)
          .createB2BInvoice(
            jobId: cleanJobId,
            payerLegalType: payerLegalType,
            payerName: payerName,
            payerInn: payerInn,
            payerKpp: payerKpp,
            payerEmail: payerEmail,
          );

      if (mounted && _ref.read(authSessionEpochProvider) == startEpoch) {
        _ref.invalidate(jobDetailProvider(cleanJobId));
      }
      return result;
    } finally {
      if (mounted) state = false;
      keepAliveLink.close();
    }
  }
}

/// Paginated worker transaction history (10 items per page, supports direction filter)
final workerTransactionsProvider = AsyncNotifierProvider.family
    .autoDispose<
      WorkerTransactionsNotifier,
      PaginatedTransactionsState,
      String
    >(() {
      return WorkerTransactionsNotifier();
    });

class WorkerTransactionsNotifier
    extends AutoDisposeFamilyAsyncNotifier<PaginatedTransactionsState, String> {
  static const int _pageSize = 10;

  int _generation = 0;
  bool _hasActiveSession = false;

  @override
  Future<PaginatedTransactionsState> build(String arg) async {
    final gen = ++_generation;
    _hasActiveSession = _watchActivePaymentSession(ref);

    ref.onDispose(() {
      _generation++;
    });

    if (!_hasActiveSession) {
      return const PaginatedTransactionsState();
    }

    final result = await ref
        .watch(paymentRepositoryProvider)
        .fetchWorkerTransactions(page: 1, limit: _pageSize, direction: arg);

    if (gen != _generation) {
      return state.valueOrNull ?? const PaginatedTransactionsState();
    }
    return result;
  }

  Future<void> refresh({bool showLoading = true}) async {
    if (!_hasActiveSession) return;

    final gen = ++_generation;
    if (showLoading) {
      state = const AsyncValue.loading();
    }

    final nextState = await AsyncValue.guard(
      () => ref
          .read(paymentRepositoryProvider)
          .fetchWorkerTransactions(page: 1, limit: _pageSize, direction: arg),
    );

    if (gen != _generation) return;
    state = nextState;
  }

  Future<String?> loadMore() async {
    final current = state.valueOrNull;
    if (current == null ||
        !current.hasMore ||
        current.isLoadingMore ||
        !_hasActiveSession) {
      return null;
    }

    final gen = _generation;
    state = AsyncValue.data(current.copyWith(isLoadingMore: true));

    try {
      final nextPage = current.page + 1;
      final nextResult = await ref
          .read(paymentRepositoryProvider)
          .fetchWorkerTransactions(
            page: nextPage,
            limit: _pageSize,
            direction: arg,
          );

      if (gen != _generation) return null;

      final latest = state.valueOrNull ?? current;
      final existingIds = latest.items.map((t) => t.id).toSet();
      final uniqueNew = nextResult.items
          .where((t) => !existingIds.contains(t.id))
          .toList();

      state = AsyncValue.data(
        latest.copyWith(
          items: [...latest.items, ...uniqueNew],
          page: nextPage,
          total: nextResult.total,
          hasMore: nextResult.hasMore,
          isLoadingMore: false,
        ),
      );
      return null;
    } catch (err) {
      if (gen != _generation) return null;
      final latest = state.valueOrNull ?? current;
      state = AsyncValue.data(latest.copyWith(isLoadingMore: false));
      return err is ApiException
          ? err.message
          : ApiException.fromDioException(err).message;
    }
  }
}
