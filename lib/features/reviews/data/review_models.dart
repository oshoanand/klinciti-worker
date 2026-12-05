enum ReviewDirection { customerToWorker, workerToCustomer }

extension ReviewDirectionX on ReviewDirection {
  static ReviewDirection fromApi(String? raw) {
    return raw?.trim().toUpperCase() == 'WORKER_TO_CUSTOMER'
        ? ReviewDirection.workerToCustomer
        : ReviewDirection.customerToWorker;
  }
}

class ReviewTagOption {
  final String code;
  final String label;
  final bool isNegative;

  const ReviewTagOption({
    required this.code,
    required this.label,
    this.isNegative = false,
  });
}

const List<ReviewTagOption> kCustomerToWorkerTags = [
  ReviewTagOption(code: 'PUNCTUAL', label: 'Пунктуальный'),
  ReviewTagOption(code: 'THOROUGH', label: 'Тщательная уборка'),
  ReviewTagOption(code: 'POLITE', label: 'Вежливый'),
  ReviewTagOption(code: 'CAREFUL', label: 'Аккуратный'),
  ReviewTagOption(code: 'GREAT_COMMUNICATION', label: 'Приятное общение'),
  ReviewTagOption(code: 'LATE', label: 'Опоздал', isNegative: true),
  ReviewTagOption(
    code: 'MISSED_SPOTS',
    label: 'Есть недочеты',
    isNegative: true,
  ),
  ReviewTagOption(code: 'RUDE', label: 'Грубость', isNegative: true),
];

const List<ReviewTagOption> kWorkerToCustomerTags = [
  ReviewTagOption(code: 'POLITE_CLIENT', label: 'Вежливый клиент'),
  ReviewTagOption(code: 'CLEAR_SCOPE', label: 'Понятная задача'),
  ReviewTagOption(code: 'EASY_ACCESS', label: 'Легкий доступ'),
  ReviewTagOption(code: 'SAFE_ENVIRONMENT', label: 'Безопасно'),
  ReviewTagOption(code: 'FAIR_PAYMENT', label: 'Быстрая оплата'),
  ReviewTagOption(
    code: 'SCOPE_MISMATCH',
    label: 'Объем выше заявленного',
    isNegative: true,
  ),
  ReviewTagOption(
    code: 'ACCESS_ISSUES',
    label: 'Сложный доступ',
    isNegative: true,
  ),
  ReviewTagOption(
    code: 'ABUSIVE_BEHAVIOR',
    label: 'Грубое поведение',
    isNegative: true,
  ),
  ReviewTagOption(
    code: 'UNSAFE_ADDRESS',
    label: 'Небезопасный адрес',
    isNegative: true,
  ),
];

const Map<String, String> kAppealReasonLabels = {
  'FALSE_CLAIMS': 'Недостоверные факты',
  'INSULTS_OR_THREATS': 'Оскорбления или угрозы',
  'PERSONAL_DATA': 'Раскрытие персональных данных',
  'OFF_TOPIC': 'Не относится к заказу',
  'EXTORTION': 'Шантаж или вымогательство',
  'OTHER': 'Другая причина',
};

String resolveReviewTagLabel(String code) {
  final normalized = code.trim().toUpperCase();
  for (final tag in kWorkerToCustomerTags) {
    if (tag.code == normalized) return tag.label;
  }
  for (final tag in kCustomerToWorkerTags) {
    if (tag.code == normalized) return tag.label;
  }
  return code;
}

class JobReviewModel {
  final String id;
  final String jobId;
  final ReviewDirection direction;
  final int rating;
  final List<String> tags;
  final String? comment;
  final String status;
  final bool isRevealed;
  final bool isEdited;
  final DateTime? editedAt;
  final String? replyText;
  final String? adminReplyText;
  final String appealStatus;
  final String? appealReason;
  final String? appealResolutionNote;
  final DateTime createdAt;

  const JobReviewModel({
    required this.id,
    required this.jobId,
    required this.direction,
    required this.rating,
    required this.tags,
    this.comment,
    required this.status,
    required this.isRevealed,
    required this.isEdited,
    this.editedAt,
    this.replyText,
    this.adminReplyText,
    required this.appealStatus,
    this.appealReason,
    this.appealResolutionNote,
    required this.createdAt,
  });

  bool get hasAnyReply =>
      (replyText != null && replyText!.isNotEmpty) ||
      (adminReplyText != null && adminReplyText!.isNotEmpty);

  factory JobReviewModel.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    final parsedTags = rawTags is List
        ? rawTags
              .map((e) => e?.toString().trim() ?? '')
              .where((s) => s.isNotEmpty)
              .toList()
        : const <String>[];

    final createdRaw = (json['created_at'] ?? json['createdAt'])?.toString();
    final editedRaw = (json['edited_at'] ?? json['editedAt'])?.toString();

    return JobReviewModel(
      id: (json['id'] ?? '').toString().trim(),
      jobId: (json['job_id'] ?? json['jobId'] ?? '').toString().trim(),
      direction: ReviewDirectionX.fromApi(json['direction']?.toString()),
      rating: int.tryParse((json['rating'] ?? '5').toString()) ?? 5,
      tags: parsedTags,
      comment: json['comment']?.toString().trim(),
      status: (json['status'] ?? 'PUBLISHED').toString().trim().toUpperCase(),
      isRevealed: json['is_revealed'] != false,
      isEdited: json['is_edited'] == true,
      editedAt: editedRaw != null ? DateTime.tryParse(editedRaw) : null,
      replyText: json['reply_hidden'] == true
          ? null
          : json['reply_text']?.toString().trim(),
      adminReplyText: json['admin_reply_text']?.toString().trim(),
      appealStatus: (json['appeal_status'] ?? 'NONE')
          .toString()
          .trim()
          .toUpperCase(),
      appealReason: json['appeal_reason']?.toString().trim(),
      appealResolutionNote: json['appeal_resolution_note']?.toString().trim(),
      createdAt:
          (createdRaw != null ? DateTime.tryParse(createdRaw) : null) ??
          DateTime.now(),
    );
  }
}

class JobReviewStatus {
  final bool canReview;
  final bool isPaid;
  final String? blockedReason;
  final ReviewDirection direction;
  final bool requireCommentOnLowRating;
  final int autoFlagMaxRating;
  final bool doubleBlindEnabled;
  final JobReviewModel? myReview;
  final JobReviewModel? counterpartReview;
  final bool canEdit;
  final bool canDelete;
  final String? deleteDisabledReason;
  final bool canReply;
  final bool canAppeal;

  const JobReviewStatus({
    required this.canReview,
    required this.isPaid,
    this.blockedReason,
    required this.direction,
    required this.requireCommentOnLowRating,
    required this.autoFlagMaxRating,
    required this.doubleBlindEnabled,
    this.myReview,
    this.counterpartReview,
    required this.canEdit,
    required this.canDelete,
    this.deleteDisabledReason,
    required this.canReply,
    required this.canAppeal,
  });

  factory JobReviewStatus.fromJson(Map<String, dynamic> json) {
    final myReview = json['myReview'] is Map
        ? JobReviewModel.fromJson(
            Map<String, dynamic>.from(json['myReview'] as Map),
          )
        : null;

    final counterpartReview = json['counterpartReview'] is Map
        ? JobReviewModel.fromJson(
            Map<String, dynamic>.from(json['counterpartReview'] as Map),
          )
        : null;

    final myReviewHasReply = myReview?.hasAnyReply ?? false;

    return JobReviewStatus(
      canReview: json['canReview'] == true,
      isPaid: json['isPaid'] == true,
      blockedReason: json['blockedReason']?.toString(),
      direction: ReviewDirectionX.fromApi(json['direction']?.toString()),
      requireCommentOnLowRating: json['requireCommentOnLowRating'] != false,
      autoFlagMaxRating:
          int.tryParse((json['autoFlagMaxRating'] ?? '2').toString()) ?? 2,
      doubleBlindEnabled: json['doubleBlindEnabled'] == true,
      myReview: myReview,
      counterpartReview: counterpartReview,
      canEdit: json['canEdit'] == true,
      canDelete: json['canDelete'] == true && !myReviewHasReply,
      deleteDisabledReason:
          json['deleteDisabledReason']?.toString() ??
          (myReviewHasReply ? 'REPLY_EXISTS' : null),
      canReply: json['canReply'] == true,
      canAppeal: json['canAppeal'] == true,
    );
  }
}
