typedef JsonMap = Map<String, dynamic>;

int _parseIntSafe(dynamic val, {int fallback = 0}) {
  if (val == null) return fallback;
  if (val is int) return val;
  if (val is num) return val.toInt();
  return int.tryParse(val.toString().trim()) ?? fallback;
}

double _parseDoubleSafe(dynamic val, {double fallback = 0.0}) {
  if (val == null) return fallback;
  if (val is num) return val.toDouble();
  return double.tryParse(val.toString().trim()) ?? fallback;
}

DateTime? _parseDateSafe(dynamic val) {
  if (val == null) return null;
  return DateTime.tryParse(val.toString());
}

String? _parseNonEmptyUpper(dynamic val) {
  final s = val?.toString().trim();
  if (s == null || s.isEmpty) return null;
  return s.toUpperCase();
}

class JobStatsModel {
  final int pending;
  final int accepted; // Incoming requests assigned to the worker
  final int ongoing;
  final int disputed;
  final int completed;
  final int cancelled;
  final int refused;
  final int paymentPending;
  final int paid;

  const JobStatsModel({
    this.pending = 0,
    this.accepted = 0,
    this.ongoing = 0,
    this.disputed = 0,
    this.completed = 0,
    this.cancelled = 0,
    this.refused = 0,
    this.paymentPending = 0,
    this.paid = 0,
  });

  // Compatibility getters used by HomeScreen dashboard cards
  int get acceptedCount => accepted;
  int get ongoingCount => ongoing;
  int get completedCount => completed;
  int get disputedCount => disputed;

  factory JobStatsModel.fromJson(JsonMap rawJson) {
    final JsonMap json = rawJson['data'] is Map
        ? JsonMap.from(rawJson['data'] as Map)
        : rawJson;

    return JobStatsModel(
      pending: _parseIntSafe(json['PENDING']),
      accepted: _parseIntSafe(json['ACCEPTED']),
      ongoing: _parseIntSafe(json['ONGOING']),
      disputed: _parseIntSafe(json['DISPUTED']),
      completed: _parseIntSafe(json['COMPLETED']),
      cancelled: _parseIntSafe(json['CANCELLED']),
      refused: _parseIntSafe(json['REFUSED']),
      paymentPending: _parseIntSafe(json['PAYMENT_PENDING']),
      paid: _parseIntSafe(json['PAID']),
    );
  }
}

class PaginatedJobsResponse {
  final List<JobModel> jobs;
  final int total;
  final int page;
  final int limit;
  final String status;

  const PaginatedJobsResponse({
    required this.jobs,
    required this.total,
    required this.page,
    required this.limit,
    required this.status,
  });

  bool get hasMore => (page * limit) < total;

  factory PaginatedJobsResponse.fromJson(JsonMap json) {
    final rawList = (json['data'] as List<dynamic>?) ?? const [];
    final meta = json['meta'] is Map
        ? JsonMap.from(json['meta'] as Map)
        : <String, dynamic>{};

    final items = rawList
        .whereType()
        .map((item) => JobModel.fromJson(JsonMap.from(item)))
        .toList();

    return PaginatedJobsResponse(
      jobs: items,
      total: _parseIntSafe(meta['total'], fallback: items.length),
      page: _parseIntSafe(meta['page'], fallback: 1),
      limit: _parseIntSafe(meta['limit'], fallback: 20),
      status: meta['status']?.toString() ?? 'ACCEPTED',
    );
  }
}

class JobModel {
  final String id;
  final String description;
  final double budget;
  final String city;
  final String pickupAddress;
  final String
  status; // ACCEPTED, ONGOING, COMPLETED, DISPUTED, CANCELLED, REFUSED
  final String paymentStatus; // PENDING, CASH_DUE, PAID, CAPTURED, AUTHORIZED, CASH_CONFIRMED, DISPUTED
  final String? paymentMethod; // CARD, CASH, BANK
  final int totalAmountKopeks;
  final int platformCommissionKopeks;
  final DateTime? workerCashConfirmedAt;
  final DateTime? customerCashConfirmedAt;
  final String? cashDisputeReason;
  final String? timing;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? completedAt;
  final DateTime? paidAt;
  final List<String> photos;
  final List<String> completionPhotos;
  final String? workerComment;
  final String? completionComment;
  final String? customerId;
  final String? customerName;
  final String? customerMobile;
  final String? customerImage;
  final String? workerName;
  final String categoryName;
  final String? subcategoryName;

  const JobModel({
    required this.id,
    required this.description,
    required this.budget,
    required this.city,
    required this.pickupAddress,
    required this.status,
    required this.paymentStatus,
    this.paymentMethod,
    this.totalAmountKopeks = 0,
    this.platformCommissionKopeks = 0,
    this.workerCashConfirmedAt,
    this.customerCashConfirmedAt,
    this.cashDisputeReason,
    this.timing,
    this.createdAt,
    this.updatedAt,
    this.completedAt,
    this.paidAt,
    this.photos = const [],
    this.completionPhotos = const [],
    this.workerComment,
    this.completionComment,
    this.customerId,
    this.customerName,
    this.customerMobile,
    this.customerImage,
    this.workerName,
    required this.categoryName,
    this.subcategoryName,
  });

  static const Map<String, String> _timingLabels = {
    'asap': 'Срочно',
    'today': 'В течение дня',
    'week': 'До конца недели',
    'flexible': 'Сроки не горят',
  };

  String get timingLabel {
    final key = timing?.trim().toLowerCase();
    if (key == null || key.isEmpty) return '';
    return _timingLabels[key] ?? timing!.trim();
  }

  bool get isCashJob => paymentMethod?.toUpperCase() == 'CASH';

  bool get isCashConfirmed =>
      isCashJob && paymentStatus.toUpperCase() == 'CASH_CONFIRMED';

  bool get isCashDisputed =>
      isCashJob && paymentStatus.toUpperCase() == 'DISPUTED';

  /// True once the job is completely paid (online card or confirmed cash)
  bool get isPaid {
    final p = paymentStatus.toUpperCase();
    return p == 'PAID' ||
        p == 'CAPTURED' ||
        p == 'AUTHORIZED' ||
        p == 'CASH_CONFIRMED';
  }

  /// Best available timestamp for when payment was completed
  DateTime? get effectivePaidAt {
    if (!isPaid) return null;
    return paidAt ??
        customerCashConfirmedAt ??
        workerCashConfirmedAt ??
        updatedAt;
  }

  bool get isPaymentPending {
    if (status.toUpperCase() != 'COMPLETED') return false;
    final p = paymentStatus.toUpperCase();
    return p.isEmpty ||
        p == 'PENDING' ||
        p == 'CASH_DUE' ||
        p == 'FAILED' ||
        p == 'CANCELED';
  }

  int get effectiveAmountKopeks =>
      totalAmountKopeks > 0 ? totalAmountKopeks : (budget * 100).round();

  String get displayTitle =>
      subcategoryName != null && subcategoryName!.trim().isNotEmpty
      ? '$categoryName • $subcategoryName'
      : categoryName;

  static List<String> _parseStringList(dynamic raw) {
    if (raw is List) {
      return raw
          .map((e) => e?.toString().trim() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
    }
    return const [];
  }

  factory JobModel.fromJson(JsonMap rawJson) {
    final JsonMap json = rawJson['data'] is Map
        ? JsonMap.from(rawJson['data'] as Map)
        : rawJson;

    final parsedBudget = _parseDoubleSafe(json['budget']);
    final rawTotalKopeks = _parseIntSafe(
      json['total_amount_kopeks'] ?? json['totalAmountKopeks'],
    );

    return JobModel(
      id: (json['id'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      budget: parsedBudget,
      city: (json['city'] ?? '').toString(),
      pickupAddress:
          (json['pickup_address'] ?? json['pickupAddress'] ?? 'Адрес не указан')
              .toString(),
      status: (json['status'] ?? 'ACCEPTED').toString().toUpperCase(),
      paymentStatus:
          _parseNonEmptyUpper(
            json['payment_status'] ?? json['paymentStatus'],
          ) ??
          'PENDING',
      paymentMethod: _parseNonEmptyUpper(
        json['payment_method'] ?? json['paymentMethod'],
      ),
      totalAmountKopeks: rawTotalKopeks > 0
          ? rawTotalKopeks
          : (parsedBudget * 100).round(),
      platformCommissionKopeks: _parseIntSafe(
        json['platform_commission_kopeks'] ?? json['platformCommissionKopeks'],
      ),
      workerCashConfirmedAt: _parseDateSafe(
        json['worker_cash_confirmed_at'] ?? json['workerCashConfirmedAt'],
      ),
      customerCashConfirmedAt: _parseDateSafe(
        json['customer_cash_confirmed_at'] ?? json['customerCashConfirmedAt'],
      ),
      cashDisputeReason:
          (json['cash_dispute_reason'] ?? json['cashDisputeReason'])
              ?.toString(),
      timing: json['timing']?.toString(),
      createdAt: _parseDateSafe(json['created_at'] ?? json['createdAt']),
      updatedAt: _parseDateSafe(json['updated_at'] ?? json['updatedAt']),
      completedAt: _parseDateSafe(json['completed_at'] ?? json['completedAt']),
      paidAt: _parseDateSafe(
        json['paid_at'] ??
            json['paidAt'] ??
            json['payment_confirmed_at'] ??
            json['paymentConfirmedAt'],
      ),
      photos: _parseStringList(json['photos'] ?? json['jobs_photos']),
      completionPhotos: _parseStringList(
        json['completion_photos'] ?? json['completionPhotos'],
      ),
      workerComment: (json['worker_comment'] ?? json['workerComment'])
          ?.toString(),
      completionComment:
          (json['completion_comment'] ?? json['completionComment'])?.toString(),
      customerId: (json['customer_id'] ?? json['customerId'])?.toString(),
      customerName:
          (json['customer_name'] ?? json['customerName'])?.toString() ??
          'Клиент',
      customerMobile: (json['customer_mobile'] ?? json['customerMobile'])
          ?.toString(),
      customerImage: (json['customer_image'] ?? json['customerImage'])
          ?.toString(),
      workerName: (json['worker_name'] ?? json['workerName'])?.toString(),
      categoryName:
          (json['category_name'] ?? json['categoryName'])?.toString() ??
          'Заказ',
      subcategoryName: (json['subcategory_name'] ?? json['subcategoryName'])
          ?.toString(),
    );
  }
}
