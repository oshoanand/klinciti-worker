typedef JsonMap = Map<String, dynamic>;

String formatRubFromKopeks(int kopeks, {bool showPlusSign = false}) {
  final isNegative = kopeks < 0;
  final absKopeks = kopeks.abs();
  final rub = absKopeks ~/ 100;
  final rem = absKopeks % 100;

  final rubStr = rub.toString().replaceAllMapped(
    RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]} ',
  );

  final formatted = rem == 0
      ? '$rubStr ₽'
      : '$rubStr,${rem.toString().padLeft(2, '0')} ₽';

  if (isNegative) return '-$formatted';
  if (showPlusSign && kopeks > 0) return '+$formatted';
  return formatted;
}

int parseKopeksValue(dynamic value) {
  if (value == null) return 0;
  if (value is int) return value;
  if (value is num) return value.round();
  return int.tryParse(value.toString()) ?? 0;
}

bool _parseBoolValue(dynamic value, {required bool fallback}) {
  if (value == null) return fallback;
  if (value is bool) return value;
  if (value is num) return value != 0;
  final lower = value.toString().toLowerCase();
  if (lower == 'true' || lower == '1') return true;
  if (lower == 'false' || lower == '0') return false;
  return fallback;
}

class WorkerWalletSnapshot {
  final String workerId;
  final int balanceKopeks;
  final int debtLimitKopeks; // Always negative, e.g. -300000 (-3 000 ₽)
  final bool canAcceptCash;
  final bool manualCashBan;
  final DateTime? debtBlockedAt;

  const WorkerWalletSnapshot({
    required this.workerId,
    required this.balanceKopeks,
    required this.debtLimitKopeks,
    required this.canAcceptCash,
    required this.manualCashBan,
    this.debtBlockedAt,
  });

  bool get hasDebt => balanceKopeks < 0;

  /// Positive integer representing current debt owed to the platform
  int get debtKopeks => balanceKopeks < 0 ? -balanceKopeks : 0;

  /// Positive integer representing maximum allowed debt cap
  int get debtCapKopeks => debtLimitKopeks.abs();

  /// Remaining headroom before cash orders are auto-blocked
  int get remainingCashHeadroomKopeks {
    final normalizedLimit = -debtCapKopeks;
    final diff = balanceKopeks - normalizedLimit;
    return diff > 0 ? diff : 0;
  }

  /// Ratio from 0.0 to 1.0 representing how full the debt cap is
  double get debtUsageRatio {
    if (debtCapKopeks <= 0 || !hasDebt) return 0.0;
    return (debtKopeks / debtCapKopeks).clamp(0.0, 1.0);
  }

  int get debtUsagePercent => (debtUsageRatio * 100).round();

  bool get isCashBlocked => !canAcceptCash || manualCashBan;

  bool get isApproachingLimit =>
      !isCashBlocked && hasDebt && debtUsageRatio >= 0.7;

  /// True when blocked due to debt for more than 48 hours
  bool get isOverdue =>
      debtBlockedAt != null &&
      hasDebt &&
      DateTime.now().difference(debtBlockedAt!.toLocal()).inHours >= 48;

  factory WorkerWalletSnapshot.fromJson(JsonMap json) {
    final blockedRaw = json['debt_blocked_at'] ?? json['debtBlockedAt'];
    final rawLimit = parseKopeksValue(
      json['debt_limit_kopeks'] ?? json['debtLimitKopeks'] ?? -300000,
    );

    return WorkerWalletSnapshot(
      workerId: (json['worker_id'] ?? json['workerId'] ?? '').toString(),
      balanceKopeks: parseKopeksValue(
        json['balance_kopeks'] ?? json['balanceKopeks'],
      ),
      debtLimitKopeks: rawLimit > 0 ? -rawLimit : rawLimit,
      canAcceptCash: _parseBoolValue(
        json['can_accept_cash'] ?? json['canAcceptCash'],
        fallback: true,
      ),
      manualCashBan: _parseBoolValue(
        json['manual_cash_ban'] ?? json['manualCashBan'],
        fallback: false,
      ),
      debtBlockedAt: blockedRaw != null
          ? DateTime.tryParse(blockedRaw.toString())
          : null,
    );
  }
}

class WorkerLedgerEntry {
  final String id;
  final String entryType;
  final int amountKopeks;
  final int balanceAfterKopeks;
  final String? jobId;
  final String? reference;
  final String? note;
  final DateTime? createdAt;

  const WorkerLedgerEntry({
    required this.id,
    required this.entryType,
    required this.amountKopeks,
    required this.balanceAfterKopeks,
    this.jobId,
    this.reference,
    this.note,
    this.createdAt,
  });

  bool get isCredit => amountKopeks > 0;
  bool get isDebit => amountKopeks < 0;

  String get displayTitle {
    switch (entryType.toUpperCase()) {
      case 'CASH_COMMISSION_DEBIT':
        return 'Комиссия за наличный заказ';
      case 'DEBT_SETTLEMENT':
        return 'Погашение задолженности';
      case 'ONLINE_OFFSET':
      case 'PAYOUT_OFFSET':
        return 'Зачет из онлайн-заказа';
      case 'DISPUTE_REVERSAL':
        return 'Возврат комиссии по спору';
      case 'MANUAL_ADJUSTMENT':
        return 'Корректировка баланса';
      default:
        return 'Операция по кошельку';
    }
  }

  factory WorkerLedgerEntry.fromJson(JsonMap json) {
    final createdRaw = json['created_at'] ?? json['createdAt'];
    return WorkerLedgerEntry(
      id: (json['id'] ?? '').toString(),
      entryType: (json['entry_type'] ?? json['entryType'] ?? '')
          .toString()
          .toUpperCase(),
      amountKopeks: parseKopeksValue(
        json['amount_kopeks'] ?? json['amountKopeks'],
      ),
      balanceAfterKopeks: parseKopeksValue(
        json['balance_after_kopeks'] ?? json['balanceAfterKopeks'],
      ),
      jobId: (json['job_id'] ?? json['jobId'])?.toString(),
      reference: (json['reference'] ?? json['ref'])?.toString(),
      note: (json['note'] ?? json['description'] ?? json['reason'])?.toString(),
      createdAt: createdRaw != null
          ? DateTime.tryParse(createdRaw.toString())
          : null,
    );
  }
}

class WorkerWalletLedgerResponse {
  final WorkerWalletSnapshot wallet;
  final List<WorkerLedgerEntry> entries;

  const WorkerWalletLedgerResponse({
    required this.wallet,
    required this.entries,
  });

  factory WorkerWalletLedgerResponse.fromJson(JsonMap raw) {
    final json = raw['data'] is Map ? JsonMap.from(raw['data'] as Map) : raw;
    final walletMap = json['wallet'] is Map
        ? JsonMap.from(json['wallet'] as Map)
        : <String, dynamic>{};
    final rawEntries = (json['entries'] as List<dynamic>?) ?? const [];

    return WorkerWalletLedgerResponse(
      wallet: WorkerWalletSnapshot.fromJson(walletMap),
      entries: rawEntries
          .whereType()
          .map((e) => WorkerLedgerEntry.fromJson(JsonMap.from(e)))
          .toList(),
    );
  }
}

class WorkerConfirmCashResult {
  final String message;
  final WorkerWalletSnapshot? wallet;

  const WorkerConfirmCashResult({required this.message, this.wallet});

  factory WorkerConfirmCashResult.fromJson(JsonMap json) {
    return WorkerConfirmCashResult(
      message: (json['message'] ?? 'Оплата наличными зафиксирована').toString(),
      wallet: json['wallet'] is Map
          ? WorkerWalletSnapshot.fromJson(JsonMap.from(json['wallet'] as Map))
          : null,
    );
  }
}

class WorkerSavedCard {
  final String id;
  final String cardId; // Bank/T-Bank CardId or RebillId
  final String pan; // Masked PAN e.g. "430000******0777"
  final String? expDate;
  final bool isDefault;

  const WorkerSavedCard({
    required this.id,
    required this.cardId,
    required this.pan,
    this.expDate,
    this.isDefault = false,
  });

  String get displayPan {
    final digits = pan.replaceAll(RegExp(r'[^0-9*]'), '');
    if (digits.length >= 4) {
      return '•••• ${digits.substring(digits.length - 4)}';
    }
    return pan.isNotEmpty ? pan : 'Банковская карта';
  }

  factory WorkerSavedCard.fromJson(JsonMap json) {
    final id = (json['id'] ?? json['card_id'] ?? json['cardId'] ?? '')
        .toString();
    final bankCardId =
        (json['card_id'] ??
                json['cardId'] ??
                json['rebill_id'] ??
                json['rebillId'] ??
                id)
            .toString();

    return WorkerSavedCard(
      id: id,
      cardId: bankCardId,
      pan: (json['pan'] ?? json['masked_pan'] ?? json['maskedCard'] ?? '')
          .toString(),
      expDate: (json['exp_date'] ?? json['expDate'])?.toString(),
      isDefault:
          json['is_default'] == true ||
          json['isDefault'] == true ||
          json['is_default'] == 1,
    );
  }
}

class WorkerDebtPaymentResult {
  final String message;
  final String? paymentUrl;
  final String? paymentId;
  final String status;
  final WorkerWalletSnapshot? wallet;

  const WorkerDebtPaymentResult({
    required this.message,
    this.paymentUrl,
    this.paymentId,
    this.status = 'NEW',
    this.wallet,
  });

  bool get requiresBrowserRedirect =>
      paymentUrl != null && paymentUrl!.trim().isNotEmpty;

  factory WorkerDebtPaymentResult.fromJson(JsonMap raw) {
    final json = raw['data'] is Map ? JsonMap.from(raw['data'] as Map) : raw;
    return WorkerDebtPaymentResult(
      message: (json['message'] ?? 'Платеж инициирован').toString(),
      paymentUrl:
          (json['paymentUrl'] ?? json['payment_url'] ?? json['PaymentURL'])
              ?.toString(),
      paymentId: (json['paymentId'] ?? json['payment_id'])?.toString(),
      status: (json['status'] ?? 'NEW').toString().toUpperCase(),
      wallet: json['wallet'] is Map
          ? WorkerWalletSnapshot.fromJson(JsonMap.from(json['wallet'] as Map))
          : null,
    );
  }
}
