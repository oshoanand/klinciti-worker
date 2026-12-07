import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../auth/providers/auth_provider.dart';
import '../../profile/providers/profile_provider.dart';
import '../providers/registration_provider.dart';

class Step4Screen extends ConsumerStatefulWidget {
  const Step4Screen({super.key});

  @override
  ConsumerState<Step4Screen> createState() => _Step4ScreenState();
}

class _Step4ScreenState extends ConsumerState<Step4Screen> {
  final _formKey = GlobalKey<FormState>();

  final _bankNameController = TextEditingController();
  final _bankBikController = TextEditingController();
  final _checkingAccountController = TextEditingController();
  final _correspondentAccountController = TextEditingController();

  bool _isLoadingExisting = false;
  bool _isSubmitting = false;
  bool _isSkipping = false;
  bool _hasAnyInput = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final state = ref.read(registrationProvider);
    if (state.bankName != null) _bankNameController.text = state.bankName!;
    if (state.bankBik != null) _bankBikController.text = state.bankBik!;
    if (state.checkingAccount != null) {
      _checkingAccountController.text = state.checkingAccount!;
    }
    if (state.correspondentAccount != null) {
      _correspondentAccountController.text = state.correspondentAccount!;
    }

    _hasAnyInput = _computeHasAnyInput();
    _bankNameController.addListener(_onInputChanged);
    _bankBikController.addListener(_onInputChanged);
    _checkingAccountController.addListener(_onInputChanged);
    _correspondentAccountController.addListener(_onInputChanged);

    // Pre-fill saved bank details if an already-approved worker opened this screen from Profile
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final isApproved = ref.read(workerModerationStatusProvider) == 'APPROVED';
      if (isApproved && !_hasAnyInput) {
        _prefillApprovedWorkerBankDetails();
      }
    });
  }

  bool _computeHasAnyInput() {
    return _bankNameController.text.trim().isNotEmpty ||
        _bankBikController.text.trim().isNotEmpty ||
        _checkingAccountController.text.trim().isNotEmpty ||
        _correspondentAccountController.text.trim().isNotEmpty;
  }

  void _onInputChanged() {
    final next = _computeHasAnyInput();
    if (next != _hasAnyInput && mounted) {
      setState(() => _hasAnyInput = next);
    }
  }

  void _syncStep4Draft() {
    if (!ref.read(isAuthenticatedProvider)) return;
    ref
        .read(registrationProvider.notifier)
        .updateStep4(
          bankName: _bankNameController.text.trim(),
          bankBik: _bankBikController.text.trim(),
          checkingAccount: _checkingAccountController.text.trim(),
          correspondentAccount: _correspondentAccountController.text.trim(),
        );
  }

  Future<void> _prefillApprovedWorkerBankDetails() async {
    setState(() => _isLoadingExisting = true);
    try {
      final profile = await ref
          .read(profileMutationProvider.notifier)
          .fetchProfileForEdit();
      if (!mounted) return;
      _bankNameController.text = (profile.bankName ?? '').trim();
      _bankBikController.text = (profile.bankBik ?? '').trim();
      _checkingAccountController.text = (profile.checkingAccount ?? '').trim();
      _correspondentAccountController.text =
          (profile.correspondentAccount ?? '').trim();
    } catch (_) {
      // Allow manual entry if pre-fill fails
    } finally {
      if (mounted) setState(() => _isLoadingExisting = false);
    }
  }

  @override
  void dispose() {
    _bankNameController.removeListener(_onInputChanged);
    _bankBikController.removeListener(_onInputChanged);
    _checkingAccountController.removeListener(_onInputChanged);
    _correspondentAccountController.removeListener(_onInputChanged);
    _bankNameController.dispose();
    _bankBikController.dispose();
    _checkingAccountController.dispose();
    _correspondentAccountController.dispose();
    super.dispose();
  }

  void _handleBack({required bool isApproved}) {
    if (_isSubmitting || _isSkipping) return;
    if (isApproved) {
      if (context.canPop()) {
        context.pop();
      } else {
        context.go(AppRoutes.home);
      }
    } else {
      _syncStep4Draft();
      context.go(AppRoutes.workerStep3);
    }
  }

  Future<void> _completeOnboardingLocally({required bool skipped}) async {
    await ref.read(authControllerProvider).updateCurrentUser({
      'moderationStatus': 'PENDING',
      'moderation_status': 'PENDING',
      'onboardingCompleted': true,
      'onboarding_completed': true,
      'requiresOnboarding': false,
      'onboardingStep': 5,
    });

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          skipped
              ? 'Анкета отправлена на проверку. Реквизиты можно заполнить позже в профиле.'
              : 'Регистрация успешно завершена! Анкета отправлена на проверку.',
        ),
        backgroundColor: const Color(0xFF16A34A),
        behavior: SnackBarBehavior.floating,
      ),
    );

    context.go(AppRoutes.workerPendingReview);
  }

  Future<void> _skipForNow() async {
    if (_isSubmitting || _isSkipping) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _isSkipping = true;
      _errorMessage = null;
    });

    try {
      ref.read(registrationProvider.notifier).clearStep4Draft();
      await ref
          .read(registrationProvider.notifier)
          .submitStep4ToServer(skip: true);
      if (!mounted) return;

      await _completeOnboardingLocally(skipped: true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.message);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorMessage =
              'Не удалось завершить регистрацию. Попробуйте позже.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSkipping = false);
      }
    }
  }

  Future<void> _submit({required bool isApproved}) async {
    if (_isSubmitting || _isSkipping) return;
    FocusScope.of(context).unfocus();

    // During onboarding, tapping the main CTA with all fields empty finishes cleanly without forcing requisites
    if (!isApproved && !_computeHasAnyInput()) {
      await _skipForNow();
      return;
    }

    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      _syncStep4Draft();
      await ref
          .read(registrationProvider.notifier)
          .submitStep4ToServer(skip: false);
      if (!mounted) return;

      if (isApproved) {
        ref.invalidate(workerProfileProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Банковские реквизиты обновлены'),
            backgroundColor: Color(0xFF16A34A),
            behavior: SnackBarBehavior.floating,
          ),
        );
        if (context.canPop()) {
          context.pop();
        } else {
          context.go(AppRoutes.home);
        }
        return;
      }

      await _completeOnboardingLocally(skipped: false);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.message);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorMessage =
              'Не удалось сохранить реквизиты. Попробуйте позже.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  InputDecoration _inputDecoration({
    required String label,
    String? hint,
    required IconData icon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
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
    final state = ref.watch(registrationProvider);
    final isApproved = ref.watch(workerModerationStatusProvider) == 'APPROVED';
    final isOOO = state.legalType == LegalType.ooo;
    final isSelfEmployed =
        state.legalType == null || state.legalType == LegalType.selfEmployed;
    final bool isBusy = _isSubmitting || _isSkipping;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBack(isApproved: isApproved);
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          elevation: 0,
          title: Text(
            isApproved ? 'Банковские реквизиты' : 'Реквизиты (Шаг 4/4)',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 18,
              color: Color(0xFF0F172A),
            ),
          ),
          leading: IconButton(
            icon: const Icon(LucideIcons.arrow_left, color: Color(0xFF0F172A)),
            tooltip: isApproved ? 'Назад' : 'Назад к шагу 3',
            onPressed: isBusy
                ? null
                : () => _handleBack(isApproved: isApproved),
          ),
          actions: [
            if (!isApproved)
              TextButton(
                onPressed: isBusy ? null : _skipForNow,
                child: const Text(
                  'Пропустить',
                  style: TextStyle(
                    color: Color(0xFF2563EB),
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
          ],
        ),
        body: _isLoadingExisting
            ? const Center(
                child: CircularProgressIndicator(color: Color(0xFF0F172A)),
              )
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
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.blue.shade50,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.blue.shade100),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              LucideIcons.info,
                              color: Colors.blue.shade700,
                              size: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                isApproved
                                    ? (isOOO
                                          ? 'Введите расчётный счёт вашей компании. Платформа Klinciti производит B2B выплаты только на счета банков РФ в рублях.'
                                          : (isSelfEmployed
                                                ? 'Укажите реквизиты вашего счёта в российском банке для получения безналичных выплат.'
                                                : 'Укажите расчётный счёт ИП для перечисления безналичных выплат от платформы.'))
                                    : 'Этот шаг необязателен. Вы можете указать реквизиты сейчас или заполнить их позже в настройках профиля после проверки анкеты.',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: Colors.blue.shade900,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),

                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Банковские реквизиты',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          if (!isApproved)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: const Color(0xFFCBD5E1),
                                ),
                              ),
                              child: const Text(
                                'Необязательно',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF475569),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Если заполняете сейчас, укажите полные реквизиты по справке из банка РФ.',
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.grey.shade600,
                        ),
                      ),
                      const SizedBox(height: 20),

                      TextFormField(
                        controller: _bankNameController,
                        enabled: !isBusy,
                        textCapitalization: TextCapitalization.words,
                        decoration: _inputDecoration(
                          label: isApproved
                              ? 'Название банка *'
                              : 'Название банка',
                          hint: 'Например: ПАО Сбербанк',
                          icon: LucideIcons.landmark,
                        ),
                        validator: (val) {
                          final text = val?.trim() ?? '';
                          if (!isApproved && !_computeHasAnyInput()) {
                            return null;
                          }
                          return text.isEmpty ? 'Укажите название банка' : null;
                        },
                      ),
                      const SizedBox(height: 16),

                      TextFormField(
                        controller: _bankBikController,
                        enabled: !isBusy,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        maxLength: 9,
                        decoration: _inputDecoration(
                          label: isApproved ? 'БИК банка *' : 'БИК банка',
                          hint: '9 цифр',
                          icon: LucideIcons.hash,
                        ).copyWith(counterText: ''),
                        validator: (val) {
                          final text = val?.trim() ?? '';
                          if (!isApproved && !_computeHasAnyInput()) {
                            return null;
                          }
                          if (text.isEmpty) return 'Введите БИК';
                          if (text.length != 9) {
                            return 'БИК должен содержать ровно 9 цифр';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),

                      TextFormField(
                        controller: _checkingAccountController,
                        enabled: !isBusy,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        maxLength: 20,
                        decoration: _inputDecoration(
                          label: (isOOO || !isSelfEmployed)
                              ? (isApproved
                                    ? 'Расчётный счёт (р/с) *'
                                    : 'Расчётный счёт (р/с)')
                              : (isApproved
                                    ? 'Расчётный или лицевой счёт *'
                                    : 'Расчётный или лицевой счёт'),
                          hint: '20 цифр (начинается с 408 или 407)',
                          icon: LucideIcons.wallet,
                        ).copyWith(counterText: ''),
                        validator: (val) {
                          final text = val?.trim() ?? '';
                          if (!isApproved && !_computeHasAnyInput()) {
                            return null;
                          }
                          if (text.isEmpty) return 'Введите номер счёта';
                          if (text.length != 20) {
                            return 'Номер счёта должен содержать ровно 20 цифр';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),

                      TextFormField(
                        controller: _correspondentAccountController,
                        enabled: !isBusy,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        maxLength: 20,
                        decoration: _inputDecoration(
                          label: isApproved
                              ? 'Корр. счёт (к/с) *'
                              : 'Корр. счёт (к/с)',
                          hint: '20 цифр (начинается с 301)',
                          icon: LucideIcons.arrow_right_left,
                        ).copyWith(counterText: ''),
                        validator: (val) {
                          final text = val?.trim() ?? '';
                          if (!isApproved && !_computeHasAnyInput()) {
                            return null;
                          }
                          if (text.isEmpty) return 'Введите корр. счёт банка';
                          if (text.length != 20) {
                            return 'Корр. счёт должен содержать ровно 20 цифр';
                          }
                          return null;
                        },
                      ),

                      if (_errorMessage != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                LucideIcons.triangle_alert,
                                color: Color(0xFFDC2626),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: TextStyle(
                                    color: Colors.red.shade800,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 32),

                      SizedBox(
                        height: 54,
                        child: ElevatedButton(
                          onPressed: isBusy
                              ? null
                              : () => _submit(isApproved: isApproved),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: isApproved
                                ? const Color(0xFF0F172A)
                                : const Color(0xFF16A34A),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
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
                              : Text(
                                  isApproved
                                      ? 'Сохранить реквизиты'
                                      : (_hasAnyInput
                                            ? 'Сохранить и завершить'
                                            : 'Завершить регистрацию'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                        ),
                      ),

                      if (!isApproved) ...[
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 50,
                          child: OutlinedButton(
                            onPressed: isBusy ? null : _skipForNow,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF0F172A),
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _isSkipping
                                ? const SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Color(0xFF0F172A),
                                    ),
                                  )
                                : const Text(
                                    'Пропустить и заполнить позже',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Нажимая «Завершить» или «Пропустить», вы отправляете анкету на проверку и соглашаетесь с правилами платформы.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ],
                      const SizedBox(height: 32),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
