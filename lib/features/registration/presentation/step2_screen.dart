import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../auth/providers/auth_provider.dart';
import '../data/category_model.dart';
import '../providers/registration_provider.dart';

class Step2Screen extends ConsumerStatefulWidget {
  const Step2Screen({super.key});

  @override
  ConsumerState<Step2Screen> createState() => _Step2ScreenState();
}

class _Step2ScreenState extends ConsumerState<Step2Screen> {
  final _formKey = GlobalKey<FormState>();

  // Legal & Financial Fields
  LegalType _legalType = LegalType.selfEmployed;
  final _innController = TextEditingController();
  final _companyController = TextEditingController();

  // Professional Fields
  final _cityController = TextEditingController();
  final _addressController = TextEditingController();
  final _experienceController = TextEditingController();
  final _descriptionController = TextEditingController();

  // Vehicle Fields
  bool _hasVehicle = false;
  final _vehicleModelController = TextEditingController();
  final _vehicleNumberController = TextEditingController();

  bool _isSubmitting = false;
  bool _isLoggingOut = false;

  // Stores both selected main category IDs and subcategory IDs
  final Set<String> _selectedCategoryIds = {};

  @override
  void initState() {
    super.initState();
    final state = ref.read(registrationProvider);
    _legalType = state.legalType ?? LegalType.selfEmployed;
    if (state.inn != null) _innController.text = state.inn!;
    if (state.companyName != null) _companyController.text = state.companyName!;
    if (state.city != null) _cityController.text = state.city!;
    if (state.address != null) _addressController.text = state.address!;
    if (state.experience != null) {
      _experienceController.text = state.experience!;
    }
    if (state.description != null) {
      _descriptionController.text = state.description!;
    }
    _hasVehicle = state.hasVehicle ?? false;
    if (state.vehicleModel != null) {
      _vehicleModelController.text = state.vehicleModel!;
    }
    if (state.vehicleNumber != null) {
      _vehicleNumberController.text = state.vehicleNumber!;
    }
    _selectedCategoryIds.addAll(state.selectedCategoryIds);
  }

  @override
  void dispose() {
    _innController.dispose();
    _companyController.dispose();
    _cityController.dispose();
    _addressController.dispose();
    _experienceController.dispose();
    _descriptionController.dispose();
    _vehicleModelController.dispose();
    _vehicleNumberController.dispose();
    super.dispose();
  }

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

  Future<void> _handleLogout() async {
    if (_isLoggingOut || _isSubmitting) return;
    setState(() => _isLoggingOut = true);
    try {
      await ref.read(authControllerProvider).logout(context);
    } finally {
      if (mounted) setState(() => _isLoggingOut = false);
    }
  }

  Future<void> _submit() async {
    if (_isSubmitting || _isLoggingOut) return;
    FocusScope.of(context).unfocus();

    if (!_formKey.currentState!.validate()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Проверьте заполнение обязательных полей'),
          backgroundColor: Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (_selectedCategoryIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Выберите хотя бы одну категорию услуг'),
          backgroundColor: Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    ref
        .read(registrationProvider.notifier)
        .updateStep2(
          legalType: _legalType,
          inn: _innController.text.trim(),
          companyName: _legalType == LegalType.selfEmployed
              ? null
              : _companyController.text.trim(),
          city: _cityController.text.trim(),
          address: _addressController.text.trim(),
          experience: _experienceController.text.trim(),
          description: _descriptionController.text.trim(),
          hasVehicle: _hasVehicle,
          vehicleModel: _hasVehicle
              ? _vehicleModelController.text.trim()
              : null,
          vehicleNumber: _hasVehicle
              ? _vehicleNumberController.text.trim().toUpperCase()
              : null,
        );

    ref
        .read(registrationProvider.notifier)
        .updateCategories(_selectedCategoryIds.toList());

    setState(() => _isSubmitting = true);

    try {
      await ref.read(registrationProvider.notifier).submitStep2ToServer();
      if (!mounted) return;

      await ref.read(authControllerProvider).updateCurrentUser({
        'onboardingStep': 3,
      });

      if (mounted) {
        context.go(AppRoutes.workerStep3);
      }
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor: const Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось сохранить анкету. Попробуйте позже.'),
            backgroundColor: Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Widget _buildCategoryTree(List<CategoryModel> categories) {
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
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: isMainSelected
                    ? const Color(0xFF0F172A)
                    : const Color(0xFFE2E8F0),
                width: isMainSelected ? 1.5 : 1.0,
              ),
            ),
            child: CheckboxListTile(
              activeColor: const Color(0xFF0F172A),
              value: isMainSelected,
              title: Text(
                mainCat.name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              onChanged: (val) => _toggleMainCategory(mainCat, val),
            ),
          );
        }

        return Card(
          elevation: 0,
          color: Colors.white,
          margin: const EdgeInsets.only(bottom: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: (isMainSelected || selectedSubCount > 0)
                  ? const Color(0xFF0F172A)
                  : const Color(0xFFE2E8F0),
              width: (isMainSelected || selectedSubCount > 0) ? 1.5 : 1.0,
            ),
          ),
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            leading: Checkbox(
              activeColor: const Color(0xFF0F172A),
              tristate: true,
              value: allSubsSelected
                  ? true
                  : (someSubsSelected ? null : isMainSelected),
              onChanged: (_) => _toggleMainCategory(mainCat, !allSubsSelected),
            ),
            title: Text(
              mainCat.name,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: Color(0xFF0F172A),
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
                    : Colors.grey.shade600,
              ),
            ),
            children: mainCat.subcategories.map((subCat) {
              final isSubSelected = _selectedCategoryIds.contains(subCat.id);
              return CheckboxListTile(
                activeColor: const Color(0xFF0F172A),
                contentPadding: const EdgeInsets.only(left: 28, right: 16),
                dense: true,
                title: Text(subCat.name),
                value: isSubSelected,
                onChanged: (val) => _toggleSubCategory(mainCat, subCat, val),
              );
            }).toList(),
          ),
        );
      }).toList(),
    );
  }

  InputDecoration _inputDecoration({
    required String label,
    String? hint,
    required IconData icon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      alignLabelWithHint: true,
      errorMaxLines: 2,
      prefixIcon: Icon(icon, size: 20, color: const Color(0xFF64748B)),
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFF0F172A), width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(categoriesTreeProvider);
    final isOOO = _legalType == LegalType.ooo;
    final innLength = isOOO ? 10 : 12;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Юридический профиль (Шаг 2/4)',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 17,
            color: Color(0xFF0F172A),
          ),
        ),
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            tooltip: 'Выйти из аккаунта',
            icon: _isLoggingOut
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFFDC2626),
                    ),
                  )
                : const Icon(
                    LucideIcons.log_out,
                    color: Color(0xFFDC2626),
                    size: 20,
                  ),
            onPressed: (_isSubmitting || _isLoggingOut) ? null : _handleLogout,
          ),
        ],
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            children: [
              const Text(
                'Форма занятости',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Выберите ваш налоговый статус согласно законодательству РФ. Это потребуется для B2B выплат.',
                style: TextStyle(
                  color: Colors.grey.shade600,
                  fontSize: 13,
                  height: 1.4,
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
                onChanged: _isSubmitting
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
              const SizedBox(height: 16),

              TextFormField(
                controller: _innController,
                enabled: !_isSubmitting,
                keyboardType: TextInputType.number,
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
              const SizedBox(height: 16),

              if (_legalType != LegalType.selfEmployed) ...[
                TextFormField(
                  controller: _companyController,
                  enabled: !_isSubmitting,
                  textCapitalization: TextCapitalization.words,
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
                const SizedBox(height: 16),
              ],

              const SizedBox(height: 16),

              const Text(
                'Основная информация',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _cityController,
                enabled: !_isSubmitting,
                textCapitalization: TextCapitalization.words,
                decoration: _inputDecoration(
                  label: 'Город *',
                  hint: 'Например: Москва',
                  icon: LucideIcons.building_complex,
                ),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Укажите город' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _addressController,
                enabled: !_isSubmitting,
                textCapitalization: TextCapitalization.sentences,
                decoration: _inputDecoration(
                  label: 'Адрес проживания / Офиса *',
                  hint: 'Улица, дом',
                  icon: LucideIcons.map_pin,
                ),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Укажите адрес' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _experienceController,
                enabled: !_isSubmitting,
                keyboardType: TextInputType.number,
                maxLength: 2,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: _inputDecoration(
                  label: 'Опыт работы (полных лет) *',
                  hint: 'Например: 3',
                  icon: LucideIcons.calendar,
                ).copyWith(counterText: ''),
                validator: (v) {
                  if (v == null || v.trim().isEmpty) {
                    return 'Укажите опыт работы';
                  }
                  final parsed = int.tryParse(v.trim());
                  if (parsed == null || parsed < 0 || parsed > 70) {
                    return 'Введите корректное число (0–70)';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),

              TextFormField(
                controller: _descriptionController,
                enabled: !_isSubmitting,
                maxLines: 3,
                minLines: 2,
                maxLength: 1000,
                textCapitalization: TextCapitalization.sentences,
                decoration: _inputDecoration(
                  label: 'О себе и своём опыте *',
                  hint: 'Расскажите о своих навыках, инструментах и выполненных работах...',
                  icon: LucideIcons.clipboard_list,
                ),
                validator: (v) => v == null || v.trim().length < 10
                    ? 'Напишите подробнее (минимум 10 символов)'
                    : null,
              ),
              const SizedBox(height: 12),

              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: Colors.white,
                  activeTrackColor: const Color(0xFF0F172A),
                  title: const Text(
                    'Есть личный автомобиль',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  subtitle: const Text(
                    'Позволяет брать заказы с выездом и доставкой',
                    style: TextStyle(fontSize: 12.5),
                  ),
                  value: _hasVehicle,
                  onChanged: _isSubmitting
                      ? null
                      : (val) => setState(() => _hasVehicle = val),
                ),
              ),
              if (_hasVehicle) ...[
                const SizedBox(height: 14),
                TextFormField(
                  controller: _vehicleModelController,
                  enabled: !_isSubmitting,
                  textCapitalization: TextCapitalization.words,
                  decoration: _inputDecoration(
                    label: 'Марка и модель авто *',
                    hint: 'Например: Lada Largus / ГАЗель Next',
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
                  enabled: !_isSubmitting,
                  textCapitalization: TextCapitalization.characters,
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
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Категории услуг *',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F172A),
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
                        color: const Color(0xFF2563EB).withValues(alpha: 0.1),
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
              Text(
                'Отметьте категории и подкатегории, по которым вы готовы принимать заказы',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 12),

              categoriesAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (err, _) {
                  final errMsg = err is ApiException
                      ? err.message
                      : 'Не удалось загрузить список категорий.';
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Column(
                      children: [
                        Text(
                          errMsg,
                          style: const TextStyle(color: Color(0xFFDC2626)),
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
                data: _buildCategoryTree,
              ),

              const SizedBox(height: 28),
              SizedBox(
                height: 54,
                child: ElevatedButton(
                  onPressed: (_isSubmitting || _isLoggingOut) ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: _isSubmitting
                      ? const SizedBox(
                          height: 22,
                          width: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Продолжить',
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
