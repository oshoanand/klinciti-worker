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

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceSubtle = Color(0xFFF8FAFC);
  static const Color _surfaceMuted = Color(0xFFF1F5F9);
  static const Color _borderSubtle = Color(0xFFE2E8F0);
  static const Color _borderStrong = Color(0xFFCBD5E1);
  static const Color _brandKlin = Color(0xFFF59E0B);
  static const Color _brandCiti = Color(0xFF16A34A);
  static const Color _accentEmerald = Color(0xFF16A34A);
  static const Color _dangerRed = Color(0xFFDC2626);

  static final RegExp _ruPhoneDigitsRegex = RegExp(r'^[78]\d{10}$');
  static final RegExp _allowedPhoneCharsRegex = RegExp(r'^[\d+\-()\s]+$');
  static final RegExp _emailLocalRegex = RegExp(
    r"^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+$",
  );
  static final RegExp _emailDomainRegex = RegExp(
    r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$',
  );
  static final RegExp _emailTldRegex = RegExp(r'^[a-zA-Z]{2,}$');

  final _formKey = GlobalKey<FormState>();

  // Controllers & Focus
  final _idController = TextEditingController();
  final _passwordController = TextEditingController();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _middleNameController = TextEditingController();
  final _otpController = TextEditingController();
  final _otpFocusNode = FocusNode();
  final _newPasswordController = TextEditingController();
  final _confirmNewPasswordController = TextEditingController();

  // State
  AuthMode _mode = AuthMode.login;

  // Strictly 'AUTH', 'REGISTER', or 'RESET' to match backend Zod enum
  String _otpContext = 'AUTH';

  // Preserves normalized identifier, verified OTP, and in-memory password for role upgrade
  String _activeIdentifier = '';
  String _verifiedOtp = '';
  String _lastAutoSubmittedOtp = '';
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
  void initState() {
    super.initState();
    _otpFocusNode.addListener(_onOtpFocusChanged);
  }

  void _onOtpFocusChanged() {
    if (mounted && _mode == AuthMode.verifyOtp) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _pendingUpgradePassword = '';
    _verifiedOtp = '';
    _lastAutoSubmittedOtp = '';
    _resendTimer?.cancel();
    _otpFocusNode.removeListener(_onOtpFocusChanged);
    _otpFocusNode.dispose();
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

      if (newMode == AuthMode.register) {
        // Clear any email previously typed on Login before showing phone-only Register
        final currentInput = _idController.text.trim();
        if (currentInput.isNotEmpty &&
            !_allowedPhoneCharsRegex.hasMatch(currentInput)) {
          _idController.clear();
        }
      } else if (newMode == AuthMode.verifyOtp) {
        _otpController.clear();
        _lastAutoSubmittedOtp = '';
      } else if (newMode == AuthMode.login) {
        _newPasswordController.clear();
        _confirmNewPasswordController.clear();
        _verifiedOtp = '';
        _lastAutoSubmittedOtp = '';
        _pendingUpgradePassword = '';
        _isRoleUpgradeFlow = false;
      } else if (newMode != AuthMode.activateWorker &&
          newMode != AuthMode.verifyOtp) {
        _pendingUpgradePassword = '';
      }
    });

    if (newMode == AuthMode.verifyOtp) {
      _startResendTimer();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _mode == AuthMode.verifyOtp) {
          _otpFocusNode.requestFocus();
        }
      });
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
  // VALIDATORS (Strict Russian Mobile & Email)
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

  /// Validates a Russian mobile number strictly: starts with 7 or 8 followed by exact 10 digits.
  String? _validateRussianPhone(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return 'Введите номер телефона';
    }
    if (!_allowedPhoneCharsRegex.hasMatch(text)) {
      return 'Введите корректный номер телефона';
    }
    final digits = text.replaceAll(RegExp(r'\D'), '');
    if (!_ruPhoneDigitsRegex.hasMatch(digits)) {
      return 'Номер должен начинаться с 7 или 8 и содержать 11 цифр';
    }
    return null;
  }

  /// Validates either a Russian mobile number (7/8 + 10 digits) or an Email address.
  String? _validatePhoneOrEmail(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return 'Введите номер телефона или Электронная почта';
    }

    final bool looksLikeEmail =
        text.contains('@') || RegExp(r'[a-zA-Zа-яА-ЯёЁ]').hasMatch(text);

    if (looksLikeEmail) {
      if (!_isValidEmail(text)) {
        return 'Введите корректный Электронная почта (например: name@mail.ru)';
      }
      return null;
    }

    if (!_allowedPhoneCharsRegex.hasMatch(text)) {
      return 'Введите корректный номер телефона или Электронная почта';
    }

    final digits = text.replaceAll(RegExp(r'\D'), '');
    if (!_ruPhoneDigitsRegex.hasMatch(digits)) {
      return 'Номер должен начинаться с 7 или 8 и содержать 11 цифр';
    }
    return null;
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
    if (text.isEmpty) return 'Введите 6-значный код из сообщения';
    if (text.length != 6) return 'Введите все 6 цифр кода';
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
      _showError('Не удалось определить номер телефона или Электронная почта.');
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
      _showError('Не удалось определить номер телефона или Электронная почта.');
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
      _otpController.clear();
      _lastAutoSubmittedOtp = '';
      _startResendTimer(res.cooldownSeconds);
      _otpFocusNode.requestFocus();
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
  InputDecoration _flatInputDecoration({
    required String label,
    String? hint,
    String? helperText,
    required IconData prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helperText,
      helperMaxLines: 2,
      errorMaxLines: 2,
      prefixIcon: Padding(
        padding: const EdgeInsets.only(left: 14, right: 10),
        child: Icon(prefixIcon, size: 18, color: _inkSecondary),
      ),
      prefixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: _surfaceSubtle,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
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
      hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
      helperStyle: const TextStyle(color: _inkSecondary, fontSize: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _borderSubtle),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _inkPrimary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFEF4444)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.5),
      ),
    );
  }

  Widget _buildMinimalBackground() {
    return Stack(
      children: [
        // Clean alabaster-to-cool-slate canvas
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xFFFFFFFF),
                  Color(0xFFF8FAFC),
                  Color(0xFFF3F6FA),
                ],
                stops: [0.0, 0.55, 1.0],
              ),
            ),
          ),
        ),
        // Subtle feathered emerald light wash (top-right)
        Positioned(
          top: -130,
          right: -90,
          child: IgnorePointer(
            child: Container(
              width: 340,
              height: 340,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    _brandCiti.withValues(alpha: 0.08),
                    _brandCiti.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ),
        ),
        // Subtle feathered amber light wash (top-left)
        Positioned(
          top: -90,
          left: -120,
          child: IgnorePointer(
            child: Container(
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    _brandKlin.withValues(alpha: 0.07),
                    _brandKlin.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTopNavButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: _borderSubtle),
        ),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, color: _inkPrimary, size: 19),
          ),
        ),
      ),
    );
  }

  /// Unified Phone-or-Email input for Login and Forgot Password (no manual switcher).
  Widget _buildUnifiedIdentifierField({bool submitOnDone = false}) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _idController,
      builder: (context, value, _) {
        final text = value.text.trim();
        final isEmailInput =
            text.contains('@') || RegExp(r'[a-zA-Zа-яА-ЯёЁ]').hasMatch(text);

        return TextFormField(
          controller: _idController,
          enabled: !_isLoading,
          keyboardType: TextInputType.emailAddress,
          textInputAction: submitOnDone
              ? TextInputAction.done
              : TextInputAction.next,
          autofillHints: const [
            AutofillHints.username,
            AutofillHints.email,
            AutofillHints.telephoneNumber,
          ],
          autocorrect: false,
          onFieldSubmitted: submitOnDone ? (_) => _getSubmitAction()() : null,
          decoration: _flatInputDecoration(
            label: 'Телефон или Электронная почта',
            hint: '70000000000 или partner@mail.ru',
            prefixIcon: isEmailInput ? LucideIcons.mail : LucideIcons.phone,
          ),
          validator: _validatePhoneOrEmail,
        );
      },
    );
  }

  /// Phone-only input for Registration (email can be added later in ProfileEditScreen).
  Widget _buildRegisterPhoneField() {
    return TextFormField(
      controller: _idController,
      enabled: !_isLoading,
      keyboardType: TextInputType.phone,
      textInputAction: TextInputAction.next,
      autofillHints: const [AutofillHints.telephoneNumber],
      autocorrect: false,
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[\d+\-() ]')),
        LengthLimitingTextInputFormatter(18),
      ],
      decoration: _flatInputDecoration(
        label: 'Номер телефона *',
        hint: '70000000000',
        helperText: 'Начинается с 7 или 8 (11 цифр).',
        prefixIcon: LucideIcons.phone,
      ),
      validator: _validateRussianPhone,
    );
  }

  /// Six individual flat OTP boxes backed by a single focusable input so SMS autofill,
  /// clipboard paste, and backspace work reliably on every keyboard, with automatic
  /// verification as soon as the 6th digit is entered.
  Widget _buildSixDigitOtpBoxes() {
    return FormField<String>(
      initialValue: _otpController.text,
      validator: (_) => _validateOtp(_otpController.text),
      builder: (fieldState) {
        return ValueListenableBuilder<TextEditingValue>(
          valueListenable: _otpController,
          builder: (context, value, _) {
            final code = value.text;
            final bool hasError = fieldState.hasError || _errorMessage != null;
            final bool isFocused = _otpFocusNode.hasFocus;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Row(
                      children: List.generate(6, (index) {
                        final bool isFilled = index < code.length;
                        final bool isActive =
                            isFocused &&
                            !_isLoading &&
                            (index == code.length ||
                                (code.length == 6 && index == 5));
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
                                        color: hasError
                                            ? _dangerRed
                                            : _inkPrimary,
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

                    // Transparent overlay TextField preserves native tap-to-focus,
                    // long-press paste, Android/iOS SMS autofill, and backspace handling.
                    Positioned.fill(
                      child: Opacity(
                        opacity: 0.0,
                        child: TextField(
                          controller: _otpController,
                          focusNode: _otpFocusNode,
                          enabled: !_isLoading,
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
                            // Keep cursor at end so typing/backspace flows sequentially
                            final len = _otpController.text.length;
                            _otpController.selection = TextSelection.collapsed(
                              offset: len,
                            );
                          },
                          onChanged: (raw) {
                            fieldState.didChange(raw);

                            if (_errorMessage != null) {
                              setState(() => _errorMessage = null);
                            }

                            if (raw.length < 6) {
                              _lastAutoSubmittedOtp = '';
                              return;
                            }

                            // Automatically verify when the 6th box is filled
                            if (raw.length == 6 &&
                                !_isLoading &&
                                raw != _lastAutoSubmittedOtp) {
                              _lastAutoSubmittedOtp = raw;
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted &&
                                    !_isLoading &&
                                    _mode == AuthMode.verifyOtp &&
                                    _otpController.text.trim().length == 6) {
                                  _handleVerifyOtp();
                                }
                              });
                            }
                          },
                          onSubmitted: (_) {
                            if (_otpController.text.trim().length == 6) {
                              _handleVerifyOtp();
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
                ),

                if (fieldState.hasError && fieldState.errorText != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      fieldState.errorText!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: _dangerRed,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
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
        color: satisfied ? const Color(0xFFECFDF5) : _surfaceSubtle,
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
              color: _showTermsError ? const Color(0xFFFEF2F2) : _surfaceSubtle,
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
                color: _dangerRed,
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

    return PopScope(
      canPop: canPopDirectly,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBackNavigation();
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark.copyWith(
          statusBarColor: Colors.transparent,
        ),
        child: Scaffold(
          backgroundColor: const Color(0xFFF8FAFC),
          body: Stack(
            children: [
              // Clean minimal luminous backdrop
              _buildMinimalBackground(),

              // Foreground Content
              SafeArea(
                child: Column(
                  children: [
                    // Back / Close action bar
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                      child: Row(
                        children: [
                          if (_mode != AuthMode.login)
                            _buildTopNavButton(
                              icon: LucideIcons.arrow_left,
                              tooltip: 'Назад',
                              onPressed: _handleBackNavigation,
                            )
                          else if (context.canPop())
                            _buildTopNavButton(
                              icon: LucideIcons.x,
                              tooltip: 'Закрыть',
                              onPressed: () => context.pop(),
                            )
                          else
                            const SizedBox(height: 40),
                        ],
                      ),
                    ),

                    Expanded(
                      child: SingleChildScrollView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 440),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  _getAppBarTitle(),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w800,
                                    color: _inkPrimary,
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
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      color: _inkSecondary,
                                      height: 1.45,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 22),

                                // Flat borderless form container
                                Container(
                                  padding: const EdgeInsets.all(20),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(20),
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
                                              milliseconds: 220,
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
                                                          0.03,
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
                                                      color: _dangerRed,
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

                                          const SizedBox(height: 20),

                                          // Flat Primary Submit CTA
                                          SizedBox(
                                            height: 52,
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
                                                shadowColor: Colors.transparent,
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                              ),
                                              child: _isLoading
                                                  ? const SizedBox(
                                                      height: 20,
                                                      width: 20,
                                                      child:
                                                          CircularProgressIndicator(
                                                            strokeWidth: 2.2,
                                                            color: Colors.white,
                                                          ),
                                                    )
                                                  : Text(
                                                      _getSubmitButtonText(),
                                                      style: const TextStyle(
                                                        fontSize: 15,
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
        return 'Войдите по номеру телефона или Электронная почта, чтобы управлять заказами и выплатами';
      case AuthMode.register:
        return 'Создайте профиль мастера по номеру телефона или Электронная почта.';
      case AuthMode.activateWorker:
        return 'Подключите профиль исполнителя к существующему аккаунту клиента';
      case AuthMode.verifyOtp:
        final displayTarget = _activeIdentifier.isNotEmpty
            ? _activeIdentifier
            : _idController.text.trim();
        return 'Мы отправили 6-значный код на $displayTarget';
      case AuthMode.forgotPassword:
        return 'Укажите номер телефона или Электронная почта для получения кода восстановления';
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
            _buildUnifiedIdentifierField(),
            const SizedBox(height: 14),
            TextFormField(
              controller: _passwordController,
              enabled: !_isLoading,
              obscureText: _obscurePassword,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.password],
              onFieldSubmitted: (_) => _handleLogin(),
              decoration: _flatInputDecoration(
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
            const SizedBox(height: 6),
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
            TextFormField(
              controller: _firstNameController,
              enabled: !_isLoading,
              keyboardType: TextInputType.name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.givenName],
              decoration: _flatInputDecoration(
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
              decoration: _flatInputDecoration(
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
              decoration: _flatInputDecoration(
                label: 'Отчество (необязательно)',
                hint: 'Иванович',
                prefixIcon: LucideIcons.badge_info,
              ),
              validator: _validateOptionalMiddleName,
            ),
            const SizedBox(height: 12),
            _buildRegisterPhoneField(),
            const SizedBox(height: 12),
            TextFormField(
              controller: _passwordController,
              enabled: !_isLoading,
              obscureText: _obscurePassword,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.newPassword],
              onFieldSubmitted: (_) => _handleRegister(),
              decoration: _flatInputDecoration(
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
                borderRadius: BorderRadius.circular(12),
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
              decoration: _flatInputDecoration(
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
              decoration: _flatInputDecoration(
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
              decoration: _flatInputDecoration(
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
                margin: const EdgeInsets.only(bottom: 18),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: _surfaceMuted,
                  borderRadius: BorderRadius.circular(20),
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
            _buildSixDigitOtpBoxes(),
            const SizedBox(height: 18),
            if (_resendSecondsRemaining > 0)
              Container(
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
                    const Icon(LucideIcons.clock, size: 14, color: _dangerRed),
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
              child: Text(
                _otpContext == 'REGISTER'
                    ? 'Изменить номер телефона'
                    : 'Изменить телефон или Электронная почта',
                style: const TextStyle(fontSize: 13, color: _inkSecondary),
              ),
            ),
          ],
        );

      case AuthMode.forgotPassword:
        return _buildUnifiedIdentifierField(submitOnDone: true);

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
              decoration: _flatInputDecoration(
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
              decoration: _flatInputDecoration(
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
        padding: const EdgeInsets.only(top: 20),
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
              icon: const Icon(LucideIcons.user_plus, size: 17),
              label: const Text(
                'Стать партнёром',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              style: OutlinedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: _inkPrimary,
                elevation: 0,
                shadowColor: Colors.transparent,
                side: const BorderSide(color: _borderStrong),
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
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
