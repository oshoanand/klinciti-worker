import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/providers/auth_provider.dart';
import '../../jobs/providers/job_provider.dart';
import '../../wallet/providers/worker_wallet_provider.dart';
import '../data/payment_model.dart';
import '../data/payment_repository.dart';

export '../data/payment_model.dart';

bool _watchActivePaymentSession(Ref ref) {
  final isAuthenticated = ref.watch(isAuthenticatedProvider);
  final userId = ref.watch(
    currentUserProvider.select((u) => u?['id']?.toString().trim()),
  );
  ref.watch(authSessionEpochProvider);
  return isAuthenticated && userId != null && userId.isNotEmpty;
}

/// Fetches and syncs the authenticated worker's linked T-Bank cards
final linkedCardsProvider = FutureProvider.autoDispose<List<LinkedCardModel>>((
  ref,
) {
  if (!_watchActivePaymentSession(ref)) {
    return Future.value(const []);
  }
  return ref.watch(paymentRepositoryProvider).fetchLinkedCards();
});

/// Tracks in-flight card or B2B invoice mutations
final paymentMutationProvider =
    StateNotifierProvider.autoDispose<PaymentMutationNotifier, bool>((ref) {
      ref.watch(authSessionEpochProvider);
      return PaymentMutationNotifier(ref);
    });

class PaymentMutationNotifier extends StateNotifier<bool> {
  final Ref _ref;

  PaymentMutationNotifier(this._ref) : super(false);

  Future<CardLinkInitResult> initiateCardLinking() async {
    if (state) {
      throw StateError('Привязка карты уже выполняется');
    }

    final keepAliveLink = _ref.keepAlive();
    state = true;
    try {
      return await _ref.read(paymentRepositoryProvider).initiateCardLinking();
    } finally {
      keepAliveLink.close();
      if (mounted) state = false;
    }
  }

  Future<void> setDefaultCard(String cardId) async {
    if (state) {
      throw StateError('Операция уже выполняется');
    }

    final keepAliveLink = _ref.keepAlive();
    state = true;
    try {
      await _ref.read(paymentRepositoryProvider).setDefaultCard(cardId);
      if (mounted) {
        _ref.invalidate(linkedCardsProvider);
        _ref.invalidate(workerSavedCardsProvider);
      }
    } finally {
      keepAliveLink.close();
      if (mounted) state = false;
    }
  }

  Future<void> unlinkCard(String cardId) async {
    if (state) {
      throw StateError('Удаление карты уже выполняется');
    }

    final keepAliveLink = _ref.keepAlive();
    state = true;
    try {
      await _ref.read(paymentRepositoryProvider).unlinkCard(cardId);
      if (mounted) {
        _ref.invalidate(linkedCardsProvider);
        _ref.invalidate(workerSavedCardsProvider);
      }
    } finally {
      keepAliveLink.close();
      if (mounted) state = false;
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
      throw StateError('Формирование счета уже выполняется');
    }

    final keepAliveLink = _ref.keepAlive();
    state = true;
    try {
      final result = await _ref
          .read(paymentRepositoryProvider)
          .createB2BInvoice(
            jobId: jobId,
            payerLegalType: payerLegalType,
            payerName: payerName,
            payerInn: payerInn,
            payerKpp: payerKpp,
            payerEmail: payerEmail,
          );

      if (mounted) {
        _ref.invalidate(jobDetailProvider(jobId));
      }
      return result;
    } finally {
      keepAliveLink.close();
      if (mounted) state = false;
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
      return Completer<PaginatedTransactionsState>().future;
    }

    final result = await ref
        .watch(paymentRepositoryProvider)
        .fetchWorkerTransactions(page: 1, limit: _pageSize, direction: arg);

    if (gen != _generation) {
      return Completer<PaginatedTransactionsState>().future;
    }
    return result;
  }

  Future<void> refresh({bool showLoading = true}) async {
    if (!_hasActiveSession) return;

    final gen = _generation;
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

  Future<void> loadMore() async {
    final current = state.valueOrNull;
    if (current == null ||
        !current.hasMore ||
        current.isLoadingMore ||
        !_hasActiveSession) {
      return;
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

      if (gen != _generation) return;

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
    } catch (_) {
      if (gen != _generation) return;
      final latest = state.valueOrNull ?? current;
      state = AsyncValue.data(latest.copyWith(isLoadingMore: false));
    }
  }
}
