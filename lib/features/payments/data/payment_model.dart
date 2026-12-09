typedef JsonMap = Map<String, dynamic>;

String? _firstNonEmpty(List<dynamic> values) {
  for (final value in values) {
    if (value == null) continue;
    final trimmed = value.toString().trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return null;
}

bool _parseBool(dynamic value, {required bool fallback}) {
  if (value == null) return fallback;
  if (value is bool) return value;
  if (value is num) return value != 0;
  final lower = value.toString().trim().toLowerCase();
  if (lower == 'true' || lower == '1') return true;
  if (lower == 'false' || lower == '0') return false;
  return fallback;
}

double _parseDouble(dynamic value, {double fallback = 0.0}) {
  if (value == null) return fallback;
  if (value is num) return value.toDouble();
  final normalized = value
      .toString()
      .replaceAll(' ', '')
      .replaceAll(',', '.')
      .trim();
  return double.tryParse(normalized) ?? fallback;
}

class LinkedCardModel {
  final String id;
  final String roleContext; // 'CUSTOMER' | 'WORKER'
  final String provider; // 'TINKOFF_EACQ' | 'TINKOFF_E2C'
  final String? token; // Bank CardId (`saved_payment_methods.token`)
  final String? rebillId; // T-Bank recurring RebillId (`rebill_id`)
  final String cardMask; // e.g. '430000******0777'
  final String? cardType; // 'MIR' | 'VISA' | 'MASTERCARD'
  final String? expDate; // e.g. '1228' or '12/28'
  final bool isDefault;
  final bool isActive;

  const LinkedCardModel({
    required this.id,
    required this.roleContext,
    required this.provider,
    this.token,
    this.rebillId,
    required this.cardMask,
    this.cardType,
    this.expDate,
    this.isDefault = false,
    this.isActive = true,
  });

  bool get isPaymentCard => provider.toUpperCase() == 'TINKOFF_EACQ';
  bool get isPayoutCard => provider.toUpperCase() == 'TINKOFF_E2C';
  bool get supportsOneTapCharge =>
      rebillId != null && rebillId!.trim().isNotEmpty;

  /// Formats '1228' into '12/28' for clean display
  String get formattedExpDate {
    final clean = expDate?.trim() ?? '';
    if (clean.isEmpty) return '';
    final digits = clean.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 4) {
      return '${digits.substring(0, 2)}/${digits.substring(2)}';
    }
    return clean;
  }

  /// Extracts last 4 digits for compact display
  String get lastFour {
    final digits = cardMask.replaceAll(RegExp(r'\D'), '');
    if (digits.length >= 4) {
      return digits.substring(digits.length - 4);
    }
    return cardMask.trim();
  }

  String get displayPan {
    final tail = lastFour;
    if (tail.length == 4) return '•••• $tail';
    return cardMask.trim().isNotEmpty ? cardMask.trim() : 'Банковская карта';
  }

  factory LinkedCardModel.fromJson(JsonMap json) {
    return LinkedCardModel(
      id: _firstNonEmpty([json['id']]) ?? '',
      roleContext:
          (_firstNonEmpty([json['role_context'], json['roleContext']]) ??
                  'CUSTOMER')
              .toUpperCase(),
      provider: (_firstNonEmpty([json['provider']]) ?? 'TINKOFF_EACQ')
          .toUpperCase(),
      token: _firstNonEmpty([json['token'], json['card_id'], json['cardId']]),
      rebillId: _firstNonEmpty([json['rebill_id'], json['rebillId']]),
      cardMask:
          _firstNonEmpty([
            json['card_mask'],
            json['cardMask'],
            json['pan'],
            json['masked_pan'],
          ]) ??
          '',
      cardType: _firstNonEmpty([json['card_type'], json['cardType']])
          ?.toUpperCase(),
      expDate: _firstNonEmpty([json['exp_date'], json['expDate']]),
      isDefault: _parseBool(
        json['is_default'] ?? json['isDefault'],
        fallback: false,
      ),
      isActive: _parseBool(
        json['is_active'] ?? json['isActive'],
        fallback: true,
      ),
    );
  }
}

class CardLinkInitResult {
  final String paymentUrl;
  final String requestKey;
  final String customerKey;
  final String? provider; // 'TINKOFF_EACQ' | 'TINKOFF_E2C'
  final String? purpose; // 'PAYMENT' | 'PAYOUT'

  const CardLinkInitResult({
    required this.paymentUrl,
    required this.requestKey,
    required this.customerKey,
    this.provider,
    this.purpose,
  });

  factory CardLinkInitResult.fromJson(JsonMap raw) {
    final json = raw['data'] is Map ? JsonMap.from(raw['data'] as Map) : raw;
    return CardLinkInitResult(
      paymentUrl:
          _firstNonEmpty([
            json['paymentUrl'],
            json['payment_url'],
            json['PaymentURL'],
          ]) ??
          '',
      requestKey:
          _firstNonEmpty([
            json['requestKey'],
            json['request_key'],
            json['RequestKey'],
          ]) ??
          '',
      customerKey:
          _firstNonEmpty([
            json['customerKey'],
            json['customer_key'],
            json['CustomerKey'],
          ]) ??
          '',
      provider: _firstNonEmpty([json['provider']])?.toUpperCase(),
      purpose: _firstNonEmpty([json['purpose']])?.toUpperCase(),
    );
  }
}

class B2BInvoiceResult {
  final String paymentId;
  final String invoiceNumber;
  final String invoiceId;
  final String pdfUrl;
  final String dueDate;
  final double totalRub;
  final double commissionRub;

  const B2BInvoiceResult({
    required this.paymentId,
    required this.invoiceNumber,
    required this.invoiceId,
    required this.pdfUrl,
    required this.dueDate,
    required this.totalRub,
    required this.commissionRub,
  });

  factory B2BInvoiceResult.fromJson(JsonMap raw) {
    final json = raw['data'] is Map ? JsonMap.from(raw['data'] as Map) : raw;
    return B2BInvoiceResult(
      paymentId: _firstNonEmpty([json['paymentId'], json['payment_id']]) ?? '',
      invoiceNumber:
          _firstNonEmpty([json['invoiceNumber'], json['invoice_number']]) ?? '',
      invoiceId: _firstNonEmpty([json['invoiceId'], json['invoice_id']]) ?? '',
      pdfUrl:
          _firstNonEmpty([
            json['pdfUrl'],
            json['pdf_url'],
            json['invoice_pdf_url'],
          ]) ??
          '',
      dueDate: _firstNonEmpty([json['dueDate'], json['due_date']]) ?? '',
      totalRub: _parseDouble(json['totalRub'] ?? json['total_rub']),
      commissionRub: _parseDouble(
        json['commissionRub'] ?? json['commission_rub'],
      ),
    );
  }
}

class WorkerTransactionModel {
  final String id;
  final String paymentId;
  final String? providerTxId;
  final String? jobId;
  final String? jobDescription;
  final String type; // 'PAYOUT' | 'COMMISSION' | 'REFUND' | ...
  final String direction; // 'INCOMING' | 'OUTGOING'
  final double amount;
  final String currency;
  final String status;
  final String? paymentMethod;
  final String? errorMessage;
  final DateTime? createdAt;

  const WorkerTransactionModel({
    required this.id,
    required this.paymentId,
    this.providerTxId,
    this.jobId,
    this.jobDescription,
    required this.type,
    required this.direction,
    required this.amount,
    this.currency = 'RUB',
    required this.status,
    this.paymentMethod,
    this.errorMessage,
    this.createdAt,
  });

  bool get isIncoming => direction == 'INCOMING';

  String get title {
    switch (type.trim().toUpperCase()) {
      case 'PAYOUT':
        return 'Выплата за заказ';
      case 'COMMISSION':
        return 'Комиссия сервиса Klinciti';
      case 'REFUND':
        return 'Возврат средств клиенту';
      case 'WALLET_TOPUP':
        return 'Пополнение кошелька';
      case 'DEBT_SETTLEMENT':
        return 'Погашение задолженности';
      default:
        return 'Операция по счёту';
    }
  }

  factory WorkerTransactionModel.fromJson(JsonMap json) {
    final typeStr = (_firstNonEmpty([json['type']]) ?? '').toUpperCase();
    final dirStr =
        (_firstNonEmpty([json['direction']]) ??
                (typeStr == 'PAYOUT' || typeStr == 'WALLET_TOPUP'
                    ? 'INCOMING'
                    : 'OUTGOING'))
            .toUpperCase();
    final createdRaw = _firstNonEmpty([json['created_at'], json['createdAt']]);

    return WorkerTransactionModel(
      id: _firstNonEmpty([json['id']]) ?? '',
      paymentId: _firstNonEmpty([json['payment_id'], json['paymentId']]) ?? '',
      providerTxId: _firstNonEmpty([
        json['provider_tx_id'],
        json['providerTxId'],
      ]),
      jobId: _firstNonEmpty([json['job_id'], json['jobId']]),
      jobDescription: _firstNonEmpty([
        json['job_description'],
        json['jobDescription'],
      ]),
      type: typeStr,
      direction: dirStr,
      amount: _parseDouble(json['amount']),
      currency: (_firstNonEmpty([json['currency']]) ?? 'RUB').toUpperCase(),
      status: (_firstNonEmpty([json['status']]) ?? 'PENDING').toUpperCase(),
      paymentMethod: _firstNonEmpty([
        json['payment_method'],
        json['paymentMethod'],
      ])?.toUpperCase(),
      errorMessage: _firstNonEmpty([
        json['error_message'],
        json['errorMessage'],
      ]),
      createdAt: createdRaw != null ? DateTime.tryParse(createdRaw) : null,
    );
  }
}

class PaginatedTransactionsState {
  final List<WorkerTransactionModel> items;
  final int page;
  final int total;
  final bool hasMore;
  final bool isLoadingMore;

  const PaginatedTransactionsState({
    this.items = const [],
    this.page = 1,
    this.total = 0,
    this.hasMore = false,
    this.isLoadingMore = false,
  });

  PaginatedTransactionsState copyWith({
    List<WorkerTransactionModel>? items,
    int? page,
    int? total,
    bool? hasMore,
    bool? isLoadingMore,
  }) {
    return PaginatedTransactionsState(
      items: items ?? this.items,
      page: page ?? this.page,
      total: total ?? this.total,
      hasMore: hasMore ?? this.hasMore,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
    );
  }
}
