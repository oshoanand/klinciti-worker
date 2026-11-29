import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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
  bool _isLoading = false;
  bool _hasError = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _resolveStatus();
    });
  }

  Future<void> _resolveStatus() async {
    if (!mounted || _isLoading) return;
    setState(() {
      _isLoading = true;
      _hasError = false;
      _errorText = null;
    });

    try {
      final status = await ref.read(registrationApiProvider).checkStatus();
      if (!mounted) return;

      final modStatus =
          (status['moderationStatus'] ?? status['moderation_status'])
              ?.toString()
              .trim()
              .toUpperCase();
      final rejectionReason =
          (status['rejectionReason'] ?? status['rejection_reason'])?.toString();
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
        if (modStatus == 'APPROVED') ...{
          'auth_status': 'ACTIVE',
          'authStatus': 'ACTIVE',
        },
        'rejectionReason': rejectionReason,
      });

      if (!mounted) return;

      if (modStatus == 'APPROVED') {
        context.go(AppRoutes.home);
        return;
      }

      if (modStatus == 'REJECTED') {
        context.go(AppRoutes.workerRejected, extra: rejectionReason);
        return;
      }

      if (modStatus == 'PENDING') {
        context.go(AppRoutes.workerPendingReview);
        return;
      }

      if (currentStep <= 2) {
        context.go(AppRoutes.workerStep2);
      } else if (currentStep == 3) {
        context.go(AppRoutes.workerStep3);
      } else if (currentStep == 4) {
        context.go(AppRoutes.workerStep4);
      } else {
        context.go(AppRoutes.workerPendingReview);
      }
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: _hasError
              ? Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.wifi_off,
                        size: 48,
                        color: Colors.red,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _errorText ?? 'Ошибка подключения',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 15,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 20),
                      ElevatedButton.icon(
                        onPressed: _isLoading ? null : _resolveStatus,
                        icon: const Icon(LucideIcons.refresh_cw, size: 16),
                        label: const Text('Повторить'),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () =>
                            ref.read(authControllerProvider).logout(context),
                        child: const Text(
                          'Выйти из аккаунта',
                          style: TextStyle(color: Colors.red),
                        ),
                      ),
                    ],
                  ),
                )
              : const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: Color(0xFF0F172A)),
                    SizedBox(height: 16),
                    Text(
                      'Проверяем статус профиля...',
                      style: TextStyle(color: Colors.grey, fontSize: 14),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
