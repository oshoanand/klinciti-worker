typedef JsonMap = Map<String, dynamic>;

String? _firstNonEmpty(List<dynamic> values) {
  for (final value in values) {
    if (value == null) continue;
    final trimmed = value.toString().trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return null;
}

String? _parseVerifiedTimestamp(List<dynamic> values) {
  for (final value in values) {
    if (value == null || value == false) continue;
    if (value == true) return 'true';
    final trimmed = value.toString().trim();
    if (trimmed.isNotEmpty && trimmed.toLowerCase() != 'false') {
      return trimmed;
    }
  }
  return null;
}

bool _parseBool(List<dynamic> values) {
  for (final value in values) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final lower = value.trim().toLowerCase();
      if (lower == 'true' || lower == '1') return true;
      if (lower == 'false' || lower == '0') return false;
    }
  }
  return false;
}

class AssignedCategoryItem {
  final String id;
  final String name;
  final String? parentId;
  final String? icon;

  const AssignedCategoryItem({
    required this.id,
    required this.name,
    this.parentId,
    this.icon,
  });

  factory AssignedCategoryItem.fromJson(JsonMap json) {
    return AssignedCategoryItem(
      id: _firstNonEmpty([json['id']]) ?? '',
      name: _firstNonEmpty([json['name']]) ?? '',
      parentId: _firstNonEmpty([json['parent_id'], json['parentId']]),
      icon: _firstNonEmpty([json['icon']]),
    );
  }
}

class WorkerProfileModel {
  final String id;
  final String? workerProfileId;
  final String? name;
  final String? firstName;
  final String? lastName;
  final String? middleName;
  final String? email;
  final String? mobile;
  final String? emailVerified;
  final String? mobileVerified;
  final String? image;
  final String? backgroundImage;

  // Legal & Banking Fields (Russian compliance)
  final String legalType; // 'SELF_EMPLOYED' | 'IP' | 'OOO'
  final String? inn;
  final String? companyName;
  final String? bankName;
  final String? bankBik;
  final String? checkingAccount;
  final String? correspondentAccount;
  final String? taxId; // Legacy fallback
  final String? payoutDetails; // Legacy fallback

  // Professional & Vehicle Fields
  final String? city;
  final String? address;
  final String? gender;
  final String? experience;
  final String? description;
  final bool hasVehicle;
  final String? vehicleModel;
  final String? vehicleNumber;
  final List<AssignedCategoryItem> categories;
  final List<String> categoryIds;

  const WorkerProfileModel({
    required this.id,
    this.workerProfileId,
    this.name,
    this.firstName,
    this.lastName,
    this.middleName,
    this.email,
    this.mobile,
    this.emailVerified,
    this.mobileVerified,
    this.image,
    this.backgroundImage,
    this.legalType = 'SELF_EMPLOYED',
    this.inn,
    this.companyName,
    this.bankName,
    this.bankBik,
    this.checkingAccount,
    this.correspondentAccount,
    this.taxId,
    this.payoutDetails,
    this.city,
    this.address,
    this.gender,
    this.experience,
    this.description,
    this.hasVehicle = false,
    this.vehicleModel,
    this.vehicleNumber,
    this.categories = const [],
    this.categoryIds = const [],
  });

  bool get isEmailVerified =>
      emailVerified != null && emailVerified!.trim().isNotEmpty;

  bool get isMobileVerified =>
      mobileVerified != null && mobileVerified!.trim().isNotEmpty;

  factory WorkerProfileModel.fromJson(JsonMap rawJson) {
    // Unwrap `{ data: { ... } }` if backend wraps the response
    final JsonMap json = (rawJson['data'] is Map)
        ? JsonMap.from(rawJson['data'] as Map)
        : rawJson;

    final rawCats = json['categories'] is List
        ? json['categories'] as List<dynamic>
        : const <dynamic>[];
    final parsedCats = rawCats
        .whereType()
        .map((c) => AssignedCategoryItem.fromJson(JsonMap.from(c)))
        .where((c) => c.id.isNotEmpty)
        .toList();

    final rawCatIdsList = json['categoryIds'] ?? json['category_ids'];
    final List<String> parsedCatIds = rawCatIdsList is List
        ? rawCatIdsList
              .where((e) => e != null)
              .map((e) => e.toString().trim())
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList()
        : parsedCats.map((c) => c.id).toSet().toList();

    // Safely parse experience whether String, num, or List
    String? parsedExperience;
    final rawExp = json['experience'];
    if (rawExp is List) {
      parsedExperience = rawExp.isNotEmpty
          ? _firstNonEmpty([rawExp.first])
          : null;
    } else {
      parsedExperience = _firstNonEmpty([rawExp]);
    }

    final rawLegalType =
        (_firstNonEmpty([json['legal_type'], json['legalType']]) ??
                'SELF_EMPLOYED')
            .toUpperCase();

    return WorkerProfileModel(
      id: _firstNonEmpty([json['id'], json['user_id'], json['userId']]) ?? '',
      workerProfileId: _firstNonEmpty([
        json['workerProfileId'],
        json['worker_profile_id'],
      ]),
      name: _firstNonEmpty([json['name']]),
      firstName: _firstNonEmpty([json['first_name'], json['firstName']]),
      lastName: _firstNonEmpty([json['last_name'], json['lastName']]),
      middleName: _firstNonEmpty([json['middle_name'], json['middleName']]),
      email: _firstNonEmpty([json['email']])?.toLowerCase(),
      mobile: _firstNonEmpty([json['mobile']]),
      emailVerified: _parseVerifiedTimestamp([
        json['email_verified'],
        json['emailVerified'],
      ]),
      mobileVerified: _parseVerifiedTimestamp([
        json['mobile_verified'],
        json['mobileVerified'],
      ]),
      image: _firstNonEmpty([json['image'], json['photo'], json['avatarUrl']]),
      backgroundImage: _firstNonEmpty([
        json['background_image'],
        json['backgroundImage'],
      ]),

      // Legal & Banking
      legalType: (rawLegalType == 'IP' || rawLegalType == 'OOO')
          ? rawLegalType
          : 'SELF_EMPLOYED',
      inn: _firstNonEmpty([json['inn'], json['tax_id'], json['taxId']]),
      companyName: _firstNonEmpty([json['company_name'], json['companyName']]),
      bankName: _firstNonEmpty([json['bank_name'], json['bankName']]),
      bankBik: _firstNonEmpty([json['bank_bik'], json['bankBik']]),
      checkingAccount: _firstNonEmpty([
        json['checking_account'],
        json['checkingAccount'],
      ]),
      correspondentAccount: _firstNonEmpty([
        json['correspondent_account'],
        json['correspondentAccount'],
      ]),
      taxId: _firstNonEmpty([json['tax_id'], json['taxId']]),
      payoutDetails: _firstNonEmpty([
        json['payout_details'],
        json['payoutDetails'],
      ]),

      // Professional & Vehicle
      city: _firstNonEmpty([json['city']]),
      address: _firstNonEmpty([json['address']]),
      gender: _firstNonEmpty([json['gender']])?.toUpperCase(),
      experience: parsedExperience,
      description: _firstNonEmpty([json['description']]),
      hasVehicle: _parseBool([json['has_vehicle'], json['hasVehicle']]),
      vehicleModel: _firstNonEmpty([
        json['vehicle_model'],
        json['vehicleModel'],
      ]),
      vehicleNumber: _firstNonEmpty([
        json['vehicle_number'],
        json['vehicleNumber'],
      ]),
      categories: parsedCats,
      categoryIds: parsedCatIds,
    );
  }
}
