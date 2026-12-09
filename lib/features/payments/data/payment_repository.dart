import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import 'payment_model.dart';

enum WorkerCardPurpose {
  /// Acquiring (EACQ) cards used to top up worker wallet and pay commission debt
  payment('PAYMENT'),

  /// Payout (E2C) cards used to receive Safe Deal earnings & withdraw held funds
  payout('PAYOUT');

  final String apiValue;
  const WorkerCardPurpose(this.apiValue);
}

int? _parseOptionalInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.round();
  final trimmed = value.toString().trim();
  if (trimmed.isEmpty) return null;
  return int.tryParse(trimmed) ?? double.tryParse(trimmed)?.round();
}

String? _firstNonEmptyString(List<dynamic> values) {
  for (final value in values) {
    if (value == null) continue;
    final trimmed = value.toString().trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return null;
}

class WalletTopUpResult {
  final String status;
  final bool requiresBrowserRedirect;
  final String? paymentUrl;
  final String? paymentId;
  final int debtDeductedKopeks;
  final int walletCreditedKopeks;
  final int? balanceAfterKopeks;
  final String message;

  const WalletTopUpResult({
    required this.status,
    required this.requiresBrowserRedirect,
    this.paymentUrl,
    this.paymentId,
    this.debtDeductedKopeks = 0,
    this.walletCreditedKopeks = 0,
    this.balanceAfterKopeks,
    required this.message,
  });

  factory WalletTopUpResult.fromJson(JsonMap rawJson) {
    final JsonMap json = rawJson['data'] is Map
        ? JsonMap.from(rawJson['data'] as Map)
        : rawJson;

    final paymentUrl = _firstNonEmptyString([
      json['paymentUrl'],
      json['payment_url'],
      json['PaymentURL'],
    ]);
    final hasUrl = paymentUrl != null;

    final status =
        (_firstNonEmptyString([json['status']]) ??
                (hasUrl ? 'PENDING' : 'CONFIRMED'))
            .toUpperCase();

    final requiresRedirect =
        status != 'CONFIRMED' &&
        hasUrl &&
        json['requiresBrowserRedirect'] != false;

    return WalletTopUpResult(
      status: status,
      requiresBrowserRedirect: requiresRedirect,
      paymentUrl: paymentUrl,
      paymentId: _firstNonEmptyString([json['paymentId'], json['payment_id']]),
      debtDeductedKopeks:
          _parseOptionalInt(
            json['debtDeductedKopeks'] ?? json['debt_deducted_kopeks'],
          ) ??
          0,
      walletCreditedKopeks:
          _parseOptionalInt(
            json['walletCreditedKopeks'] ?? json['wallet_credited_kopeks'],
          ) ??
          0,
      balanceAfterKopeks: _parseOptionalInt(
        json['balanceAfterKopeks'] ?? json['balance_after_kopeks'],
      ),
      message:
          _firstNonEmptyString([json['message'], rawJson['message']]) ??
          'Операция выполнена',
    );
  }
}

class PayoutCardSummary {
  final String id;
  final String cardMask;
  final String? cardType;
  final String? expDate;
  final bool isDefault;

  const PayoutCardSummary({
    required this.id,
    required this.cardMask,
    this.cardType,
    this.expDate,
    required this.isDefault,
  });

  String get displayPan {
    final digits = cardMask.replaceAll(RegExp(r'\D'), '');
    if (digits.length >= 4) {
      return '•••• ${digits.substring(digits.length - 4)}';
    }
    return cardMask.isNotEmpty ? cardMask : 'Карта для выплат';
  }

  String get formattedExpDate {
    final raw = (expDate ?? '').trim();
    if (raw.isEmpty) return '';
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 4) {
      return '${digits.substring(0, 2)}/${digits.substring(2)}';
    }
    return raw;
  }

  String get subtitle {
    final parts = <String>[
      if (cardType != null && cardType!.trim().isNotEmpty)
        cardType!.trim().toUpperCase(),
      if (formattedExpDate.isNotEmpty) 'до $formattedExpDate',
    ];
    return parts.isEmpty ? 'Карта для получения выплат' : parts.join(' • ');
  }

  factory PayoutCardSummary.fromJson(JsonMap json) {
    return PayoutCardSummary(
      id: _firstNonEmptyString([json['id']]) ?? '',
      cardMask:
          _firstNonEmptyString([json['card_mask'], json['cardMask']]) ?? '',
      cardType: _firstNonEmptyString([json['card_type'], json['cardType']]),
      expDate: _firstNonEmptyString([json['exp_date'], json['expDate']]),
      isDefault: json['is_default'] == true || json['isDefault'] == true,
    );
  }
}

class HeldPayoutDeal {
  final String paymentId;
  final String jobId;
  final String? jobDescription;
  final int amountKopeks;
  final String payoutStatus; // 'AWAITING_CARD' | 'FAILED'
  final String? errorMessage;
  final DateTime? createdAt;

  const HeldPayoutDeal({
    required this.paymentId,
    required this.jobId,
    this.jobDescription,
    required this.amountKopeks,
    required this.payoutStatus,
    this.errorMessage,
    this.createdAt,
  });

  bool get isFailed => payoutStatus == 'FAILED';

  factory HeldPayoutDeal.fromJson(JsonMap json) {
    final createdRaw = json['createdAt'] ?? json['created_at'];
    return HeldPayoutDeal(
      paymentId:
          _firstNonEmptyString([json['paymentId'], json['payment_id']]) ?? '',
      jobId: _firstNonEmptyString([json['jobId'], json['job_id']]) ?? '',
      jobDescription: _firstNonEmptyString([
        json['jobDescription'],
        json['job_description'],
      ]),
      amountKopeks:
          _parseOptionalInt(json['amountKopeks'] ?? json['amount_kopeks']) ?? 0,
      payoutStatus:
          (_firstNonEmptyString([
                    json['payoutStatus'],
                    json['payout_status'],
                  ]) ??
                  'AWAITING_CARD')
              .toUpperCase(),
      errorMessage: _firstNonEmptyString([
        json['errorMessage'],
        json['error_message'],
      ]),
      createdAt: createdRaw != null
          ? DateTime.tryParse(createdRaw.toString().trim())
          : null,
    );
  }
}

class WorkerPayoutWallet {
  final int availableKopeks;
  final int processingKopeks;
  final int pendingDebtKopeks;
  final int estimatedDebtOffsetKopeks;
  final int estimatedNetWithdrawKopeks;
  final int heldDealsCount;
  final bool hasActivePayoutCard;
  final PayoutCardSummary? defaultPayoutCard;
  final List<PayoutCardSummary> payoutCards;
  final List<HeldPayoutDeal> heldDeals;

  const WorkerPayoutWallet({
    required this.availableKopeks,
    required this.processingKopeks,
    required this.pendingDebtKopeks,
    required this.estimatedDebtOffsetKopeks,
    required this.estimatedNetWithdrawKopeks,
    required this.heldDealsCount,
    required this.hasActivePayoutCard,
    this.defaultPayoutCard,
    this.payoutCards = const <PayoutCardSummary>[],
    this.heldDeals = const <HeldPayoutDeal>[],
  });

  static const WorkerPayoutWallet empty = WorkerPayoutWallet(
    availableKopeks: 0,
    processingKopeks: 0,
    pendingDebtKopeks: 0,
    estimatedDebtOffsetKopeks: 0,
    estimatedNetWithdrawKopeks: 0,
    heldDealsCount: 0,
    hasActivePayoutCard: false,
  );

  bool get hasAvailableFunds => availableKopeks > 0;
  bool get hasProcessingFunds => processingKopeks > 0;
  bool get isFullyAbsorbedByDebt =>
      availableKopeks > 0 && estimatedNetWithdrawKopeks <= 0;

  factory WorkerPayoutWallet.fromJson(JsonMap rawJson) {
    final JsonMap json = rawJson['data'] is Map
        ? JsonMap.from(rawJson['data'] as Map)
        : rawJson;

    final rawCards = json['payoutCards'] is List
        ? json['payoutCards'] as List<dynamic>
        : const <dynamic>[];
    final payoutCards = rawCards
        .whereType()
        .map((e) => PayoutCardSummary.fromJson(JsonMap.from(e)))
        .where((c) => c.id.isNotEmpty)
        .toList();

    final rawDeals = json['heldDeals'] is List
        ? json['heldDeals'] as List<dynamic>
        : const <dynamic>[];
    final heldDeals = rawDeals
        .whereType()
        .map((e) => HeldPayoutDeal.fromJson(JsonMap.from(e)))
        .where((d) => d.paymentId.isNotEmpty)
        .toList();

    final defaultCard = json['defaultPayoutCard'] is Map
        ? PayoutCardSummary.fromJson(
            JsonMap.from(json['defaultPayoutCard'] as Map),
          )
        : (payoutCards.isNotEmpty ? payoutCards.first : null);

    final availableKopeks = _parseOptionalInt(json['availableKopeks']) ?? 0;
    final pendingDebtKopeks = _parseOptionalInt(json['pendingDebtKopeks']) ?? 0;
    final estimatedDebtOffsetKopeks =
        _parseOptionalInt(json['estimatedDebtOffsetKopeks']) ??
        (availableKopeks < pendingDebtKopeks
            ? availableKopeks
            : pendingDebtKopeks);
    final estimatedNetWithdrawKopeks =
        _parseOptionalInt(json['estimatedNetWithdrawKopeks']) ??
        (availableKopeks - estimatedDebtOffsetKopeks).clamp(0, availableKopeks);

    return WorkerPayoutWallet(
      availableKopeks: availableKopeks,
      processingKopeks: _parseOptionalInt(json['processingKopeks']) ?? 0,
      pendingDebtKopeks: pendingDebtKopeks,
      estimatedDebtOffsetKopeks: estimatedDebtOffsetKopeks,
      estimatedNetWithdrawKopeks: estimatedNetWithdrawKopeks,
      heldDealsCount:
          _parseOptionalInt(json['heldDealsCount']) ?? heldDeals.length,
      hasActivePayoutCard:
          json['hasActivePayoutCard'] == true || payoutCards.isNotEmpty,
      defaultPayoutCard: defaultCard,
      payoutCards: payoutCards,
      heldDeals: heldDeals,
    );
  }
}

class WorkerPayoutWithdrawResult {
  final String message;
  final String? cardId;
  final String? cardMask;
  final int initiatedCount;
  final int offsetOnlyCount;
  final int failedCount;
  final int totalInitiatedKopeks;
  final int totalDebtOffsetKopeks;

  const WorkerPayoutWithdrawResult({
    required this.message,
    this.cardId,
    this.cardMask,
    required this.initiatedCount,
    required this.offsetOnlyCount,
    required this.failedCount,
    required this.totalInitiatedKopeks,
    required this.totalDebtOffsetKopeks,
  });

  bool get hasFailures => failedCount > 0;

  factory WorkerPayoutWithdrawResult.fromJson(JsonMap rawJson) {
    final JsonMap data = rawJson['data'] is Map
        ? JsonMap.from(rawJson['data'] as Map)
        : rawJson;

    return WorkerPayoutWithdrawResult(
      message:
          _firstNonEmptyString([rawJson['message'], data['message']]) ??
          'Запрос на вывод средств отправлен',
      cardId: _firstNonEmptyString([data['cardId'], data['card_id']]),
      cardMask: _firstNonEmptyString([data['cardMask'], data['card_mask']]),
      initiatedCount: _parseOptionalInt(data['initiatedCount']) ?? 0,
      offsetOnlyCount: _parseOptionalInt(data['offsetOnlyCount']) ?? 0,
      failedCount: _parseOptionalInt(data['failedCount']) ?? 0,
      totalInitiatedKopeks:
          _parseOptionalInt(data['totalInitiatedKopeks']) ?? 0,
      totalDebtOffsetKopeks:
          _parseOptionalInt(data['totalDebtOffsetKopeks']) ?? 0,
    );
  }
}

final paymentRepositoryProvider = Provider<PaymentRepository>((ref) {
  return PaymentRepository(ref.watch(apiClientProvider));
});

class PaymentRepository {
  final ApiClient _api;

  PaymentRepository(this._api);

  /// Syncs with T-Bank and returns active cards for the requested purpose.
  /// GET /api/payments/cards?purpose=PAYMENT|PAYOUT
  Future<List<LinkedCardModel>> fetchLinkedCards({
    WorkerCardPurpose purpose = WorkerCardPurpose.payment,
  }) async {
    try {
      final response = await _api.dio.get(
        '/payments/cards',
        queryParameters: {'purpose': purpose.apiValue},
      );
      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};
      final rawList = body['data'] is List
          ? body['data'] as List<dynamic>
          : (response.data is List
                ? response.data as List<dynamic>
                : const <dynamic>[]);

      return rawList
          .whereType()
          .map((e) => LinkedCardModel.fromJson(JsonMap.from(e)))
          .where((c) => c.id.isNotEmpty)
          .toList();
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// Initiates T-Bank 3DSHOLD card linking and returns the verification URL.
  /// POST /api/payments/cards/link
  Future<CardLinkInitResult> initiateCardLinking({
    WorkerCardPurpose purpose = WorkerCardPurpose.payment,
  }) async {
    try {
      final response = await _api.dio.post(
        '/payments/cards/link',
        data: {'purpose': purpose.apiValue},
      );
      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};

      final result = CardLinkInitResult.fromJson(body);
      if (result.paymentUrl.trim().isEmpty) {
        throw ApiException('Не удалось получить ссылку для привязки карты');
      }
      return result;
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// Tops up the worker's wallet balance via linked EACQ card or new card.
  /// POST /api/payments/worker/wallet/topup

  Future<WalletTopUpResult> topUpWorkerWallet({
    required int amountKopeks,
    String paymentMethod = 'CARD', // 'SBP' | 'CARD'
    String? cardId,
    bool saveCard = false,
    required String idempotencyKey,
  }) async {
    final cleanKey = idempotencyKey.trim();
    if (cleanKey.length < 8) {
      throw ApiException('Некорректный ключ идемпотентности операции');
    }

    final normalizedMethod = paymentMethod.trim().toUpperCase() == 'SBP'
        ? 'SBP'
        : 'CARD';
    final cleanCardId = cardId?.trim();
    final hasCardId =
        normalizedMethod == 'CARD' &&
        cleanCardId != null &&
        cleanCardId.isNotEmpty;

    try {
      final response = await _api.dio.post(
        '/payments/worker/wallet/topup',
        data: {
          'amountKopeks': amountKopeks,
          'paymentMethod': normalizedMethod,
          if (hasCardId) 'cardId': cleanCardId,
          'saveCard': normalizedMethod == 'CARD' && !hasCardId && saveCard,
          'idempotencyKey': cleanKey,
        },
        options: Options(headers: {'Idempotency-Key': cleanKey}),
      );

      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};
      final result = WalletTopUpResult.fromJson(body);

      if (result.status != 'CONFIRMED' &&
          !result.requiresBrowserRedirect &&
          result.paymentUrl == null) {
        throw ApiException('Не удалось получить ссылку на страницу оплаты');
      }

      return result;
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// Fetches funds held on T-Bank's Nominal Account (`AWAITING_CARD` / `FAILED`)
  /// alongside active E2C payout cards and live estimated debt offset.
  /// GET /api/payments/worker/payout-wallet
  Future<WorkerPayoutWallet> fetchWorkerPayoutWallet() async {
    try {
      final response = await _api.dio.get('/payments/worker/payout-wallet');
      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};
      return WorkerPayoutWallet.fromJson(body);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// Withdraws held Safe Deal payouts from T-Bank's Nominal Account to the
  /// worker's active E2C payout card (auto-deducting pending commission debt).
  /// POST /api/payments/worker/payout-wallet/withdraw
  Future<WorkerPayoutWithdrawResult> withdrawNominalPayouts({
    String? cardId,
    List<String>? paymentIds,
  }) async {
    final cleanCardId = cardId?.trim();
    final cleanPaymentIds = paymentIds
        ?.map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList();

    try {
      final response = await _api.dio.post(
        '/payments/worker/payout-wallet/withdraw',
        data: {
          if (cleanCardId != null && cleanCardId.isNotEmpty)
            'cardId': cleanCardId,
          if (cleanPaymentIds != null && cleanPaymentIds.isNotEmpty)
            'paymentIds': cleanPaymentIds,
        },
      );
      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};
      return WorkerPayoutWithdrawResult.fromJson(body);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// Sets a linked card as the default card.
  /// PATCH /api/payments/cards/:cardId/default
  Future<void> setDefaultCard(String cardId) async {
    final cleanId = cardId.trim();
    if (cleanId.isEmpty) {
      throw ApiException('Некорректный идентификатор карты');
    }

    try {
      await _api.dio.patch(
        '/payments/cards/${Uri.encodeComponent(cleanId)}/default',
        data: const <String, dynamic>{},
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// Unlinks a card in both T-Bank and PostgreSQL.
  /// DELETE /api/payments/cards/:cardId
  Future<void> unlinkCard(String cardId) async {
    final cleanId = cardId.trim();
    if (cleanId.isEmpty) {
      throw ApiException('Некорректный идентификатор карты');
    }

    try {
      await _api.dio.delete('/payments/cards/${Uri.encodeComponent(cleanId)}');
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// Issues an official B2B invoice for IP / OOO customers via T-Bank Business API.
  /// POST /api/payments/b2b/invoice
  Future<B2BInvoiceResult> createB2BInvoice({
    required String jobId,
    required String payerLegalType, // 'IP' | 'OOO'
    required String payerName,
    required String payerInn,
    String? payerKpp,
    String? payerEmail,
  }) async {
    try {
      final response = await _api.dio.post(
        '/payments/b2b/invoice',
        data: {
          'jobId': jobId.trim(),
          'payerLegalType': payerLegalType.trim().toUpperCase(),
          'payerName': payerName.trim(),
          'payerInn': payerInn.trim(),
          if (payerKpp != null && payerKpp.trim().isNotEmpty)
            'payerKpp': payerKpp.trim(),
          if (payerEmail != null && payerEmail.trim().isNotEmpty)
            'payerEmail': payerEmail.trim(),
        },
      );

      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};
      return B2BInvoiceResult.fromJson(body);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  /// Fetches paginated incoming & outgoing transactions for the worker.
  /// GET /api/payments/worker/transactions
  Future<PaginatedTransactionsState> fetchWorkerTransactions({
    int page = 1,
    int limit = 10,
    String direction = 'ALL',
  }) async {
    final safePage = page < 1 ? 1 : page;
    final safeLimit = limit.clamp(1, 50);
    final safeDirection = direction.trim().toUpperCase();

    try {
      final response = await _api.dio.get(
        '/payments/worker/transactions',
        queryParameters: {
          'page': safePage.toString(),
          'limit': safeLimit.toString(),
          'direction': safeDirection.isEmpty ? 'ALL' : safeDirection,
        },
      );

      final body = response.data is Map
          ? JsonMap.from(response.data as Map)
          : <String, dynamic>{};

      final rawList = body['data'] is List
          ? body['data'] as List<dynamic>
          : const <dynamic>[];
      final items = rawList
          .whereType()
          .map((e) => WorkerTransactionModel.fromJson(JsonMap.from(e)))
          .where((t) => t.id.isNotEmpty)
          .toList();

      final meta = body['meta'] is Map
          ? JsonMap.from(body['meta'] as Map)
          : <String, dynamic>{};

      final total = _parseOptionalInt(meta['total']) ?? items.length;
      final bool hasMore =
          items.isNotEmpty &&
          (meta.containsKey('hasMore')
              ? meta['hasMore'] == true
              : (safePage * safeLimit) < total);

      return PaginatedTransactionsState(
        items: items,
        page: safePage,
        total: total,
        hasMore: hasMore,
        isLoadingMore: false,
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }
}
