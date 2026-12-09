import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../auth/providers/auth_provider.dart';
import '../../registration/data/category_model.dart';
import '../../registration/providers/registration_provider.dart';
import '../providers/profile_provider.dart';

class ProfileEditScreen extends ConsumerStatefulWidget {
  const ProfileEditScreen({super.key});

  @override
  ConsumerState<ProfileEditScreen> createState() => _ProfileEditScreenState();
}

class _ProfileEditScreenState extends ConsumerState<ProfileEditScreen> {
  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceCanvas = Color(0xFFF8FAFC);
  static const Color _borderSubtle = Color(0xFFE2E8F0);
  static const Color _dangerRed = Color(0xFFDC2626);
  static const Color _accentEmerald = Color(0xFF16A34A);

  static final RegExp _emailLocalRegex = RegExp(
    r"^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+$",
  );
  static final RegExp _emailDomainRegex = RegExp(
    r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$',
  );
  static final RegExp _emailTldRegex = RegExp(r'^[a-zA-Z]{2,}$');

  final _formKey = GlobalKey<FormState>();
  final ImagePicker _picker = ImagePicker();

  // Personal & Contact Fields
  final _firstNameController = TextEditingController();
  final _middleNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _emailController = TextEditingController();
  String? _verifiedEmail;
  String? _gender; // 'MALE' | 'FEMALE' | null
  String? _avatarUrl;
  File? _localAvatarFile;

  // Legal & Financial Fields (Russian Compliance)
  LegalType _legalType = LegalType.selfEmployed;
  final _innController = TextEditingController();
  final _companyController = TextEditingController();
  final _bankNameController = TextEditingController();
  final _bankBikController = TextEditingController();
  final _checkingAccountController = TextEditingController();
  final _correspondentAccountController = TextEditingController();

  // Professional & Vehicle Fields
  final _cityController = TextEditingController();
  final _addressController = TextEditingController();
  final _experienceController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _vehicleModelController = TextEditingController();
  final _vehicleNumberController = TextEditingController();
  bool _hasVehicle = false;

  final Set<String> _selectedCategoryIds = <String>{};

  bool _isLoadingProfile = true;
  bool _isPickingAvatar = false;
  bool _isUploadingAvatar = false;
  bool _isOtpSheetOpen = false;
  String? _loadErrorMessage;
  String? _errorMessage;

  bool get _hasAnyBankField =>
      _bankNameController.text.trim().isNotEmpty ||
      _bankBikController.text.trim().isNotEmpty ||
      _checkingAccountController.text.trim().isNotEmpty ||
      _correspondentAccountController.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadWorkerProfile();
    });
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _middleNameController.dispose();
    _lastNameController.dispose();
    _emailController.dispose();
    _innController.dispose();
    _companyController.dispose();
    _bankNameController.dispose();
    _bankBikController.dispose();
    _checkingAccountController.dispose();
    _correspondentAccountController.dispose();
    _cityController.dispose();
    _addressController.dispose();
    _experienceController.dispose();
    _descriptionController.dispose();
    _vehicleModelController.dispose();
    _vehicleNumberController.dispose();
    super.dispose();
  }

  // ==========================================
  // VALIDATORS
  // ==========================================
  bool _isValidEmail(String value) {
    final email = value.trim();
    if (email.isEmpty || email.length > 254 || email.contains(' ')) {
      return false;
    }

    final parts = email.split('@');
    if (parts.length != 2) return false;

    final local = parts[0];
    final domain = parts[1];
    if (local.isEmpty ||
        local.length > 64 ||
        domain.isEmpty ||
        domain.length > 253) {
      return false;
    }

    if (local.startsWith('.') ||
        local.endsWith('.') ||
        local.contains('..') ||
        domain.startsWith('.') ||
        domain.endsWith('.') ||
        domain.contains('..')) {
      return false;
    }

    final tld = domain.split('.').last;
    return _emailLocalRegex.hasMatch(local) &&
        _emailDomainRegex.hasMatch(domain) &&
        _emailTldRegex.hasMatch(tld);
  }

  String? _validateOptionalEmail(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    if (!_isValidEmail(text)) {
      return 'Введите корректный Email (например: name@mail.ru)';
    }
    return null;
  }

  String? _validateRequiredName(String? value, String fieldLabel) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Укажите $fieldLabel';
    if (text.length < 2) return 'Минимум 2 символа';
    if (text.length > 80) return 'Максимум 80 символов';
    return null;
  }

  // ==========================================
  // 1. FETCH INITIAL WORKER PROFILE VIA PROVIDER
  // ==========================================
  Future<void> _loadWorkerProfile() async {
    setState(() {
      _isLoadingProfile = true;
      _loadErrorMessage = null;
    });

    try {
      final profile = await ref
          .read(profileMutationProvider.notifier)
          .fetchProfileForEdit();
      if (!mounted) return;

      final cachedUser =
          ref.read(currentUserProvider) ?? const <String, dynamic>{};

      String firstName =
          (profile.firstName ??
                  cachedUser['first_name'] ??
                  cachedUser['firstName'] ??
                  '')
              .toString()
              .trim();
      String middleName =
          (profile.middleName ??
                  cachedUser['middle_name'] ??
                  cachedUser['middleName'] ??
                  '')
              .toString()
              .trim();
      String lastName =
          (profile.lastName ??
                  cachedUser['last_name'] ??
                  cachedUser['lastName'] ??
                  '')
              .toString()
              .trim();

      if (firstName.isEmpty && lastName.isEmpty) {
        final fullName = (profile.name ?? cachedUser['name'] ?? '')
            .toString()
            .trim();
        if (fullName.isNotEmpty) {
          final parts = fullName.split(RegExp(r'\s+'));
          if (parts.isNotEmpty) firstName = parts[0];
          if (parts.length == 2) lastName = parts[1];
          if (parts.length >= 3) {
            middleName = parts[1];
            lastName = parts.sublist(2).join(' ');
          }
        }
      }

      _firstNameController.text = firstName;
      _middleNameController.text = middleName;
      _lastNameController.text = lastName;

      final serverEmail = profile.email?.trim() ?? '';
      final fallbackEmail = (cachedUser['email'] ?? '').toString().trim();
      final resolvedEmail = serverEmail.isNotEmpty
          ? serverEmail
          : fallbackEmail;
      _emailController.text = resolvedEmail;
      _verifiedEmail = (profile.isEmailVerified && serverEmail.isNotEmpty)
          ? serverEmail.toLowerCase()
          : null;

      _avatarUrl =
          profile.image ??
          cachedUser['image']?.toString() ??
          cachedUser['photo']?.toString();

      final rawGender = profile.gender?.trim().toUpperCase();
      _gender = (rawGender == 'MALE' || rawGender == 'FEMALE')
          ? rawGender
          : null;

      switch (profile.legalType.trim().toUpperCase()) {
        case 'IP':
          _legalType = LegalType.ip;
          break;
        case 'OOO':
          _legalType = LegalType.ooo;
          break;
        default:
          _legalType = LegalType.selfEmployed;
      }

      _innController.text = (profile.inn ?? '').trim();
      _companyController.text = (profile.companyName ?? '').trim();
      _bankNameController.text = (profile.bankName ?? '').trim();
      _bankBikController.text = (profile.bankBik ?? '').trim();
      _checkingAccountController.text = (profile.checkingAccount ?? '').trim();
      _correspondentAccountController.text =
          (profile.correspondentAccount ?? '').trim();

      _cityController.text = (profile.city ?? '').trim();
      _addressController.text = (profile.address ?? '').trim();
      _experienceController.text = (profile.experience ?? '').trim();
      _descriptionController.text = (profile.description ?? '').trim();

      _hasVehicle = profile.hasVehicle;
      _vehicleModelController.text = (profile.vehicleModel ?? '').trim();
      _vehicleNumberController.text = (profile.vehicleNumber ?? '').trim();

      _selectedCategoryIds
        ..clear()
        ..addAll(profile.categoryIds);
    } on ApiException catch (e) {
      if (mounted) {
        _loadErrorMessage = e.message;
      }
    } catch (e) {
      if (mounted) {
        _loadErrorMessage = ApiException.fromDioException(e).message;
      }
    } finally {
      if (mounted) setState(() => _isLoadingProfile = false);
    }
  }

  // ==========================================
  // 2. AVATAR UPLOAD VIA PROVIDER
  // ==========================================
  Future<void> _pickAndUploadAvatar() async {
    if (_isPickingAvatar ||
        _isUploadingAvatar ||
        ref.read(profileMutationProvider)) {
      return;
    }

    _isPickingAvatar = true;
    ImageSource? source;
    try {
      source = await showModalBottomSheet<ImageSource>(
        context: context,
        useRootNavigator: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (sheetCtx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: _borderSubtle,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const Text(
                  'Фото профиля',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: _inkPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  leading: const Icon(LucideIcons.camera, color: _inkPrimary),
                  title: const Text('Сделать фото'),
                  onTap: () => Navigator.pop(sheetCtx, ImageSource.camera),
                ),
                ListTile(
                  leading: const Icon(LucideIcons.image, color: _inkPrimary),
                  title: const Text('Выбрать из галереи'),
                  onTap: () => Navigator.pop(sheetCtx, ImageSource.gallery),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      if (source == null) {
        _isPickingAvatar = false;
      }
    }

    if (source == null || !mounted) return;

    final previousLocalFile = _localAvatarFile;
    final messenger = ScaffoldMessenger.of(context);

    try {
      final XFile? picked = await _picker.pickImage(
        source: source,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 80,
      );
      if (picked == null || !mounted) return;

      final file = File(picked.path);

      setState(() {
        _localAvatarFile = file;
        _isUploadingAvatar = true;
      });

      final uploadedUrl = await ref
          .read(profileMutationProvider.notifier)
          .uploadAndSetAvatar(file);

      if (!mounted) return;
      setState(() {
        _avatarUrl = uploadedUrl;
        _localAvatarFile = null;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _localAvatarFile = previousLocalFile);
        messenger.showSnackBar(
          SnackBar(
            content: Text('Ошибка загрузки фото: ${e.message}'),
            backgroundColor: _dangerRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _localAvatarFile = previousLocalFile);
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось загрузить фото. Проверьте разрешения и интернет.',
            ),
            backgroundColor: _dangerRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      _isPickingAvatar = false;
      if (mounted) setState(() => _isUploadingAvatar = false);
    }
  }

  // ==========================================
  // 3. CATEGORY SELECTION LOGIC
  // ==========================================
  void _toggleMainCategory(CategoryModel mainCat, bool? isChecked) {
    setState(() {
      if (isChecked == true) {
        _selectedCategoryIds.add(mainCat.id);
        for (final sub in mainCat.subcategories) {
          _selectedCategoryIds.add(sub.id);
        }
      } else {
        _selectedCategoryIds.remove(mainCat.id);
        for (final sub in mainCat.subcategories) {
          _selectedCategoryIds.remove(sub.id);
        }
      }
    });
  }

  void _toggleSubCategory(
    CategoryModel mainCat,
    CategoryModel subCat,
    bool? isChecked,
  ) {
    setState(() {
      if (isChecked == true) {
        _selectedCategoryIds.add(subCat.id);
        _selectedCategoryIds.add(mainCat.id);
      } else {
        _selectedCategoryIds.remove(subCat.id);
        final anySubSelected = mainCat.subcategories.any(
          (s) => _selectedCategoryIds.contains(s.id),
        );
        if (!anySubSelected) {
          _selectedCategoryIds.remove(mainCat.id);
        }
      }
    });
  }

  // ==========================================
  // 4. EMAIL OTP VERIFICATION SHEET
  // ==========================================
  Future<String?> _showEmailOtpSheet({
    required String targetEmail,
    required int initialCooldownSeconds,
  }) async {
    if (_isOtpSheetOpen) return null;
    _isOtpSheetOpen = true;

    try {
      return await showModalBottomSheet<String>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) => _EmailOtpVerificationSheet(
          targetEmail: targetEmail,
          initialCooldownSeconds: initialCooldownSeconds,
        ),
      );
    } finally {
      _isOtpSheetOpen = false;
    }
  }

  // ==========================================
  // 5. SAVE PROFILE VIA PROVIDER
  // ==========================================
  Future<void> _saveProfile() async {
    FocusScope.of(context).unfocus();

    if (!_formKey.currentState!.validate()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Проверьте заполнение обязательных полей'),
          backgroundColor: _dangerRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (_selectedCategoryIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Выберите хотя бы одну категорию услуг'),
          backgroundColor: _dangerRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _errorMessage = null);

    try {
      final firstName = _firstNameController.text.trim();
      final middleName = _middleNameController.text.trim();
      final lastName = _lastNameController.text.trim();
      final email = _emailController.text.trim().toLowerCase();
      final description = _descriptionController.text.trim();
      final bankName = _bankNameController.text.trim();
      final bankBik = _bankBikController.text.trim();
      final checkingAccount = _checkingAccountController.text.trim();
      final correspondentAccount = _correspondentAccountController.text.trim();

      final payload = <String, dynamic>{
        'firstName': firstName,
        'middleName': middleName.isEmpty ? null : middleName,
        'lastName': lastName,
        'email': email.isEmpty ? null : email,
        'gender': _gender,
        if (_avatarUrl != null && _avatarUrl!.trim().isNotEmpty)
          'image': _avatarUrl!.trim(),
        'legalType': _legalType.toBackendString(),
        'inn': _innController.text.trim(),
        'companyName': _legalType != LegalType.selfEmployed
            ? _companyController.text.trim()
            : null,
        'bankName': bankName.isEmpty ? null : bankName,
        'bankBik': bankBik.isEmpty ? null : bankBik,
        'checkingAccount': checkingAccount.isEmpty ? null : checkingAccount,
        'correspondentAccount': correspondentAccount.isEmpty
            ? null
            : correspondentAccount,
        'city': _cityController.text.trim(),
        'address': _addressController.text.trim(),
        'experience': _experienceController.text.trim(),
        'description': description.isEmpty ? null : description,
        'hasVehicle': _hasVehicle,
        'vehicleModel': _hasVehicle
            ? _vehicleModelController.text.trim()
            : null,
        'vehicleNumber': _hasVehicle
            ? _vehicleNumberController.text.trim().toUpperCase()
            : null,
        'categoryIds': _selectedCategoryIds.toList(),
      };

      final result = await ref
          .read(profileMutationProvider.notifier)
          .updateProfile(payload);

      if (!mounted) return;

      if (result.emailOtpSent) {
        final targetEmail =
            (result.pendingEmail != null && result.pendingEmail!.isNotEmpty)
            ? result.pendingEmail!
            : email;

        final verifiedMessage = await _showEmailOtpSheet(
          targetEmail: targetEmail,
          initialCooldownSeconds: result.otpCooldownSeconds,
        );

        if (!mounted) return;

        if (verifiedMessage != null) {
          setState(() => _verifiedEmail = targetEmail.trim().toLowerCase());
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(verifiedMessage),
              backgroundColor: _accentEmerald,
              behavior: SnackBarBehavior.floating,
            ),
          );
          if (context.canPop()) {
            context.pop();
          }
        } else {
          // Stay on screen so the worker can fix an email typo or re-save to trigger a new code
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Профиль сохранён. Email обновится после подтверждения кода.',
              ),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }

      if (email.isEmpty && _verifiedEmail != null) {
        setState(() => _verifiedEmail = null);
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.message),
          backgroundColor: _accentEmerald,
          behavior: SnackBarBehavior.floating,
        ),
      );

      if (context.canPop()) {
        context.pop();
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _errorMessage = ApiException.fromDioException(e).message,
        );
      }
    }
  }

  // ==========================================
  // UI HELPERS
  // ==========================================
  Widget _buildAvatarFallback() {
    return Container(
      width: 96,
      height: 96,
      color: _borderSubtle,
      alignment: Alignment.center,
      child: const Icon(LucideIcons.user, size: 40, color: _inkSecondary),
    );
  }

  InputDecoration _inputDecoration({
    required String label,
    String? hint,
    String? helperText,
    required IconData icon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helperText,
      helperMaxLines: 2,
      alignLabelWithHint: true,
      errorMaxLines: 2,
      prefixIcon: Icon(icon, size: 20, color: _inkSecondary),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _borderSubtle),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _inkPrimary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFEF4444)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.5),
      ),
    );
  }

  Widget _buildEmailField(bool isMutating) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _emailController,
      builder: (context, value, _) {
        final currentEmail = value.text.trim().toLowerCase();
        final bool isCurrentEmailVerified =
            _verifiedEmail != null &&
            currentEmail.isNotEmpty &&
            currentEmail == _verifiedEmail;
        final bool isChangingVerifiedEmail =
            _verifiedEmail != null &&
            currentEmail.isNotEmpty &&
            currentEmail != _verifiedEmail;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              controller: _emailController,
              enabled: !isMutating,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.email],
              autocorrect: false,
              decoration: _inputDecoration(
                label: 'Электронная почта (необязательно)',
                hint: 'partner@mail.ru',
                helperText: isCurrentEmailVerified
                    ? null
                    : (isChangingVerifiedEmail
                          ? 'Для нового Email потребуется подтвердить 6-значный код из письма'
                          : 'При добавлении или смене Email потребуется подтвердить 6-значный код из письма'),
                icon: LucideIcons.mail,
                suffixIcon: isCurrentEmailVerified
                    ? const Tooltip(
                        message: 'Email подтверждён',
                        child: Icon(
                          LucideIcons.circle_check,
                          size: 19,
                          color: _accentEmerald,
                        ),
                      )
                    : null,
              ),
              validator: _validateOptionalEmail,
            ),
            if (isCurrentEmailVerified)
              Padding(
                padding: const EdgeInsets.only(top: 8, left: 2),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.circle_check,
                        size: 13,
                        color: _accentEmerald,
                      ),
                      SizedBox(width: 5),
                      Text(
                        'Email подтверждён',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF065F46),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildCategoryTree(List<CategoryModel> categories, bool isDisabled) {
    if (categories.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text('Категории временно недоступны'),
      );
    }

    return Column(
      children: categories.map((mainCat) {
        final hasSubs = mainCat.subcategories.isNotEmpty;
        final selectedSubCount = mainCat.subcategories
            .where((s) => _selectedCategoryIds.contains(s.id))
            .length;

        final isMainSelected = _selectedCategoryIds.contains(mainCat.id);
        final allSubsSelected =
            hasSubs && selectedSubCount == mainCat.subcategories.length;
        final someSubsSelected =
            hasSubs && selectedSubCount > 0 && !allSubsSelected;

        if (!hasSubs) {
          return Card(
            elevation: 0,
            color: Colors.white,
            clipBehavior: Clip.antiAlias,
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: isMainSelected ? _inkPrimary : _borderSubtle,
                width: isMainSelected ? 1.5 : 1.0,
              ),
            ),
            child: CheckboxListTile(
              activeColor: _inkPrimary,
              value: isMainSelected,
              title: Text(
                mainCat.name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              onChanged: isDisabled
                  ? null
                  : (val) => _toggleMainCategory(mainCat, val),
            ),
          );
        }

        return Card(
          elevation: 0,
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          margin: const EdgeInsets.only(bottom: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: (isMainSelected || selectedSubCount > 0)
                  ? _inkPrimary
                  : _borderSubtle,
              width: (isMainSelected || selectedSubCount > 0) ? 1.5 : 1.0,
            ),
          ),
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            leading: Checkbox(
              activeColor: _inkPrimary,
              tristate: true,
              value: allSubsSelected
                  ? true
                  : (someSubsSelected ? null : isMainSelected),
              onChanged: isDisabled
                  ? null
                  : (_) => _toggleMainCategory(mainCat, !allSubsSelected),
            ),
            title: Text(
              mainCat.name,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: _inkPrimary,
              ),
            ),
            subtitle: Text(
              selectedSubCount > 0
                  ? 'Выбрано подкатегорий: $selectedSubCount из ${mainCat.subcategories.length}'
                  : 'Нажмите, чтобы выбрать специализации',
              style: TextStyle(
                fontSize: 12,
                fontWeight: selectedSubCount > 0
                    ? FontWeight.w600
                    : FontWeight.normal,
                color: selectedSubCount > 0
                    ? const Color(0xFF2563EB)
                    : _inkSecondary,
              ),
            ),
            children: mainCat.subcategories.map((subCat) {
              final isSubSelected = _selectedCategoryIds.contains(subCat.id);
              return CheckboxListTile(
                activeColor: _inkPrimary,
                contentPadding: const EdgeInsets.only(left: 28, right: 16),
                dense: true,
                title: Text(subCat.name),
                value: isSubSelected,
                onChanged: isDisabled
                    ? null
                    : (val) => _toggleSubCategory(mainCat, subCat, val),
              );
            }).toList(),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildLoadErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              LucideIcons.circle_alert,
              size: 44,
              color: Color(0xFFEF4444),
            ),
            const SizedBox(height: 14),
            Text(
              _loadErrorMessage ?? 'Не удалось загрузить профиль',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF475569), fontSize: 14),
            ),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              onPressed: _loadWorkerProfile,
              style: ElevatedButton.styleFrom(
                backgroundColor: _inkPrimary,
                foregroundColor: Colors.white,
                elevation: 0,
              ),
              icon: const Icon(LucideIcons.refresh_cw, size: 16),
              label: const Text('Повторить'),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // BUILD METHOD
  // ==========================================
  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(categoriesTreeProvider);
    final isMutating = ref.watch(profileMutationProvider);
    final avatarUrl = _avatarUrl?.trim() ?? '';
    final hasNetworkAvatar = avatarUrl.isNotEmpty;
    final isOOO = _legalType == LegalType.ooo;
    final innLength = isOOO ? 10 : 12;

    return Scaffold(
      backgroundColor: _surfaceCanvas,
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 4,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: _borderSubtle),
        ),
        leading: IconButton(
          tooltip: 'Назад',
          icon: const Icon(LucideIcons.arrow_left, color: _inkPrimary),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go(AppRoutes.home);
            }
          },
        ),
        title: const Text(
          'Редактировать профиль',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 18,
            letterSpacing: -0.2,
            color: _inkPrimary,
          ),
        ),
      ),
      body: _isLoadingProfile
          ? const Center(child: CircularProgressIndicator(color: _inkPrimary))
          : _loadErrorMessage != null
          ? _buildLoadErrorState()
          : SafeArea(
              child: Form(
                key: _formKey,
                child: ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 20,
                  ),
                  children: [
                    // ==========================================
                    // AVATAR PICKER HEADER
                    // ==========================================
                    Center(
                      child: GestureDetector(
                        onTap: (_isUploadingAvatar || isMutating)
                            ? null
                            : _pickAndUploadAvatar,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              width: 96,
                              height: 96,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 3,
                                ),
                              ),
                              child: ClipOval(
                                child: _localAvatarFile != null
                                    ? Image.file(
                                        _localAvatarFile!,
                                        width: 96,
                                        height: 96,
                                        cacheWidth: 256,
                                        fit: BoxFit.cover,
                                      )
                                    : hasNetworkAvatar
                                    ? CachedNetworkImage(
                                        imageUrl: avatarUrl,
                                        width: 96,
                                        height: 96,
                                        memCacheWidth: 256,
                                        memCacheHeight: 256,
                                        fit: BoxFit.cover,
                                        placeholder: (_, __) =>
                                            _buildAvatarFallback(),
                                        errorWidget: (_, __, ___) =>
                                            _buildAvatarFallback(),
                                      )
                                    : _buildAvatarFallback(),
                              ),
                            ),
                            if (_isUploadingAvatar)
                              Positioned.fill(
                                child: Container(
                                  decoration: const BoxDecoration(
                                    color: Colors.black38,
                                    shape: BoxShape.circle,
                                  ),
                                  padding: const EdgeInsets.all(24),
                                  child: const CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 3,
                                  ),
                                ),
                              ),
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: _inkPrimary,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2,
                                  ),
                                ),
                                child: const Icon(
                                  LucideIcons.camera,
                                  size: 16,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),

                    // ==========================================
                    // PERSONAL & CONTACT INFO
                    // ==========================================
                    const Text(
                      'Личные данные',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: _inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _lastNameController,
                      enabled: !isMutating,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: _inputDecoration(
                        label: 'Фамилия *',
                        icon: LucideIcons.user,
                      ),
                      validator: (v) => _validateRequiredName(v, 'фамилию'),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _firstNameController,
                      enabled: !isMutating,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: _inputDecoration(
                        label: 'Имя *',
                        icon: LucideIcons.user,
                      ),
                      validator: (v) => _validateRequiredName(v, 'имя'),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _middleNameController,
                      enabled: !isMutating,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: _inputDecoration(
                        label: 'Отчество (необязательно)',
                        icon: LucideIcons.user,
                      ),
                      validator: (v) => (v != null && v.trim().length > 80)
                          ? 'Максимум 80 символов'
                          : null,
                    ),
                    const SizedBox(height: 14),
                    _buildEmailField(isMutating),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String?>(
                      initialValue: _gender,
                      isExpanded: true,
                      decoration: _inputDecoration(
                        label: 'Пол (необязательно)',
                        icon: LucideIcons.users,
                      ),
                      items: const [
                        DropdownMenuItem<String?>(
                          value: null,
                          child: Text(
                            'Не указан',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: _inkSecondary),
                          ),
                        ),
                        DropdownMenuItem<String?>(
                          value: 'MALE',
                          child: Text(
                            'Мужской',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem<String?>(
                          value: 'FEMALE',
                          child: Text(
                            'Женский',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      onChanged: isMutating
                          ? null
                          : (val) => setState(() => _gender = val),
                    ),

                    const SizedBox(height: 28),

                    // ==========================================
                    // LEGAL & FINANCIAL INFO
                    // ==========================================
                    const Text(
                      'Юридический статус и реквизиты',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: _inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Банковские реквизиты можно оставить пустыми и добавить позже — либо заполнить все 4 поля для выплат.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: _inkSecondary,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<LegalType>(
                      initialValue: _legalType,
                      isExpanded: true,
                      decoration: _inputDecoration(
                        label: 'Правовой статус *',
                        icon: LucideIcons.briefcase,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: LegalType.selfEmployed,
                          child: Text(
                            'Самозанятый (НПД)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: LegalType.ip,
                          child: Text(
                            'ИП (Индивидуальный предприниматель)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: LegalType.ooo,
                          child: Text(
                            'ООО (Юридическое лицо)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      onChanged: isMutating
                          ? null
                          : (val) {
                              if (val != null && val != _legalType) {
                                setState(() {
                                  final oldWasOOO = _legalType == LegalType.ooo;
                                  final newIsOOO = val == LegalType.ooo;
                                  _legalType = val;
                                  if (oldWasOOO != newIsOOO) {
                                    _innController.clear();
                                  }
                                });
                              }
                            },
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _innController,
                      enabled: !isMutating,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.next,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      maxLength: innLength,
                      decoration: _inputDecoration(
                        label: 'ИНН *',
                        hint: isOOO ? '10 цифр' : '12 цифр',
                        icon: LucideIcons.file_text,
                      ).copyWith(counterText: ''),
                      validator: (val) {
                        final text = val?.trim() ?? '';
                        if (text.isEmpty) return 'Введите ИНН';
                        if (text.length != innLength) {
                          return 'ИНН должен содержать $innLength цифр';
                        }
                        return null;
                      },
                    ),
                    if (_legalType != LegalType.selfEmployed) ...[
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _companyController,
                        enabled: !isMutating,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        decoration: _inputDecoration(
                          label: _legalType == LegalType.ip
                              ? 'Полное наименование ИП *'
                              : 'Название ООО *',
                          hint: _legalType == LegalType.ip
                              ? 'ИП Иванов Иван Иванович'
                              : 'ООО "Ромашка"',
                          icon: LucideIcons.building,
                        ),
                        validator: (val) => val == null || val.trim().isEmpty
                            ? 'Обязательное поле'
                            : null,
                      ),
                    ],
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _bankNameController,
                      enabled: !isMutating,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: _inputDecoration(
                        label: 'Название банка',
                        hint: 'Например: ПАО Сбербанк',
                        icon: LucideIcons.landmark,
                      ),
                      validator: (val) {
                        if (!_hasAnyBankField) return null;
                        final text = val?.trim() ?? '';
                        if (text.length < 2) {
                          return 'Укажите корректное название банка';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _bankBikController,
                      enabled: !isMutating,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.next,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      maxLength: 9,
                      decoration: _inputDecoration(
                        label: 'БИК банка',
                        hint: '9 цифр',
                        icon: LucideIcons.hash,
                      ).copyWith(counterText: ''),
                      validator: (val) {
                        if (!_hasAnyBankField) return null;
                        final text = val?.trim() ?? '';
                        if (text.length != 9) {
                          return 'БИК должен содержать ровно 9 цифр';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _checkingAccountController,
                      enabled: !isMutating,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.next,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      maxLength: 20,
                      decoration: _inputDecoration(
                        label: 'Расчётный счёт (р/с)',
                        hint: '20 цифр',
                        icon: LucideIcons.wallet,
                      ).copyWith(counterText: ''),
                      validator: (val) {
                        if (!_hasAnyBankField) return null;
                        final text = val?.trim() ?? '';
                        if (text.length != 20) {
                          return 'Расчётный счёт должен содержать 20 цифр';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _correspondentAccountController,
                      enabled: !isMutating,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.next,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      maxLength: 20,
                      decoration: _inputDecoration(
                        label: 'Корр. счёт (к/с)',
                        hint: '20 цифр (начинается с 301)',
                        icon: LucideIcons.arrow_right_left,
                      ).copyWith(counterText: ''),
                      validator: (val) {
                        if (!_hasAnyBankField) return null;
                        final text = val?.trim() ?? '';
                        if (text.length != 20) {
                          return 'Корр. счёт должен содержать 20 цифр';
                        }
                        return null;
                      },
                    ),

                    const SizedBox(height: 28),

                    // ==========================================
                    // PROFESSIONAL DATA
                    // ==========================================
                    const Text(
                      'Профессиональные данные',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: _inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _cityController,
                      enabled: !isMutating,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: _inputDecoration(
                        label: 'Город *',
                        hint: 'Например: Москва',
                        icon: LucideIcons.building_complex,
                      ),
                      validator: (v) => v == null || v.trim().isEmpty
                          ? 'Укажите город'
                          : null,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _addressController,
                      enabled: !isMutating,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.next,
                      decoration: _inputDecoration(
                        label: 'Адрес проживания *',
                        hint: 'Улица, дом',
                        icon: LucideIcons.map_pin,
                      ),
                      validator: (v) => v == null || v.trim().isEmpty
                          ? 'Укажите адрес'
                          : null,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _experienceController,
                      enabled: !isMutating,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.next,
                      maxLength: 2,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: _inputDecoration(
                        label: 'Опыт работы (полных лет) *',
                        hint: 'Например: 3',
                        icon: LucideIcons.calendar,
                      ).copyWith(counterText: ''),
                      validator: (v) {
                        final text = v?.trim() ?? '';
                        if (text.isEmpty) return 'Укажите опыт работы';
                        final parsed = int.tryParse(text);
                        if (parsed == null || parsed < 0 || parsed > 60) {
                          return 'Введите число от 0 до 60';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _descriptionController,
                      enabled: !isMutating,
                      maxLines: 4,
                      minLines: 2,
                      maxLength: 1000,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: _inputDecoration(
                        label: 'О себе и своём опыте',
                        hint: 'Расскажите о своих навыках, наличии профессионального инструмента и выполненных работах...',
                        icon: LucideIcons.file_text,
                      ),
                    ),
                    const SizedBox(height: 12),

                    // ==========================================
                    // VEHICLE TOGGLE & INPUTS
                    // ==========================================
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: _borderSubtle),
                      ),
                      child: SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        activeThumbColor: Colors.white,
                        activeTrackColor: _inkPrimary,
                        title: const Text(
                          'Есть личный автомобиль',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: _inkPrimary,
                          ),
                        ),
                        subtitle: const Text(
                          'Позволяет брать заказы с выездом и доставкой',
                          style: TextStyle(fontSize: 12.5),
                        ),
                        value: _hasVehicle,
                        onChanged: isMutating
                            ? null
                            : (val) => setState(() => _hasVehicle = val),
                      ),
                    ),
                    if (_hasVehicle) ...[
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _vehicleModelController,
                        enabled: !isMutating,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        decoration: _inputDecoration(
                          label: 'Марка и модель авто *',
                          hint: 'Например: Lada Largus',
                          icon: LucideIcons.car,
                        ),
                        validator: (v) {
                          if (_hasVehicle && (v == null || v.trim().isEmpty)) {
                            return 'Укажите марку и модель авто';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _vehicleNumberController,
                        enabled: !isMutating,
                        textCapitalization: TextCapitalization.characters,
                        textInputAction: TextInputAction.done,
                        decoration: _inputDecoration(
                          label: 'Госномер авто *',
                          hint: 'Например: А123ВС 77',
                          icon: LucideIcons.hash,
                        ),
                        validator: (v) {
                          if (_hasVehicle && (v == null || v.trim().isEmpty)) {
                            return 'Укажите госномер автомобиля';
                          }
                          return null;
                        },
                      ),
                    ],

                    const SizedBox(height: 28),

                    // ==========================================
                    // CATEGORIES
                    // ==========================================
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Категории услуг *',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: _inkPrimary,
                            ),
                          ),
                        ),
                        if (_selectedCategoryIds.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF2563EB)
                                  .withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              'Выбрано: ${_selectedCategoryIds.length}',
                              style: const TextStyle(
                                color: Color(0xFF2563EB),
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Отметьте специализации, по которым вы принимаете заказы',
                      style: TextStyle(fontSize: 13, color: _inkSecondary),
                    ),
                    const SizedBox(height: 12),

                    categoriesAsync.when(
                      loading: () => const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(
                          child: CircularProgressIndicator(color: _inkPrimary),
                        ),
                      ),
                      error: (err, _) {
                        final msg = err is ApiException
                            ? err.message
                            : ApiException.fromDioException(err).message;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Column(
                            children: [
                              Text(
                                'Не удалось загрузить категории: $msg',
                                style: const TextStyle(color: _dangerRed),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: () =>
                                    ref.invalidate(categoriesTreeProvider),
                                icon: const Icon(Icons.refresh),
                                label: const Text('Повторить'),
                              ),
                            ],
                          ),
                        );
                      },
                      data: (cats) => _buildCategoryTree(cats, isMutating),
                    ),

                    if (_errorMessage != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFFECACA)),
                        ),
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(
                            color: Color(0xFF991B1B),
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 28),
                    SizedBox(
                      height: 54,
                      child: ElevatedButton(
                        onPressed: (isMutating || _isUploadingAvatar)
                            ? null
                            : _saveProfile,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _inkPrimary,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shadowColor: Colors.transparent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: isMutating
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2.5,
                                ),
                              )
                            : const Text(
                                'Сохранить изменения',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
    );
  }
}

// ============================================================
// 6-DIGIT EMAIL OTP VERIFICATION BOTTOM SHEET
// ============================================================
class _EmailOtpVerificationSheet extends ConsumerStatefulWidget {
  final String targetEmail;
  final int initialCooldownSeconds;

  const _EmailOtpVerificationSheet({
    required this.targetEmail,
    this.initialCooldownSeconds = 50,
  });

  @override
  ConsumerState<_EmailOtpVerificationSheet> createState() =>
      _EmailOtpVerificationSheetState();
}

class _EmailOtpVerificationSheetState
    extends ConsumerState<_EmailOtpVerificationSheet> {
  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceSubtle = Color(0xFFF8FAFC);
  static const Color _surfaceMuted = Color(0xFFF1F5F9);
  static const Color _borderSubtle = Color(0xFFE2E8F0);
  static const Color _borderStrong = Color(0xFFCBD5E1);
  static const Color _dangerRed = Color(0xFFDC2626);
  static const Color _accentEmerald = Color(0xFF16A34A);

  final _otpController = TextEditingController();
  final _otpFocusNode = FocusNode();

  Timer? _resendTimer;
  int _resendSecondsRemaining = 0;
  bool _isVerifying = false;
  bool _isResending = false;
  String _lastAutoSubmittedOtp = '';
  String? _errorMessage;
  String? _infoMessage;

  @override
  void initState() {
    super.initState();
    _otpFocusNode.addListener(_onFocusChanged);
    _startResendTimer(widget.initialCooldownSeconds);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _otpFocusNode.requestFocus();
      }
    });
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _otpFocusNode.removeListener(_onFocusChanged);
    _otpFocusNode.dispose();
    _otpController.dispose();
    super.dispose();
  }

  void _startResendTimer([int seconds = 50]) {
    _resendTimer?.cancel();
    final safeSeconds = seconds.clamp(0, 300);
    setState(() => _resendSecondsRemaining = safeSeconds);
    if (safeSeconds <= 0) return;

    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendSecondsRemaining <= 1) {
        timer.cancel();
        setState(() => _resendSecondsRemaining = 0);
      } else {
        setState(() => _resendSecondsRemaining -= 1);
      }
    });
  }

  Future<void> _verifyOtp() async {
    if (_isVerifying) return;
    final code = _otpController.text.trim();
    if (code.length != 6) {
      setState(() => _errorMessage = 'Введите все 6 цифр кода из письма');
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _isVerifying = true;
      _errorMessage = null;
      _infoMessage = null;
    });

    try {
      final successMessage = await ref
          .read(profileMutationProvider.notifier)
          .verifyContactOtp(
            type: 'EMAIL',
            target: widget.targetEmail,
            otp: code,
          );

      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop(successMessage);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isVerifying = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Неверный или просроченный код подтверждения';
        _isVerifying = false;
      });
    }
  }

  Future<void> _resendOtp() async {
    if (_isResending || _isVerifying || _resendSecondsRemaining > 0) return;

    setState(() {
      _isResending = true;
      _errorMessage = null;
      _infoMessage = null;
    });

    try {
      final res = await ref
          .read(profileMutationProvider.notifier)
          .resendContactOtp(type: 'EMAIL', target: widget.targetEmail);

      if (!mounted) return;
      _otpController.clear();
      _lastAutoSubmittedOtp = '';
      setState(() => _infoMessage = res.message);
      _startResendTimer(res.cooldownSeconds);
      _otpFocusNode.requestFocus();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.retryAfter != null && e.retryAfter! > 0) {
        _startResendTimer(e.retryAfter!);
      }
      setState(() => _errorMessage = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorMessage = 'Не удалось отправить код повторно');
    } finally {
      if (mounted) {
        setState(() => _isResending = false);
      }
    }
  }

  Widget _buildSixDigitBoxes() {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _otpController,
      builder: (context, value, _) {
        final code = value.text;
        final bool hasError = _errorMessage != null;
        final bool isFocused = _otpFocusNode.hasFocus;

        return Stack(
          alignment: Alignment.center,
          children: [
            Row(
              children: List.generate(6, (index) {
                final bool isFilled = index < code.length;
                final bool isActive =
                    isFocused &&
                    !_isVerifying &&
                    (index == code.length || (code.length == 6 && index == 5));
                final String digit = isFilled ? code[index] : '';

                final Color borderColor = hasError
                    ? const Color(0xFFEF4444)
                    : isActive
                    ? _inkPrimary
                    : isFilled
                    ? _borderStrong
                    : _borderSubtle;

                final Color fillColor = hasError
                    ? const Color(0xFFFEF2F2)
                    : isActive
                    ? Colors.white
                    : _surfaceSubtle;

                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: index == 5 ? 0 : 8),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      height: 54,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: fillColor,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: borderColor,
                          width: isActive || hasError ? 1.6 : 1.0,
                        ),
                      ),
                      child: isFilled
                          ? Text(
                              digit,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: hasError ? _dangerRed : _inkPrimary,
                              ),
                            )
                          : isActive
                          ? Container(
                              width: 2,
                              height: 22,
                              decoration: BoxDecoration(
                                color: _inkPrimary,
                                borderRadius: BorderRadius.circular(1),
                              ),
                            )
                          : const Text(
                              '•',
                              style: TextStyle(
                                fontSize: 20,
                                color: Color(0xFFCBD5E1),
                              ),
                            ),
                    ),
                  ),
                );
              }),
            ),
            Positioned.fill(
              child: Opacity(
                opacity: 0.0,
                child: TextField(
                  controller: _otpController,
                  focusNode: _otpFocusNode,
                  enabled: !_isVerifying,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  showCursor: false,
                  enableSuggestions: false,
                  autocorrect: false,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  onTap: () {
                    final len = _otpController.text.length;
                    _otpController.selection = TextSelection.collapsed(
                      offset: len,
                    );
                  },
                  onChanged: (raw) {
                    if (_errorMessage != null || _infoMessage != null) {
                      setState(() {
                        _errorMessage = null;
                        _infoMessage = null;
                      });
                    }

                    if (raw.length < 6) {
                      _lastAutoSubmittedOtp = '';
                      return;
                    }

                    // Automatically verify as soon as the 6th box is filled
                    if (raw.length == 6 &&
                        !_isVerifying &&
                        raw != _lastAutoSubmittedOtp) {
                      _lastAutoSubmittedOtp = raw;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted &&
                            !_isVerifying &&
                            _otpController.text.trim().length == 6) {
                          _verifyOtp();
                        }
                      });
                    }
                  },
                  onSubmitted: (_) {
                    if (_otpController.text.trim().length == 6) {
                      _verifyOtp();
                    }
                  },
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    counterText: '',
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isVerifying,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.only(
            left: 22,
            right: 22,
            top: 14,
            bottom: MediaQuery.viewInsetsOf(context).bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _borderSubtle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'Подтверждение Email',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: _inkPrimary,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Мы отправили 6-значный код подтверждения на указанную почту',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: _inkSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _surfaceMuted,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    widget.targetEmail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _inkPrimary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Six flat OTP digit boxes
              _buildSixDigitBoxes(),

              if (_errorMessage != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: Icon(
                          LucideIcons.circle_alert,
                          color: _dangerRed,
                          size: 17,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(
                            color: Color(0xFF991B1B),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (_infoMessage != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        LucideIcons.circle_check,
                        color: _accentEmerald,
                        size: 17,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _infoMessage!,
                          style: const TextStyle(
                            color: Color(0xFF065F46),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 18),

              // Red Resend Countdown Timer / Resend CTA
              Center(
                child: _resendSecondsRemaining > 0
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              LucideIcons.clock,
                              size: 14,
                              color: _dangerRed,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Повторная отправка через $_resendSecondsRemaining сек.',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: _dangerRed,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      )
                    : TextButton.icon(
                        onPressed: (_isResending || _isVerifying)
                            ? null
                            : _resendOtp,
                        icon: _isResending
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(LucideIcons.refresh_cw, size: 15),
                        label: const Text(
                          'Отправить код повторно',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
              ),

              const SizedBox(height: 18),

              // Primary Verify CTA
              SizedBox(
                height: 50,
                child: ElevatedButton(
                  onPressed: _isVerifying ? null : _verifyOtp,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _inkPrimary,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: const Color(0xFF94A3B8),
                    elevation: 0,
                    shadowColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _isVerifying
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Подтвердить Email',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: _isVerifying
                    ? null
                    : () => Navigator.of(context, rootNavigator: true).pop(),
                child: const Text(
                  'Подтвердить позже',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: _inkSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
