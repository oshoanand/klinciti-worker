import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../core/network/uploader_service.dart';
import '../../auth/providers/auth_provider.dart';
import '../data/category_model.dart';

typedef JsonMap = Map<String, dynamic>;

// ==========================================
// 1. ПРАВОВОЙ СТАТУС И СОСТОЯНИЕ ФОРМЫ
// ==========================================
enum LegalType { selfEmployed, ip, ooo }

extension LegalTypeExtension on LegalType {
  String toBackendString() {
    switch (this) {
      case LegalType.selfEmployed:
        return 'SELF_EMPLOYED';
      case LegalType.ip:
        return 'IP';
      case LegalType.ooo:
        return 'OOO';
    }
  }
}

class RegistrationState {
  // Данные Шага 2 (Юридический статус и профиль)
  final LegalType? legalType;
  final String? inn;
  final String? companyName;
  final String? city;
  final String? address;
  final String? experience;
  final String? description;
  final bool? hasVehicle;
  final String? vehicleModel;
  final String? vehicleNumber;
  final List<String> selectedCategoryIds;

  // Данные Шага 3 (KYC документы — сохраняются при возврате с Шага 4)
  final DateTime? dateOfBirth;
  final String? passportNumber;
  final Map<String, String?> uploadedDocUrls;

  // Данные Шага 4 (Банковские реквизиты РФ — необязательно на этапе регистрации)
  final String? bankName;
  final String? bankBik;
  final String? checkingAccount;
  final String? correspondentAccount;

  const RegistrationState({
    this.legalType,
    this.inn,
    this.companyName,
    this.city,
    this.address,
    this.experience,
    this.description,
    this.hasVehicle,
    this.vehicleModel,
    this.vehicleNumber,
    this.selectedCategoryIds = const [],
    this.dateOfBirth,
    this.passportNumber,
    this.uploadedDocUrls = const {},
    this.bankName,
    this.bankBik,
    this.checkingAccount,
    this.correspondentAccount,
  });

  RegistrationState copyWith({
    LegalType? legalType,
    String? inn,
    String? companyName,
    bool clearCompanyName = false,
    String? city,
    String? address,
    String? experience,
    String? description,
    bool? hasVehicle,
    String? vehicleModel,
    bool clearVehicleModel = false,
    String? vehicleNumber,
    bool clearVehicleNumber = false,
    List<String>? selectedCategoryIds,
    DateTime? dateOfBirth,
    String? passportNumber,
    Map<String, String?>? uploadedDocUrls,
    String? bankName,
    bool clearBankDetails = false,
    String? bankBik,
    String? checkingAccount,
    String? correspondentAccount,
  }) {
    return RegistrationState(
      legalType: legalType ?? this.legalType,
      inn: inn ?? this.inn,
      companyName: clearCompanyName ? null : (companyName ?? this.companyName),
      city: city ?? this.city,
      address: address ?? this.address,
      experience: experience ?? this.experience,
      description: description ?? this.description,
      hasVehicle: hasVehicle ?? this.hasVehicle,
      vehicleModel: clearVehicleModel
          ? null
          : (vehicleModel ?? this.vehicleModel),
      vehicleNumber: clearVehicleNumber
          ? null
          : (vehicleNumber ?? this.vehicleNumber),
      selectedCategoryIds: selectedCategoryIds ?? this.selectedCategoryIds,
      dateOfBirth: dateOfBirth ?? this.dateOfBirth,
      passportNumber: passportNumber ?? this.passportNumber,
      uploadedDocUrls: uploadedDocUrls ?? this.uploadedDocUrls,
      bankName: clearBankDetails ? null : (bankName ?? this.bankName),
      bankBik: clearBankDetails ? null : (bankBik ?? this.bankBik),
      checkingAccount: clearBankDetails
          ? null
          : (checkingAccount ?? this.checkingAccount),
      correspondentAccount: clearBankDetails
          ? null
          : (correspondentAccount ?? this.correspondentAccount),
    );
  }
}

// ==========================================
// 2. ПРОВАЙДЕРЫ
// ==========================================
final registrationProvider =
    NotifierProvider<RegistrationNotifier, RegistrationState>(() {
      return RegistrationNotifier();
    });

final registrationApiProvider = Provider<RegistrationController>((ref) {
  return RegistrationController(
    ref.watch(apiClientProvider),
    ref.watch(uploaderServiceProvider),
  );
});

final categoriesTreeProvider = FutureProvider.autoDispose<List<CategoryModel>>((
  ref,
) async {
  return ref.watch(registrationApiProvider).fetchCategories();
});

// ==========================================
// 3. NOTIFIER (Сбрасывается при выходе / смене аккаунта)
// ==========================================
class RegistrationNotifier extends Notifier<RegistrationState> {
  @override
  RegistrationState build() {
    // Wipe in-progress onboarding form data whenever the user logs out or switches accounts
    ref.watch(authSessionEpochProvider);
    ref.watch(currentUserProvider.select((u) => u?['id']?.toString().trim()));
    return const RegistrationState();
  }

  void updateStep2({
    required LegalType legalType,
    required String inn,
    String? companyName,
    required String city,
    required String address,
    required String experience,
    required String description,
    required bool hasVehicle,
    String? vehicleModel,
    String? vehicleNumber,
  }) {
    final cleanCompany = companyName?.trim();
    final cleanModel = vehicleModel?.trim();
    final cleanNumber = vehicleNumber?.trim().toUpperCase();

    state = state.copyWith(
      legalType: legalType,
      inn: inn.trim(),
      companyName: cleanCompany,
      clearCompanyName:
          legalType == LegalType.selfEmployed ||
          cleanCompany == null ||
          cleanCompany.isEmpty,
      city: city.trim(),
      address: address.trim(),
      experience: experience.trim(),
      description: description.trim(),
      hasVehicle: hasVehicle,
      vehicleModel: hasVehicle ? cleanModel : null,
      clearVehicleModel:
          !hasVehicle || cleanModel == null || cleanModel.isEmpty,
      vehicleNumber: hasVehicle ? cleanNumber : null,
      clearVehicleNumber:
          !hasVehicle || cleanNumber == null || cleanNumber.isEmpty,
    );
  }

  void updateStep3({
    DateTime? dateOfBirth,
    String? passportNumber,
    Map<String, String?>? uploadedDocUrls,
  }) {
    state = state.copyWith(
      dateOfBirth: dateOfBirth,
      passportNumber: passportNumber,
      uploadedDocUrls: uploadedDocUrls != null
          ? Map<String, String?>.from(uploadedDocUrls)
          : null,
    );
  }

  void updateStep4({
    required String bankName,
    required String bankBik,
    required String checkingAccount,
    required String correspondentAccount,
  }) {
    state = state.copyWith(
      bankName: bankName.trim(),
      bankBik: bankBik.trim(),
      checkingAccount: checkingAccount.trim(),
      correspondentAccount: correspondentAccount.trim(),
    );
  }

  void clearStep4Draft() {
    state = state.copyWith(clearBankDetails: true);
  }

  void updateCategories(List<String> categoryIds) {
    state = state.copyWith(selectedCategoryIds: List<String>.from(categoryIds));
  }

  Future<void> submitStep2ToServer() async {
    final hasVehicle = state.hasVehicle ?? false;
    final payload = <String, dynamic>{
      'legalType': state.legalType?.toBackendString(),
      'inn': state.inn,
      'companyName': state.legalType == LegalType.selfEmployed
          ? null
          : state.companyName,
      'city': state.city,
      'address': state.address,
      'experience': state.experience,
      'description': state.description,
      'hasVehicle': hasVehicle,
      'vehicleModel': hasVehicle ? state.vehicleModel : null,
      'vehicleNumber': hasVehicle ? state.vehicleNumber : null,
      'categoryIds': state.selectedCategoryIds,
    };
    await ref.read(registrationApiProvider).submitStep2(payload);
  }

  /// Submits Russian bank requisites OR completes onboarding with `skip: true`
  /// so workers can fill payout details later in their profile.
  Future<void> submitStep4ToServer({bool skip = false}) async {
    if (skip) {
      await ref.read(registrationApiProvider).submitStep4({'skip': true});
      return;
    }

    final payload = <String, dynamic>{
      'skip': false,
      'bankName': state.bankName,
      'bankBik': state.bankBik,
      'checkingAccount': state.checkingAccount,
      'correspondentAccount': state.correspondentAccount,
    };
    await ref.read(registrationApiProvider).submitStep4(payload);
  }
}

// ==========================================
// 4. API КОНТРОЛЛЕР (Работа с сетью)
// ==========================================
class RegistrationController {
  final ApiClient _api;
  final UploaderService _uploader;

  RegistrationController(this._api, this._uploader);

  Future<JsonMap> checkStatus() async {
    try {
      final response = await _api.dio.get('/workers/onboarding/status');
      final raw = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{};
      return raw['data'] is Map
          ? Map<String, dynamic>.from(raw['data'] as Map)
          : raw;
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  Future<List<CategoryModel>> fetchCategories() async {
    try {
      final response = await _api.dio.get('/categories/list');
      final rawData = response.data;

      final List<dynamic> list = rawData is List
          ? rawData
          : (rawData is Map && rawData['categories'] is List
                ? rawData['categories'] as List<dynamic>
                : (rawData is Map && rawData['data'] is List
                      ? rawData['data'] as List<dynamic>
                      : const []));

      final parsed = list
          .whereType()
          .map(
            (json) => CategoryModel.fromJson(Map<String, dynamic>.from(json)),
          )
          .toList();

      final hasPrebuiltChildren = parsed.any((c) => c.subcategories.isNotEmpty);
      if (hasPrebuiltChildren) {
        return parsed
            .where((c) => c.parentId == null || c.parentId!.isEmpty)
            .toList();
      }

      final Map<String, List<CategoryModel>> childrenByParent = {};
      final List<CategoryModel> roots = [];

      for (final cat in parsed) {
        final pid = cat.parentId;
        if (pid == null || pid.isEmpty) {
          roots.add(cat);
        } else {
          childrenByParent.putIfAbsent(pid, () => []).add(cat);
        }
      }

      return roots.map((root) {
        final subs = childrenByParent[root.id] ?? const [];
        return root.copyWith(subcategories: subs);
      }).toList();
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  Future<void> submitStep2(JsonMap data) async {
    try {
      await _api.dio.post('/workers/onboarding/step-2', data: data);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  Future<String> uploadDocument(File file, String type) async {
    try {
      return await _uploader.uploadFileDirectly(
        file: file,
        endpoint: '/workers/profile/upload-url',
        payloadData: {'folder': 'kyc/$type'},
        compress: true,
        imageContext: 'kyc',
        isGetRequest: false,
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  Future<void> submitStep3(JsonMap data) async {
    try {
      await _api.dio.post('/workers/onboarding/step-3', data: data);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }

  Future<void> submitStep4(JsonMap data) async {
    try {
      await _api.dio.post('/workers/onboarding/step-4', data: data);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromDioException(e);
    }
  }
}
