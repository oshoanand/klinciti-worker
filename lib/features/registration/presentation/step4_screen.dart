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

    // Pre-fill saved bank details if an already-approved worker opened this screen from ProfileDrawer
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final isApproved = ref.read(workerModerationStatusProvider) == 'APPROVED';
      if (isApproved && _bankNameController.text.isEmpty) {
        _prefillApprovedWorkerBankDetails();
      }
    });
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
    _bankNameController.dispose();
    _bankBikController.dispose();
    _checkingAccountController.dispose();
    _correspondentAccountController.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool isApproved}) async {
    if (_isSubmitting) return;
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      ref
          .read(registrationProvider.notifier)
          .updateStep4(
            bankName: _bankNameController.text.trim(),
            bankBik: _bankBikController.text.trim(),
            checkingAccount: _checkingAccountController.text.trim(),
            correspondentAccount: _correspondentAccountController.text.trim(),
          );

      await ref.read(registrationProvider.notifier).submitStep4ToServer();
      if (!mounted) return;

      if (isApproved) {
        ref.invalidate(workerProfileProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Банковские реквизиты обновлены'),
            backgroundColor: Colors.green,
          ),
        );
        if (context.canPop()) {
          context.pop();
        } else {
          context.go(AppRoutes.home);
        }
        return;
      }

      // Onboarding completion: mark onboarding_completed = true & PENDING moderation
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
        const SnackBar(
          content: Text(
            'Регистрация успешно завершена! Анкета отправлена на проверку.',
          ),
          backgroundColor: Colors.green,
        ),
      );

      context.go(AppRoutes.workerPendingReview);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = 'Ошибка сохранения реквизитов: $e');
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

    return Scaffold(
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
          onPressed: _isSubmitting
              ? null
              : () {
                  if (isApproved) {
                    if (context.canPop()) {
                      context.pop();
                    } else {
                      context.go(AppRoutes.home);
                    }
                  } else {
                    context.go(AppRoutes.workerStep3);
                  }
                },
        ),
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
                              isOOO
                                  ? 'Введите расчетный счет вашей компании. Платформа Klinciti производит B2B выплаты только на счета банков РФ в рублях.'
                                  : (isSelfEmployed
                                        ? 'Укажите реквизиты вашего счета. Для самозанятых (НПД) необходим расчетный или лицевой счет в российском банке.'
                                        : 'Укажите расчетный счет ИП для перечисления безналичных выплат от платформы.'),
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

                    const Text(
                      'Банковские реквизиты',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Укажите полные реквизиты в соответствии со справкой из банка.',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade600,
                      ),
                    ),
                    const SizedBox(height: 20),

                    TextFormField(
                      controller: _bankNameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: _inputDecoration(
                        label: 'Название банка *',
                        hint: 'Например: ПАО Сбербанк',
                        icon: LucideIcons.landmark,
                      ),
                      validator: (val) => val == null || val.trim().isEmpty
                          ? 'Укажите название банка'
                          : null,
                    ),
                    const SizedBox(height: 16),

                    TextFormField(
                      controller: _bankBikController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      maxLength: 9,
                      decoration: _inputDecoration(
                        label: 'БИК банка *',
                        hint: '9 цифр',
                        icon: LucideIcons.hash,
                      ).copyWith(counterText: ''),
                      validator: (val) {
                        if (val == null || val.isEmpty) return 'Введите БИК';
                        if (val.length != 9) {
                          return 'БИК должен содержать ровно 9 цифр';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),

                    TextFormField(
                      controller: _checkingAccountController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      maxLength: 20,
                      decoration: _inputDecoration(
                        label: isOOO || !isSelfEmployed
                            ? 'Расчетный счет (р/с) *'
                            : 'Расчетный или лицевой счет *',
                        hint: '20 цифр (начинается с 408 или 407)',
                        icon: LucideIcons.wallet,
                      ).copyWith(counterText: ''),
                      validator: (val) {
                        if (val == null || val.isEmpty) {
                          return 'Введите номер счета';
                        }
                        if (val.length != 20) {
                          return 'Номер счета должен содержать ровно 20 цифр';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),

                    TextFormField(
                      controller: _correspondentAccountController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      maxLength: 20,
                      decoration: _inputDecoration(
                        label: 'Корр. счет (к/с) *',
                        hint: '20 цифр (начинается с 301)',
                        icon: LucideIcons.arrow_right_left,
                      ).copyWith(counterText: ''),
                      validator: (val) {
                        if (val == null || val.isEmpty) {
                          return 'Введите корр. счет банка';
                        }
                        if (val.length != 20) {
                          return 'Корр. счет должен содержать ровно 20 цифр';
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
                              color: Colors.red,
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
                        onPressed: _isSubmitting
                            ? null
                            : () => _submit(isApproved: isApproved),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isApproved
                              ? const Color(0xFF0F172A)
                              : Colors.green.shade600,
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
                                    : 'Завершить регистрацию',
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
                      const SizedBox(height: 16),
                      const Text(
                        'Нажимая «Завершить», вы соглашаетесь с условиями оферты и правилами платформы.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ],
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ),
    );
  }
}
