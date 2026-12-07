import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../providers/auth_provider.dart';

enum AuthMode {
  login,
  register,
  activateWorker,
  forgotPassword,
  verifyOtp,
  resetPassword,
}

enum IdentifierInputType { phone, email }

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceCanvas = Color(0xFFF1F5F9);
  static const Color _borderSubtle = Color(0xFFE2E8F0);
  static const Color _brandKlin = Color(0xFFF59E0B);
  static const Color _brandCiti = Color(0xFF22C55E);
  static const Color _accentEmerald = Color(0xFF16A34A);

  final _formKey = GlobalKey<FormState>();

  // Controllers
  final _idController = TextEditingController();
  final _passwordController = TextEditingController();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _middleNameController = TextEditingController();
  final _otpController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmNewPasswordController = TextEditingController();

  // State
  AuthMode _mode = AuthMode.login;
  IdentifierInputType _inputType = IdentifierInputType.phone;

  // Strictly 'AUTH', 'REGISTER', or 'RESET' to match backend Zod enum
  String _otpContext = 'AUTH';

  // Preserves normalized identifier, verified OTP, and in-memory password for role upgrade
  String _activeIdentifier = '';
  String _verifiedOtp = '';
  String _pendingUpgradePassword = '';
  bool _isRoleUpgradeFlow = false;

  bool _termsAccepted = false;
  bool _showTermsError = false;

  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _obscureNewPassword = true;
  bool _obscureConfirmPassword = true;
  String? _errorMessage;

  // 50-Second Resend OTP Timer
  Timer? _resendTimer;
  int _resendSecondsRemaining = 0;
  bool _isResendingOtp = false;

  @override
  void dispose() {
    _pendingUpgradePassword = '';
    _verifiedOtp = '';
    _resendTimer?.cancel();
    _idController.dispose();
    _passwordController.dispose();
    _firstNameController.dispose();
    _lastNameController.dispose();
    _middleNameController.dispose();
    _otpController.dispose();
    _newPasswordController.dispose();
    _confirmNewPasswordController.dispose();
    super.dispose();
  }

  // ==========================================
  // 50-SECOND OTP TIMER LOGIC
  // ==========================================
  void _startResendTimer([int seconds = 50]) {
    _resendTimer?.cancel();
    setState(() => _resendSecondsRemaining = seconds);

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

  void _switchMode(AuthMode newMode) {
    FocusScope.of(context).unfocus();
    _formKey.currentState?.reset();

    setState(() {
      _mode = newMode;
      _errorMessage = null;
      _showTermsError = false;
      _isLoading = false;

      if (newMode == AuthMode.verifyOtp) {
        _otpController.clear();
      } else if (newMode == AuthMode.login) {
        _newPasswordController.clear();
        _confirmNewPasswordController.clear();
        _verifiedOtp = '';
        _pendingUpgradePassword = '';
        _isRoleUpgradeFlow = false;
      } else if (newMode != AuthMode.activateWorker &&
          newMode != AuthMode.verifyOtp) {
        _pendingUpgradePassword = '';
      }
    });

    if (newMode == AuthMode.verifyOtp) {
      _startResendTimer();
    } else {
      _resendTimer?.cancel();
    }
  }

  void _handleBackNavigation() {
    if (_isLoading) return;

    if (_mode == AuthMode.verifyOtp) {
      if (_otpContext == 'REGISTER') {
        _switchMode(
          _isRoleUpgradeFlow ? AuthMode.activateWorker : AuthMode.register,
        );
      } else if (_otpContext == 'RESET') {
        _switchMode(AuthMode.forgotPassword);
      } else {
        _switchMode(AuthMode.login);
      }
      return;
    }

    if (_mode == AuthMode.resetPassword) {
      _switchMode(AuthMode.forgotPassword);
      return;
    }

    if (_mode != AuthMode.login) {
      _switchMode(AuthMode.login);
      return;
    }

    if (context.canPop()) {
      context.pop();
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() {
      _errorMessage = message;
      _isLoading = false;
    });
  }

  // ==========================================
  // VALIDATORS (Matching Backend Zod Rules)
  // ==========================================
  String? _validateIdentifier(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return _inputType == IdentifierInputType.phone
          ? 'Введите номер телефона'
          : 'Введите адрес электронной почты';
    }

    if (_inputType == IdentifierInputType.email || text.contains('@')) {
      final emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
      if (!emailRegex.hasMatch(text)) {
        return 'Введите корректный Email (например: name@mail.ru)';
      }
      return null;
    }

    final digits = text.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 10) return null;
    if (digits.length == 11 &&
        (digits.startsWith('7') || digits.startsWith('8'))) {
      return null;
    }
    return 'Введите 11 цифр номера (начинается с 7 или 8)';
  }

  String? _validatePassword(String? value, {bool strict = false}) {
    final text = value ?? '';
    if (text.isEmpty) return 'Введите пароль';
    if (text.length < 8) {
      return 'Пароль должен содержать минимум 8 символов';
    }
    if (text.length > 72) {
      return 'Пароль не должен превышать 72 символа';
    }
    if (strict && !RegExp(r'^[a-zA-Z0-9]+$').hasMatch(text)) {
      return 'Только латинские буквы и цифры';
    }
    return null;
  }

  String? _validateConfirmPassword(String? value) {
    final text = value ?? '';
    if (text.isEmpty) return 'Повторите новый пароль';
    if (text != _newPasswordController.text) {
      return 'Пароли не совпадают';
    }
    return null;
  }

  String? _validateName(String? value, String fieldLabel) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Укажите $fieldLabel';
    if (text.length < 2) return 'Минимум 2 символа';
    if (text.length > 80) return 'Максимум 80 символов';
    return null;
  }

  String? _validateOptionalMiddleName(String? value) {
    final text = value?.trim() ?? '';
    if (text.length > 80) return 'Максимум 80 символов';
    return null;
  }

  String? _validateOtp(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Введите код из сообщения';
    if (_otpContext == 'RESET' && text.length != 6) {
      return 'Код должен содержать 6 цифр';
    }
    if (text.length < 4) return 'Код должен содержать минимум 4 цифры';
    return null;
  }

  // ==========================================
  // NAVIGATION ROUTING LOGIC
  // ==========================================
  void _routeAuthenticatedUser() {
    if (!mounted) return;
    final user = ref.read(currentUserProvider);
    if (user == null) {
      _showError(
        'Не удалось загрузить профиль пользователя. Попробуйте снова.',
      );
      return;
    }

    final modStatus =
        (user['moderationStatus'] ?? user['moderation_status'] ?? 'INCOMPLETE')
            .toString()
            .toUpperCase();
    final authStatus = (user['authStatus'] ?? user['auth_status'] ?? 'PENDING')
        .toString()
        .toUpperCase();
    final requiresOnboarding =
        user['requiresOnboarding'] == true ||
        user['onboardingCompleted'] == false ||
        user['onboarding_completed'] == false;

    if (requiresOnboarding ||
        modStatus == 'INCOMPLETE' ||
        modStatus == 'PENDING' ||
        modStatus == 'REJECTED' ||
        authStatus == 'PENDING' ||
        authStatus == 'BLOCKED') {
      context.go(AppRoutes.workerResolve);
    } else {
      final from = GoRouterState.of(context).uri.queryParameters['from'];
      if (from != null &&
          from.startsWith('/') &&
          !from.startsWith('//') &&
          from != AppRoutes.login) {
        context.go(from);
      } else {
        context.go(AppRoutes.home);
      }
    }
  }

  // ==========================================
  // ACTION HANDLERS
  // ==========================================
  Future<void> _handleLogin() async {
    if (_isLoading || !(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();

    final authCtrl = ref.read(authControllerProvider);
    final normalized = authCtrl.normalizeIdentifier(_idController.text);
    final password = _passwordController.text;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _activeIdentifier = normalized;
    });

    try {
      final isAuthenticated = await authCtrl.login(normalized, password);

      if (!mounted) return;

      if (isAuthenticated) {
        TextInput.finishAutofillContext();
        setState(() => _isLoading = false);
        _routeAuthenticatedUser();
      } else {
        setState(() {
          _otpContext = 'AUTH';
          _isRoleUpgradeFlow = false;
          _isLoading = false;
        });
        _switchMode(AuthMode.verifyOtp);
      }
    } on ApiException catch (e) {
      if (!mounted) return;

      // Existing Customer tried logging into Worker app -> route into Worker activation flow
      if (e.isRoleNotEnabled) {
        setState(() {
          _activeIdentifier = normalized;
          _pendingUpgradePassword = password;
          _isRoleUpgradeFlow = true;
          _termsAccepted = false;
          _showTermsError = false;
          _isLoading = false;
          _errorMessage = null;
        });
        _switchMode(AuthMode.activateWorker);
        return;
      }

      _showError(e.message);
    } catch (_) {
      _showError('Неожиданная ошибка. Попробуйте позже.');
    }
  }

  Future<void> _handleActivateWorkerRole() async {
    if (_isLoading || !(_formKey.currentState?.validate() ?? false)) return;
    if (!_termsAccepted) {
      setState(() => _showTermsError = true);
      return;
    }

    if (_activeIdentifier.isEmpty || _pendingUpgradePassword.isEmpty) {
      _switchMode(AuthMode.register);
      _showError('Введите ваш номер телефона и пароль от аккаунта клиента.');
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final result = await ref
          .read(authControllerProvider)
          .register(
            identifier: _activeIdentifier,
            password: _pendingUpgradePassword,
            firstName: _firstNameController.text.trim(),
            lastName: _lastNameController.text.trim(),
            middleName: _middleNameController.text.trim(),
            termsAccepted: true,
          );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.message),
          backgroundColor: _accentEmerald,
          behavior: SnackBarBehavior.floating,
        ),
      );

      setState(() {
        _otpContext = 'REGISTER';
        _isRoleUpgradeFlow = result.isRoleUpgrade;
        _isLoading = false;
      });
      _switchMode(AuthMode.verifyOtp);
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError(
        'Не удалось подключить профиль исполнителя. Попробуйте позже.',
      );
    }
  }

  Future<void> _handleRegister() async {
    if (_isLoading || !(_formKey.currentState?.validate() ?? false)) return;
    if (!_termsAccepted) {
      setState(() => _showTermsError = true);
      return;
    }
    FocusScope.of(context).unfocus();

    final authCtrl = ref.read(authControllerProvider);
    final normalized = authCtrl.normalizeIdentifier(_idController.text);

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _activeIdentifier = normalized;
    });

    try {
      final result = await authCtrl.register(
        identifier: normalized,
        password: _passwordController.text,
        firstName: _firstNameController.text.trim(),
        lastName: _lastNameController.text.trim(),
        middleName: _middleNameController.text.trim(),
        termsAccepted: true,
      );

      if (!mounted) return;

      if (result.isRoleUpgrade) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.message),
            backgroundColor: _accentEmerald,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }

      setState(() {
        _otpContext = 'REGISTER';
        _isRoleUpgradeFlow = result.isRoleUpgrade;
        _isLoading = false;
      });
      _switchMode(AuthMode.verifyOtp);
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError('Ошибка при регистрации. Проверьте данные.');
    }
  }

  Future<void> _handleVerifyOtp() async {
    if (_isLoading || !(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();

    final targetId = _activeIdentifier.isNotEmpty
        ? _activeIdentifier
        : ref
              .read(authControllerProvider)
              .normalizeIdentifier(_idController.text);

    if (targetId.isEmpty) {
      _showError('Не удалось определить номер телефона или Email.');
      return;
    }

    final otpCode = _otpController.text.trim();

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(authControllerProvider)
          .verifyOtp(targetId, otpCode, _otpContext);

      if (!mounted) return;

      if (_otpContext == 'RESET') {
        _verifiedOtp = otpCode;
        setState(() => _isLoading = false);
        _switchMode(AuthMode.resetPassword);
      } else {
        _pendingUpgradePassword = '';
        TextInput.finishAutofillContext();
        setState(() => _isLoading = false);
        _routeAuthenticatedUser();
      }
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError('Неверный или просроченный код подтверждения.');
    }
  }

  Future<void> _handleResendOtp() async {
    if (_resendSecondsRemaining > 0 || _isResendingOtp) return;

    final targetId = _activeIdentifier.isNotEmpty
        ? _activeIdentifier
        : ref
              .read(authControllerProvider)
              .normalizeIdentifier(_idController.text);

    if (targetId.isEmpty) {
      _showError('Не удалось определить номер телефона или Email.');
      return;
    }

    setState(() {
      _isResendingOtp = true;
      _errorMessage = null;
    });

    try {
      final res = await ref
          .read(authControllerProvider)
          .resendOtp(identifier: targetId, contextStr: _otpContext);

      if (!mounted) return;
      _startResendTimer(res.cooldownSeconds);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor: _accentEmerald,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } on ApiException catch (e) {
      if (e.retryAfter != null && e.retryAfter! > 0) {
        _startResendTimer(e.retryAfter!);
      }
      _showError(e.message);
    } catch (_) {
      _showError('Не удалось отправить код повторно');
    } finally {
      if (mounted) {
        setState(() => _isResendingOtp = false);
      }
    }
  }

  Future<void> _handleForgotPassword() async {
    if (_isLoading || !(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();

    final authCtrl = ref.read(authControllerProvider);
    final normalized = authCtrl.normalizeIdentifier(_idController.text);

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _activeIdentifier = normalized;
    });

    try {
      await authCtrl.forgotPassword(normalized);
      if (!mounted) return;

      setState(() {
        _otpContext = 'RESET';
        _isRoleUpgradeFlow = false;
        _isLoading = false;
      });
      _switchMode(AuthMode.verifyOtp);
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError('Не удалось отправить код восстановления');
    }
  }

  Future<void> _handleResetPassword() async {
    if (_isLoading || !(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();

    final targetId = _activeIdentifier.isNotEmpty
        ? _activeIdentifier
        : ref
              .read(authControllerProvider)
              .normalizeIdentifier(_idController.text);

    final otpCode = _verifiedOtp.isNotEmpty
        ? _verifiedOtp
        : _otpController.text.trim();

    if (targetId.isEmpty || otpCode.isEmpty) {
      _showError('Сессия сброса устарела. Запросите код повторно.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(authControllerProvider)
          .resetPassword(targetId, otpCode, _newPasswordController.text);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Пароль успешно изменен. Войдите в аккаунт.'),
          backgroundColor: _accentEmerald,
          behavior: SnackBarBehavior.floating,
        ),
      );
      _passwordController.clear();
      _newPasswordController.clear();
      _confirmNewPasswordController.clear();
      _verifiedOtp = '';
      _switchMode(AuthMode.login);
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError('Не удалось сохранить новый пароль');
    }
  }

  // ==========================================
  // FORM DECORATION & HELPER WIDGETS
  // ==========================================
  InputDecoration _modernInputDecoration({
    required String label,
    String? hint,
    required IconData prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Padding(
        padding: const EdgeInsets.only(left: 14, right: 10),
        child: Icon(prefixIcon, size: 19, color: _inkSecondary),
      ),
      prefixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      labelStyle: const TextStyle(
        color: _inkSecondary,
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
      floatingLabelStyle: const TextStyle(
        color: _inkPrimary,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
      hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 14),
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
        borderSide: const BorderSide(color: _inkPrimary, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFEF4444)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.6),
      ),
    );
  }

  Widget _buildBrandWordmark() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'Klin',
                style: TextStyle(
                  color: _brandKlin,
                  fontSize: 23,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.6,
                ),
              ),
              TextSpan(
                text: 'citi',
                style: TextStyle(
                  color: _brandCiti,
                  fontSize: 23,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.6,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
          ),
          child: const Text(
            'ПАРТНЁР',
            style: TextStyle(
              color: Color(0xFFE2E8F0),
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.9,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildIdentifierTypeToggle() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _surfaceCanvas,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: _borderSubtle),
      ),
      child: Row(
        children: [
          _buildToggleTab(
            type: IdentifierInputType.phone,
            icon: LucideIcons.phone,
            label: 'Телефон',
          ),
          _buildToggleTab(
            type: IdentifierInputType.email,
            icon: LucideIcons.mail,
            label: 'Email',
          ),
        ],
      ),
    );
  }

  Widget _buildToggleTab({
    required IdentifierInputType type,
    required IconData icon,
    required String label,
  }) {
    final isSelected = _inputType == type;
    return Expanded(
      child: GestureDetector(
        onTap: _isLoading
            ? null
            : () {
                if (_inputType != type) {
                  _formKey.currentState?.reset();
                  setState(() {
                    _inputType = type;
                    _idController.clear();
                    _errorMessage = null;
                  });
                }
              },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: _inkPrimary.withValues(alpha: 0.06),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: isSelected ? _inkPrimary : _inkSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  fontSize: 13.5,
                  color: isSelected ? _inkPrimary : _inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIdentifierField({bool submitOnDone = false}) {
    final isPhone = _inputType == IdentifierInputType.phone;
    return TextFormField(
      controller: _idController,
      enabled: !_isLoading,
      keyboardType: isPhone ? TextInputType.phone : TextInputType.emailAddress,
      textInputAction: submitOnDone
          ? TextInputAction.done
          : TextInputAction.next,
      autofillHints: [
        isPhone ? AutofillHints.telephoneNumber : AutofillHints.email,
      ],
      autocorrect: false,
      onFieldSubmitted: submitOnDone ? (_) => _getSubmitAction()() : null,
      inputFormatters: isPhone
          ? [
              FilteringTextInputFormatter.allow(RegExp(r'[\d+\-() ]')),
              LengthLimitingTextInputFormatter(18),
            ]
          : null,
      decoration: _modernInputDecoration(
        label: isPhone ? 'Номер телефона' : 'Электронная почта',
        hint: isPhone ? '+7 (999) 123-45-67' : 'partner@example.com',
        prefixIcon: isPhone ? LucideIcons.phone : LucideIcons.mail,
      ),
      validator: _validateIdentifier,
    );
  }

  Widget _buildPasswordRuleHints(TextEditingController controller) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final text = value.text;
        final hasLength = text.length >= 8 && text.length <= 72;
        final hasValidChars =
            text.isNotEmpty && RegExp(r'^[a-zA-Z0-9]+$').hasMatch(text);

        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _buildRuleChip('8–72 символа', hasLength),
              _buildRuleChip('Латиница и цифры', hasValidChars),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRuleChip(String label, bool satisfied) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: satisfied ? const Color(0xFFECFDF5) : _surfaceCanvas,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: satisfied ? const Color(0xFFA7F3D0) : _borderSubtle,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            satisfied ? Icons.check_circle_rounded : Icons.circle_outlined,
            size: 13,
            color: satisfied ? _accentEmerald : _inkSecondary,
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: satisfied ? const Color(0xFF065F46) : _inkSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTermsCheckbox() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _isLoading
              ? null
              : () => setState(() {
                  _termsAccepted = !_termsAccepted;
                  if (_termsAccepted) _showTermsError = false;
                }),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: _showTermsError
                  ? const Color(0xFFFEF2F2)
                  : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _showTermsError
                    ? const Color(0xFFFCA5A5)
                    : _borderSubtle,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: Checkbox(
                    value: _termsAccepted,
                    activeColor: _inkPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(5),
                    ),
                    onChanged: _isLoading
                        ? null
                        : (val) => setState(() {
                            _termsAccepted = val ?? false;
                            if (_termsAccepted) _showTermsError = false;
                          }),
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Я принимаю Договор-оферту исполнителя и Политику обработки данных Klinciti.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF475569),
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_showTermsError)
          const Padding(
            padding: EdgeInsets.only(left: 12, top: 6),
            child: Text(
              'Необходимо принять договор-оферту исполнителя',
              style: TextStyle(
                color: Color(0xFFDC2626),
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }

  // ==========================================
  // UI BUILD
  // ==========================================
  @override
  Widget build(BuildContext context) {
    final bool canPopDirectly = _mode == AuthMode.login;
    final topInset = MediaQuery.paddingOf(context).top;

    return PopScope(
      canPop: canPopDirectly,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBackNavigation();
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: _surfaceCanvas,
          body: Stack(
            children: [
              // Atmospheric Executive Top Banner
              Container(
                height: 270 + topInset,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF070D19),
                      Color(0xFF0F172A),
                      Color(0xFF132A2E),
                    ],
                  ),
                  borderRadius: BorderRadius.vertical(
                    bottom: Radius.circular(32),
                  ),
                ),
              ),

              // Subtle ambient glow accents on banner
              Positioned(
                top: -50,
                right: -40,
                child: IgnorePointer(
                  child: Container(
                    width: 190,
                    height: 190,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _brandCiti.withValues(alpha: 0.1),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 90,
                left: -60,
                child: IgnorePointer(
                  child: Container(
                    width: 160,
                    height: 160,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _brandKlin.withValues(alpha: 0.08),
                    ),
                  ),
                ),
              ),

              // Foreground Scrollable Content
              SafeArea(
                child: Column(
                  children: [
                    // Top Bar with Back Button + Brand Wordmark
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          if (_mode != AuthMode.login)
                            IconButton(
                              onPressed: _handleBackNavigation,
                              tooltip: 'Назад',
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.white.withValues(
                                  alpha: 0.08,
                                ),
                              ),
                              icon: const Icon(
                                LucideIcons.arrow_left,
                                color: Colors.white,
                                size: 20,
                              ),
                            )
                          else if (context.canPop())
                            IconButton(
                              onPressed: () => context.pop(),
                              tooltip: 'Закрыть',
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.white.withValues(
                                  alpha: 0.08,
                                ),
                              ),
                              icon: const Icon(
                                LucideIcons.x,
                                color: Colors.white,
                                size: 20,
                              ),
                            )
                          else
                            const SizedBox(width: 44),
                          const Spacer(),
                          _buildBrandWordmark(),
                          const Spacer(),
                          const SizedBox(width: 44),
                        ],
                      ),
                    ),

                    Expanded(
                      child: SingleChildScrollView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 440),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // Hero Icon + Dynamic Title & Subtitle
                                Center(
                                  child: Container(
                                    width: 58,
                                    height: 58,
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(
                                        alpha: 0.1,
                                      ),
                                      borderRadius: BorderRadius.circular(18),
                                      border: Border.all(
                                        color: Colors.white.withValues(
                                          alpha: 0.18,
                                        ),
                                      ),
                                    ),
                                    child: Icon(
                                      _getHeaderIcon(),
                                      color: Colors.white,
                                      size: 26,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  _getAppBarTitle(),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    letterSpacing: -0.4,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Text(
                                    _getSubtitle(),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: Colors.white.withValues(
                                        alpha: 0.78,
                                      ),
                                      height: 1.4,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 22),

                                // Elevated Form Surface Card
                                Container(
                                  padding: const EdgeInsets.all(22),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                      color: _borderSubtle.withValues(
                                        alpha: 0.8,
                                      ),
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: _inkPrimary.withValues(
                                          alpha: 0.08,
                                        ),
                                        blurRadius: 28,
                                        offset: const Offset(0, 12),
                                      ),
                                    ],
                                  ),
                                  child: AutofillGroup(
                                    child: Form(
                                      key: _formKey,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          AnimatedSwitcher(
                                            duration: const Duration(
                                              milliseconds: 240,
                                            ),
                                            switchInCurve: Curves.easeOutCubic,
                                            switchOutCurve: Curves.easeInCubic,
                                            transitionBuilder:
                                                (child, animation) {
                                                  return FadeTransition(
                                                    opacity: animation,
                                                    child: SlideTransition(
                                                      position: Tween<Offset>(
                                                        begin: const Offset(
                                                          0,
                                                          0.04,
                                                        ),
                                                        end: Offset.zero,
                                                      ).animate(animation),
                                                      child: child,
                                                    ),
                                                  );
                                                },
                                            child: KeyedSubtree(
                                              key: ValueKey<AuthMode>(_mode),
                                              child: _buildFormContent(),
                                            ),
                                          ),

                                          if (_errorMessage != null) ...[
                                            const SizedBox(height: 16),
                                            Container(
                                              padding: const EdgeInsets.all(12),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFFEF2F2),
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                                border: Border.all(
                                                  color: const Color(
                                                    0xFFFECACA,
                                                  ),
                                                ),
                                              ),
                                              child: Row(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  const Padding(
                                                    padding: EdgeInsets.only(
                                                      top: 1,
                                                    ),
                                                    child: Icon(
                                                      LucideIcons.circle_alert,
                                                      color: Color(0xFFDC2626),
                                                      size: 18,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 10),
                                                  Expanded(
                                                    child: Text(
                                                      _errorMessage!,
                                                      style: const TextStyle(
                                                        color: Color(
                                                          0xFF991B1B,
                                                        ),
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                        height: 1.35,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],

                                          const SizedBox(height: 22),

                                          // Primary Submit CTA
                                          SizedBox(
                                            height: 54,
                                            child: ElevatedButton(
                                              onPressed: _isLoading
                                                  ? null
                                                  : _getSubmitAction(),
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor: _inkPrimary,
                                                foregroundColor: Colors.white,
                                                disabledBackgroundColor:
                                                    const Color(0xFF94A3B8),
                                                elevation: 0,
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(14),
                                                ),
                                              ),
                                              child: _isLoading
                                                  ? const SizedBox(
                                                      height: 22,
                                                      width: 22,
                                                      child:
                                                          CircularProgressIndicator(
                                                            strokeWidth: 2.5,
                                                            color: Colors.white,
                                                          ),
                                                    )
                                                  : Text(
                                                      _getSubmitButtonText(),
                                                      style: const TextStyle(
                                                        fontSize: 15.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        letterSpacing: 0.1,
                                                      ),
                                                    ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),

                                _buildBottomLinks(),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _getHeaderIcon() {
    switch (_mode) {
      case AuthMode.login:
        return LucideIcons.briefcase;
      case AuthMode.register:
      case AuthMode.activateWorker:
        return LucideIcons.user_plus;
      case AuthMode.verifyOtp:
        return LucideIcons.shield_check;
      case AuthMode.forgotPassword:
        return LucideIcons.key_round;
      case AuthMode.resetPassword:
        return LucideIcons.lock_keyhole;
    }
  }

  String _getAppBarTitle() {
    switch (_mode) {
      case AuthMode.login:
        return 'Вход для партнёров';
      case AuthMode.register:
        return 'Регистрация мастера';
      case AuthMode.activateWorker:
        return 'Стать исполнителем';
      case AuthMode.verifyOtp:
        return 'Подтверждение кода';
      case AuthMode.forgotPassword:
        return 'Восстановление доступа';
      case AuthMode.resetPassword:
        return 'Новый пароль';
    }
  }

  String _getSubtitle() {
    switch (_mode) {
      case AuthMode.login:
        return 'Управляйте заказами, графиком и выплатами в одном приложении';
      case AuthMode.register:
        return 'Создайте профиль мастера. Если у вас уже есть аккаунт клиента, введите его номер и пароль.';
      case AuthMode.activateWorker:
        return 'Подключите профиль исполнителя к существующему аккаунту клиента';
      case AuthMode.verifyOtp:
        final displayTarget = _activeIdentifier.isNotEmpty
            ? _activeIdentifier
            : _idController.text.trim();
        return 'Мы отправили проверочный код на $displayTarget';
      case AuthMode.forgotPassword:
        return 'Укажите телефон или Email для получения кода восстановления';
      case AuthMode.resetPassword:
        return 'Задайте новый надёжный пароль для входа в кабинет партнёра';
    }
  }

  VoidCallback _getSubmitAction() {
    switch (_mode) {
      case AuthMode.login:
        return _handleLogin;
      case AuthMode.register:
        return _handleRegister;
      case AuthMode.activateWorker:
        return _handleActivateWorkerRole;
      case AuthMode.verifyOtp:
        return _handleVerifyOtp;
      case AuthMode.forgotPassword:
        return _handleForgotPassword;
      case AuthMode.resetPassword:
        return _handleResetPassword;
    }
  }

  String _getSubmitButtonText() {
    switch (_mode) {
      case AuthMode.login:
        return 'Войти в кабинет';
      case AuthMode.register:
        return 'Создать аккаунт';
      case AuthMode.activateWorker:
        return 'Подключить и получить код';
      case AuthMode.verifyOtp:
        return 'Подтвердить код';
      case AuthMode.forgotPassword:
        return 'Получить код';
      case AuthMode.resetPassword:
        return 'Сохранить пароль';
    }
  }

  Widget _buildFormContent() {
    switch (_mode) {
      case AuthMode.login:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildIdentifierTypeToggle(),
            _buildIdentifierField(),
            const SizedBox(height: 14),
            TextFormField(
              controller: _passwordController,
              enabled: !_isLoading,
              obscureText: _obscurePassword,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.password],
              onFieldSubmitted: (_) => _handleLogin(),
              decoration: _modernInputDecoration(
                label: 'Пароль',
                hint: 'Введите ваш пароль',
                prefixIcon: LucideIcons.lock,
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePassword ? LucideIcons.eye_off : LucideIcons.eye,
                    size: 18,
                    color: _inkSecondary,
                  ),
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
              validator: (v) => _validatePassword(v, strict: true),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _isLoading
                    ? null
                    : () => _switchMode(AuthMode.forgotPassword),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 6,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Забыли пароль?',
                  style: TextStyle(
                    fontSize: 13,
                    color: _inkSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        );

      case AuthMode.register:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildIdentifierTypeToggle(),
            TextFormField(
              controller: _firstNameController,
              enabled: !_isLoading,
              keyboardType: TextInputType.name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.givenName],
              decoration: _modernInputDecoration(
                label: 'Имя *',
                hint: 'Иван',
                prefixIcon: LucideIcons.user,
              ),
              validator: (v) => _validateName(v, 'имя'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _lastNameController,
              enabled: !_isLoading,
              keyboardType: TextInputType.name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.familyName],
              decoration: _modernInputDecoration(
                label: 'Фамилия *',
                hint: 'Иванов',
                prefixIcon: LucideIcons.user_check,
              ),
              validator: (v) => _validateName(v, 'фамилию'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _middleNameController,
              enabled: !_isLoading,
              keyboardType: TextInputType.name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.middleName],
              decoration: _modernInputDecoration(
                label: 'Отчество (необязательно)',
                hint: 'Иванович',
                prefixIcon: LucideIcons.badge_info,
              ),
              validator: _validateOptionalMiddleName,
            ),
            const SizedBox(height: 12),
            _buildIdentifierField(),
            const SizedBox(height: 12),
            TextFormField(
              controller: _passwordController,
              enabled: !_isLoading,
              obscureText: _obscurePassword,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.newPassword],
              onFieldSubmitted: (_) => _handleRegister(),
              decoration: _modernInputDecoration(
                label: 'Пароль *',
                hint: '••••••••',
                prefixIcon: LucideIcons.lock,
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePassword ? LucideIcons.eye_off : LucideIcons.eye,
                    size: 18,
                    color: _inkSecondary,
                  ),
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
              validator: (v) => _validatePassword(v, strict: true),
            ),
            _buildPasswordRuleHints(_passwordController),
            const SizedBox(height: 16),
            _buildTermsCheckbox(),
          ],
        );

      case AuthMode.activateWorker:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F9FF),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFBAE6FD)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Icon(
                      LucideIcons.badge_info,
                      size: 18,
                      color: Color(0xFF0284C7),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Аккаунт $_activeIdentifier уже используется в приложении клиента. '
                      'Ваш логин и пароль сохранятся — после подтверждения кода откроется анкета исполнителя.',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF0C4A6E),
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _firstNameController,
              enabled: !_isLoading,
              keyboardType: TextInputType.name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.givenName],
              decoration: _modernInputDecoration(
                label: 'Имя *',
                hint: 'Иван',
                prefixIcon: LucideIcons.user,
              ),
              validator: (v) => _validateName(v, 'имя'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _lastNameController,
              enabled: !_isLoading,
              keyboardType: TextInputType.name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.familyName],
              decoration: _modernInputDecoration(
                label: 'Фамилия *',
                hint: 'Иванов',
                prefixIcon: LucideIcons.user_check,
              ),
              validator: (v) => _validateName(v, 'фамилию'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _middleNameController,
              enabled: !_isLoading,
              keyboardType: TextInputType.name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.middleName],
              decoration: _modernInputDecoration(
                label: 'Отчество (необязательно)',
                hint: 'Иванович',
                prefixIcon: LucideIcons.badge_info,
              ),
              validator: _validateOptionalMiddleName,
            ),
            const SizedBox(height: 16),
            _buildTermsCheckbox(),
          ],
        );

      case AuthMode.verifyOtp:
        final displayTarget = _activeIdentifier.isNotEmpty
            ? _activeIdentifier
            : _idController.text.trim();
        return Column(
          children: [
            if (displayTarget.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: _surfaceCanvas,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _borderSubtle),
                ),
                child: Text(
                  displayTarget,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _inkPrimary,
                  ),
                ),
              ),
            TextFormField(
              controller: _otpController,
              enabled: !_isLoading,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.oneTimeCode],
              maxLength: 6,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: 10,
                color: _inkPrimary,
              ),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onFieldSubmitted: (_) => _handleVerifyOtp(),
              decoration: _modernInputDecoration(
                label: 'Код подтверждения',
                hint: '••••••',
                prefixIcon: LucideIcons.key_round,
              ).copyWith(counterText: ''),
              validator: _validateOtp,
            ),
            const SizedBox(height: 16),
            if (_resendSecondsRemaining > 0)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: _surfaceCanvas,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      LucideIcons.clock,
                      size: 14,
                      color: _inkSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Повторная отправка через $_resendSecondsRemaining сек.',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: _inkSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              )
            else
              TextButton.icon(
                onPressed: _isResendingOtp ? null : _handleResendOtp,
                icon: _isResendingOtp
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(LucideIcons.refresh_cw, size: 15),
                label: const Text(
                  'Отправить код повторно',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: _isLoading ? null : _handleBackNavigation,
              child: const Text(
                'Изменить номер или Email',
                style: TextStyle(fontSize: 13, color: _inkSecondary),
              ),
            ),
          ],
        );

      case AuthMode.forgotPassword:
        return Column(
          children: [
            _buildIdentifierTypeToggle(),
            _buildIdentifierField(submitOnDone: true),
          ],
        );

      case AuthMode.resetPassword:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: _newPasswordController,
              enabled: !_isLoading,
              obscureText: _obscureNewPassword,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.newPassword],
              decoration: _modernInputDecoration(
                label: 'Новый пароль',
                hint: 'Минимум 8 символов (A-Z, 0-9)',
                prefixIcon: LucideIcons.lock_keyhole,
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureNewPassword ? LucideIcons.eye_off : LucideIcons.eye,
                    size: 18,
                    color: _inkSecondary,
                  ),
                  onPressed: () => setState(
                    () => _obscureNewPassword = !_obscureNewPassword,
                  ),
                ),
              ),
              validator: (v) => _validatePassword(v, strict: true),
            ),
            _buildPasswordRuleHints(_newPasswordController),
            const SizedBox(height: 14),
            TextFormField(
              controller: _confirmNewPasswordController,
              enabled: !_isLoading,
              obscureText: _obscureConfirmPassword,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _handleResetPassword(),
              decoration: _modernInputDecoration(
                label: 'Повторите новый пароль',
                hint: '••••••••',
                prefixIcon: LucideIcons.lock_keyhole,
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureConfirmPassword
                        ? LucideIcons.eye_off
                        : LucideIcons.eye,
                    size: 18,
                    color: _inkSecondary,
                  ),
                  onPressed: () => setState(
                    () => _obscureConfirmPassword = !_obscureConfirmPassword,
                  ),
                ),
              ),
              validator: _validateConfirmPassword,
            ),
          ],
        );
    }
  }

  Widget _buildBottomLinks() {
    if (_mode == AuthMode.login) {
      return Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(child: Divider(color: _borderSubtle)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    'Ещё нет профиля мастера?',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Colors.blueGrey.shade600,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const Expanded(child: Divider(color: _borderSubtle)),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _isLoading
                  ? null
                  : () => _switchMode(AuthMode.register),
              icon: const Icon(LucideIcons.user_plus, size: 18),
              label: const Text(
                'Стать партнёром',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              style: OutlinedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: _inkPrimary,
                side: const BorderSide(color: Color(0xFFCBD5E1)),
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ],
        ),
      );
    } else if (_mode == AuthMode.register || _mode == AuthMode.activateWorker) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Center(
          child: TextButton(
            onPressed: _isLoading ? null : () => _switchMode(AuthMode.login),
            child: const Text(
              'Уже есть аккаунт? Войти',
              style: TextStyle(
                color: _inkPrimary,
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
            ),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}
