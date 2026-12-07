import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/registration_provider.dart';

class PendingReviewScreen extends ConsumerStatefulWidget {
  const PendingReviewScreen({super.key});

  @override
  ConsumerState<PendingReviewScreen> createState() =>
      _PendingReviewScreenState();
}

class _PendingReviewScreenState extends ConsumerState<PendingReviewScreen>
    with WidgetsBindingObserver {
  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceCanvas = Color(0xFFF8FAFC);

  bool _isChecking = false;
  bool _isLoggingOut = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _checkStatus(silent: true);
    }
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

  Future<void> _checkStatus({bool silent = false}) async {
    if (_isChecking || _isLoggingOut || !mounted) return;

    final expectedUserId = _currentUserId();
    if (!ref.read(isAuthenticatedProvider) || expectedUserId.isEmpty) {
      context.go(AppRoutes.login);
      return;
    }

    setState(() => _isChecking = true);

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
      final rawCompleted =
          status['onboardingCompleted'] ?? status['onboarding_completed'];
      final bool onboardingCompleted = rawCompleted is bool
          ? rawCompleted
          : (modStatus == 'APPROVED' ||
                modStatus == 'PENDING' ||
                modStatus == 'REJECTED');
      final int? currentStep = int.tryParse(
        (status['currentStep'] ?? status['onboardingStep'] ?? '').toString(),
      );

      await ref.read(authControllerProvider).updateCurrentUser({
        if (modStatus != null && modStatus.isNotEmpty) ...{
          'moderationStatus': modStatus,
          'moderation_status': modStatus,
        },
        'authStatus': resolvedAuthStatus,
        'auth_status': resolvedAuthStatus,
        'onboardingCompleted': onboardingCompleted,
        'onboarding_completed': onboardingCompleted,
        'requiresOnboarding': !onboardingCompleted && modStatus != 'APPROVED',
        if (currentStep != null) 'onboardingStep': currentStep,
        'rejectionReason': rejectionReason,
      });

      if (!mounted) return;

      // 1. Blocked account takes priority over moderation state
      if (resolvedAuthStatus == 'BLOCKED') {
        context.go(AppRoutes.workerResolve);
        return;
      }

      // 2. Approved & active worker -> enter main app
      if (modStatus == 'APPROVED' && resolvedAuthStatus == 'ACTIVE') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ваш профиль подтверждён! Добро пожаловать.'),
            backgroundColor: Color(0xFF16A34A),
            behavior: SnackBarBehavior.floating,
          ),
        );
        context.go(AppRoutes.home);
        return;
      }

      // 3. Rejected KYC / moderation
      if (modStatus == 'REJECTED') {
        context.go(AppRoutes.workerRejected, extra: rejectionReason);
        return;
      }

      // 4. Incomplete profile (missing step data) -> resume exact onboarding step
      if (modStatus == 'INCOMPLETE' || !onboardingCompleted) {
        context.go(AppRoutes.workerResolve);
        return;
      }

      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ваша анкета всё ещё находится на проверке'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on ApiException catch (e) {
      if (!mounted) return;

      if (_isBlockedError(e)) {
        await ref.read(authControllerProvider).updateCurrentUser({
          'authStatus': 'BLOCKED',
          'auth_status': 'BLOCKED',
        });
        if (mounted) {
          context.go(AppRoutes.workerResolve);
        }
        return;
      }

      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor: const Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (mounted && !silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось проверить статус. Попробуйте позже.'),
            backgroundColor: Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isChecking = false);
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
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Проверка профиля',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 18,
            color: _inkPrimary,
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
                : const Icon(LucideIcons.log_out, color: Color(0xFFDC2626)),
            onPressed: _isLoggingOut ? null : _handleLogout,
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: _inkPrimary,
          onRefresh: () => _checkStatus(silent: false),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final minHeight = (constraints.maxHeight - 56).clamp(
                0.0,
                double.infinity,
              );
              return SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(28.0),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: minHeight,
                      maxWidth: 440,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 96,
                            height: 96,
                            decoration: BoxDecoration(
                              color: Colors.orange.shade50,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              LucideIcons.clock,
                              size: 48,
                              color: Colors.orange.shade600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 28),
                        const Text(
                          'Анкета на модерации',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            color: _inkPrimary,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Мы проверяем ваши документы. Обычно это занимает от 1 до 24 часов. Мы пришлём push-уведомление, как только аккаунт будет активирован.',
                          style: TextStyle(
                            fontSize: 15,
                            color: _inkSecondary,
                            height: 1.45,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 36),
                        SizedBox(
                          height: 54,
                          child: ElevatedButton.icon(
                            onPressed: (_isChecking || _isLoggingOut)
                                ? null
                                : () => _checkStatus(silent: false),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _inkPrimary,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            icon: _isChecking
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(LucideIcons.refresh_cw, size: 18),
                            label: Text(
                              _isChecking ? 'Проверяем...' : 'Обновить статус',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 52,
                          child: OutlinedButton.icon(
                            onPressed: _isLoggingOut
                                ? null
                                : () => context.push(AppRoutes.support),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _inkPrimary,
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            icon: const Icon(LucideIcons.headphones, size: 18),
                            label: const Text(
                              'Написать в поддержку',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
