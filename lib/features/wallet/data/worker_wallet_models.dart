import 'dart:convert';

typedef JsonMap = Map<String, dynamic>;

String? _firstNonEmpty(List<dynamic> values) {
  for (final value in values) {
    if (value == null) continue;
    final trimmed = value.toString().trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return null;
}

JsonMap _parseJsonMap(dynamic raw) {
  if (raw is Map) return JsonMap.from(raw);
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return JsonMap.from(decoded);
    } catch (_) {}
  }
  return const <String, dynamic>{};
}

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
  final trimmed = value.toString().trim();
  if (trimmed.isEmpty) return 0;
  return int.tryParse(trimmed) ?? double.tryParse(trimmed)?.round() ?? 0;
}

bool _parseBoolValue(dynamic value, {required bool fallback}) {
  if (value == null) return fallback;
  if (value is bool) return value;
  if (value is num) return value != 0;
  final lower = value.toString().trim().toLowerCase();
  if (lower == 'true' || lower == '1') return true;
  if (lower == 'false' || lower == '0') return false;
  return fallback;
}

class WorkerWalletSnapshot {
  final String workerId;
  final int balanceKopeks;
  final int debtLimitKopeks; // Non-positive, e.g. -300000 (-3 000 ₽) or 0
  final bool canAcceptCash;
  final bool manualCashBan;
  final DateTime? debtBlockedAt;
  final DateTime? debtSince;

  const WorkerWalletSnapshot({
    required this.workerId,
    required this.balanceKopeks,
    required this.debtLimitKopeks,
    required this.canAcceptCash,
    required this.manualCashBan,
    this.debtBlockedAt,
    this.debtSince,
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
    if (!hasDebt) return 0.0;
    if (debtCapKopeks <= 0) return 1.0;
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
    final debtSinceRaw = json['debt_since'] ?? json['debtSince'];
    final rawLimit = parseKopeksValue(
      json['debt_limit_kopeks'] ?? json['debtLimitKopeks'] ?? -300000,
    );

    return WorkerWalletSnapshot(
      workerId: _firstNonEmpty([json['worker_id'], json['workerId']]) ?? '',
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
          ? DateTime.tryParse(blockedRaw.toString().trim())
          : null,
      debtSince: debtSinceRaw != null
          ? DateTime.tryParse(debtSinceRaw.toString().trim())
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
  final JsonMap metadata;
  final DateTime? createdAt;

  const WorkerLedgerEntry({
    required this.id,
    required this.entryType,
    required this.amountKopeks,
    required this.balanceAfterKopeks,
    this.jobId,
    this.reference,
    this.note,
    this.metadata = const <String, dynamic>{},
    this.createdAt,
  });

  bool get isCredit => amountKopeks > 0;
  bool get isDebit => amountKopeks < 0;

  bool get isWalletTopUp {
    final upperType = entryType.trim().toUpperCase();
    if (upperType == 'WALLET_TOPUP' || upperType == 'TOPUP') return true;
    final metaKind = (metadata['kind'] ?? metadata['purpose'] ?? '')
        .toString()
        .trim()
        .toUpperCase();
    if (metaKind == 'WALLET_TOPUP' || metaKind == 'WORKER_WALLET_TOPUP') {
      return true;
    }
    final lowerNote = (note ?? '').trim().toLowerCase();
    return lowerNote.startsWith('пополнение кошелька');
  }

  String get displayTitle {
    if (isWalletTopUp) {
      return 'Пополнение кошелька';
    }

    switch (entryType.trim().toUpperCase()) {
      case 'CASH_COMMISSION_DEBIT':
        return 'Комиссия за наличный заказ';
      case 'DEBT_SETTLEMENT':
        return 'Погашение задолженности';
      case 'ONLINE_OFFSET':
      case 'PAYOUT_OFFSET':
        return 'Зачёт из онлайн-заказа';
      case 'DISPUTE_REVERSAL':
        return 'Возврат комиссии по спору';
      case 'MANUAL_ADJUSTMENT':
        return 'Корректировка баланса';
      case 'PAYOUT_OFFSET_REVERSAL':
        return 'Отмена зачёта задолженности';
      default:
        return 'Операция по кошельку';
    }
  }

  factory WorkerLedgerEntry.fromJson(JsonMap json) {
    final createdRaw = json['created_at'] ?? json['createdAt'];
    return WorkerLedgerEntry(
      id: _firstNonEmpty([json['id']]) ?? '',
      entryType: (_firstNonEmpty([json['entry_type'], json['entryType']]) ?? '')
          .toUpperCase(),
      amountKopeks: parseKopeksValue(
        json['amount_kopeks'] ?? json['amountKopeks'],
      ),
      balanceAfterKopeks: parseKopeksValue(
        json['balance_after_kopeks'] ?? json['balanceAfterKopeks'],
      ),
      jobId: _firstNonEmpty([json['job_id'], json['jobId']]),
      reference: _firstNonEmpty([json['reference'], json['ref']]),
      note: _firstNonEmpty([json['note'], json['description'], json['reason']]),
      metadata: _parseJsonMap(json['metadata']),
      createdAt: createdRaw != null
          ? DateTime.tryParse(createdRaw.toString().trim())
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
    final rawEntries = json['entries'] is List
        ? json['entries'] as List<dynamic>
        : const <dynamic>[];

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

  factory WorkerConfirmCashResult.fromJson(JsonMap raw) {
    final json = raw['data'] is Map ? JsonMap.from(raw['data'] as Map) : raw;
    return WorkerConfirmCashResult(
      message:
          _firstNonEmpty([json['message'], raw['message']]) ??
          'Оплата наличными зафиксирована',
      wallet: json['wallet'] is Map
          ? WorkerWalletSnapshot.fromJson(JsonMap.from(json['wallet'] as Map))
          : null,
    );
  }
}
