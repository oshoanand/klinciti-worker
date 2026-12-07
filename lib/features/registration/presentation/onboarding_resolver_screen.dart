import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/registration_provider.dart';

class OnboardingResolverScreen extends ConsumerStatefulWidget {
  const OnboardingResolverScreen({super.key});

  @override
  ConsumerState<OnboardingResolverScreen> createState() =>
      _OnboardingResolverScreenState();
}

class _OnboardingResolverScreenState
    extends ConsumerState<OnboardingResolverScreen> {
  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceCanvas = Color(0xFFF8FAFC);

  bool _isLoading = false;
  bool _isLoggingOut = false;
  bool _hasError = false;
  bool _isBlocked = false;
  String? _errorText;
  String? _blockReason;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _resolveStatus();
    });
  }

  String _currentUserId() {
    final user = ref.read(currentUserProvider);
    return (user?['id'] ?? user?['user_id'] ?? user?['userId'] ?? '')
        .toString()
        .trim();
  }

  String _currentStoredAuthStatus() {
    final user = ref.read(currentUserProvider);
    return (user?['authStatus'] ?? user?['auth_status'] ?? '')
        .toString()
        .trim()
        .toUpperCase();
  }

  bool _isBlockedError(ApiException e) {
    final code = (e.code ?? '').trim().toUpperCase();
    final msg = e.message.toLowerCase();
    return e.statusCode == 403 &&
        (code.contains('BLOCK') ||
            code.contains('SUSPEND') ||
            msg.contains('заблокир') ||
            msg.contains('огранич'));
  }

  Future<void> _resolveStatus() async {
    if (!mounted || _isLoading || _isLoggingOut) return;

    final expectedUserId = _currentUserId();
    if (!ref.read(isAuthenticatedProvider) || expectedUserId.isEmpty) {
      context.go(AppRoutes.login);
      return;
    }

    setState(() {
      _isLoading = true;
      _hasError = false;
      _isBlocked = false;
      _errorText = null;
      _blockReason = null;
    });

    try {
      final rawStatus = await ref.read(registrationApiProvider).checkStatus();
      if (!mounted) return;

      // Abort if user logged out or switched accounts while request was in flight
      if (!ref.read(isAuthenticatedProvider) ||
          _currentUserId() != expectedUserId) {
        return;
      }

      final Map<String, dynamic> status = rawStatus['data'] is Map
          ? Map<String, dynamic>.from(rawStatus['data'] as Map)
          : Map<String, dynamic>.from(rawStatus);

      final modStatus =
          (status['moderationStatus'] ?? status['moderation_status'])
              ?.toString()
              .trim()
              .toUpperCase();

      final apiAuthStatus = (status['authStatus'] ?? status['auth_status'])
          ?.toString()
          .trim()
          .toUpperCase();
      final storedAuthStatus = _currentStoredAuthStatus();

      // Never overwrite a BLOCKED account back to ACTIVE when moderationStatus is APPROVED
      final String resolvedAuthStatus =
          (apiAuthStatus != null && apiAuthStatus.isNotEmpty)
          ? apiAuthStatus
          : (storedAuthStatus == 'BLOCKED'
                ? 'BLOCKED'
                : (modStatus == 'APPROVED'
                      ? 'ACTIVE'
                      : (storedAuthStatus.isNotEmpty
                            ? storedAuthStatus
                            : 'PENDING')));

      final rejectionReason =
          (status['rejectionReason'] ?? status['rejection_reason'])
              ?.toString()
              .trim();
      final blockReason =
          (status['blockReason'] ??
                  status['block_reason'] ??
                  status['statusReason'] ??
                  status['reason'])
              ?.toString()
              .trim();

      final rawCompleted =
          status['onboardingCompleted'] ?? status['onboarding_completed'];
      final bool onboardingCompleted = rawCompleted is bool
          ? rawCompleted
          : (modStatus == 'APPROVED' ||
                modStatus == 'PENDING' ||
                modStatus == 'REJECTED');

      final int currentStep =
          int.tryParse(
            (status['currentStep'] ?? status['onboardingStep'] ?? 2).toString(),
          ) ??
          2;

      await ref.read(authControllerProvider).updateCurrentUser({
        if (modStatus != null && modStatus.isNotEmpty) ...{
          'moderationStatus': modStatus,
          'moderation_status': modStatus,
        },
        'onboardingCompleted': onboardingCompleted,
        'onboarding_completed': onboardingCompleted,
        'requiresOnboarding': !onboardingCompleted && modStatus != 'APPROVED',
        'onboardingStep': currentStep,
        'auth_status': resolvedAuthStatus,
        'authStatus': resolvedAuthStatus,
        'rejectionReason': rejectionReason,
      });

      if (!mounted) return;

      // 1. Account blocked by admin takes priority over moderation status
      if (resolvedAuthStatus == 'BLOCKED') {
        setState(() {
          _isBlocked = true;
          _blockReason = (blockReason != null && blockReason.isNotEmpty)
              ? blockReason
              : null;
        });
        return;
      }

      // 2. Approved & active worker -> enter main app
      if (modStatus == 'APPROVED' && resolvedAuthStatus == 'ACTIVE') {
        context.go(AppRoutes.home);
        return;
      }

      // 3. Rejected KYC / moderation
      if (modStatus == 'REJECTED') {
        context.go(AppRoutes.workerRejected, extra: rejectionReason);
        return;
      }

      // 4. Waiting for admin moderation (or approved profile still marked PENDING)
      if (modStatus == 'PENDING' ||
          (modStatus == 'APPROVED' && resolvedAuthStatus == 'PENDING')) {
        context.go(AppRoutes.workerPendingReview);
        return;
      }

      // 5. Completed onboarding with unknown moderation state -> stay safely on pending review
      if (onboardingCompleted && modStatus != 'INCOMPLETE') {
        context.go(AppRoutes.workerPendingReview);
        return;
      }

      // 6. Resume exact onboarding step
      if (currentStep <= 2) {
        context.go(AppRoutes.workerStep2);
      } else if (currentStep == 3) {
        context.go(AppRoutes.workerStep3);
      } else if (currentStep == 4) {
        context.go(AppRoutes.workerStep4);
      } else {
        context.go(AppRoutes.workerPendingReview);
      }
    } on ApiException catch (e) {
      if (!mounted) return;

      if (_isBlockedError(e) || _currentStoredAuthStatus() == 'BLOCKED') {
        await ref.read(authControllerProvider).updateCurrentUser({
          'auth_status': 'BLOCKED',
          'authStatus': 'BLOCKED',
        });
        if (!mounted) return;
        setState(() {
          _isBlocked = true;
          _blockReason = e.message;
        });
        return;
      }

      setState(() {
        _hasError = true;
        _errorText = e.message.isNotEmpty
            ? e.message
            : 'Не удалось загрузить статус анкеты. Проверьте соединение.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hasError = true;
        _errorText =
            'Не удалось загрузить статус анкеты. Проверьте соединение.';
      });
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _handleLogout() async {
    if (_isLoggingOut) return;
    setState(() => _isLoggingOut = true);
    try {
      await ref.read(authControllerProvider).logout(context);
    } finally {
      if (mounted) {
        setState(() => _isLoggingOut = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _surfaceCanvas,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: _isBlocked
                  ? _buildBlockedState()
                  : _hasError
                  ? _buildErrorState()
                  : _buildLoadingState(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingState() {
    return const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircularProgressIndicator(color: _inkPrimary),
        SizedBox(height: 16),
        Text(
          'Проверяем статус профиля...',
          style: TextStyle(color: _inkSecondary, fontSize: 14.5),
        ),
      ],
    );
  }

  Widget _buildBlockedState() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Icon(
                LucideIcons.ban,
                size: 30,
                color: Color(0xFFDC2626),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Доступ к аккаунту ограничен',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: _inkPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _blockReason ?? 'Ваш профиль исполнителя временно заблокирован администратором. Свяжитесь со службой поддержки для уточнения деталей.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              color: _inkSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 22),
          ElevatedButton.icon(
            onPressed: _isLoggingOut
                ? null
                : () => context.push(AppRoutes.support),
            style: ElevatedButton.styleFrom(
              backgroundColor: _inkPrimary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(LucideIcons.message_circle, size: 18),
            label: const Text(
              'Написать в поддержку',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: (_isLoading || _isLoggingOut) ? null : _resolveStatus,
            style: OutlinedButton.styleFrom(
              foregroundColor: _inkPrimary,
              side: const BorderSide(color: Color(0xFFCBD5E1)),
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(LucideIcons.refresh_cw, size: 16),
            label: const Text('Проверить статус'),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: _isLoggingOut ? null : _handleLogout,
            child: _isLoggingOut
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text(
                    'Выйти из аккаунта',
                    style: TextStyle(
                      color: Color(0xFFDC2626),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(LucideIcons.wifi_off, size: 46, color: Color(0xFFDC2626)),
          const SizedBox(height: 16),
          Text(
            _errorText ?? 'Ошибка подключения',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              color: _inkPrimary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: (_isLoading || _isLoggingOut) ? null : _resolveStatus,
            style: ElevatedButton.styleFrom(
              backgroundColor: _inkPrimary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(LucideIcons.refresh_cw, size: 16),
            label: const Text(
              'Повторить',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _isLoggingOut
                ? null
                : () => context.push(AppRoutes.support),
            child: const Text(
              'Написать в поддержку',
              style: TextStyle(color: _inkPrimary, fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(
            onPressed: _isLoggingOut ? null : _handleLogout,
            child: _isLoggingOut
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text(
                    'Выйти из аккаунта',
                    style: TextStyle(
                      color: Color(0xFFDC2626),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
