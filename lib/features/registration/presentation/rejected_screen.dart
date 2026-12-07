import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/registration_provider.dart';

class RejectedScreen extends ConsumerStatefulWidget {
  final String? initialReason;

  const RejectedScreen({super.key, this.initialReason});

  @override
  ConsumerState<RejectedScreen> createState() => _RejectedScreenState();
}

class _RejectedScreenState extends ConsumerState<RejectedScreen> {
  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceCanvas = Color(0xFFF8FAFC);

  String? _rejectionReason;
  bool _isLoading = false;
  bool _isNavigating = false;
  bool _isLoggingOut = false;

  @override
  void initState() {
    super.initState();
    _rejectionReason = widget.initialReason?.trim();
    if (_rejectionReason == null || _rejectionReason!.isEmpty) {
      final cachedUser = ref.read(currentUserProvider);
      final cachedReason =
          (cachedUser?['rejectionReason'] ?? cachedUser?['rejection_reason'])
              ?.toString()
              .trim();
      if (cachedReason != null && cachedReason.isNotEmpty) {
        _rejectionReason = cachedReason;
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _fetchLatestReason(silent: true);
        });
      }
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

  Future<void> _fetchLatestReason({bool silent = false}) async {
    if (_isLoading || _isLoggingOut || _isNavigating || !mounted) return;

    final expectedUserId = _currentUserId();
    if (!ref.read(isAuthenticatedProvider) || expectedUserId.isEmpty) {
      context.go(AppRoutes.login);
      return;
    }

    setState(() => _isLoading = true);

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

      final fetchedReason =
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
        'rejectionReason': fetchedReason,
      });

      if (!mounted) return;

      if (resolvedAuthStatus == 'BLOCKED') {
        context.go(AppRoutes.workerResolve);
        return;
      }

      if (modStatus == 'APPROVED' && resolvedAuthStatus == 'ACTIVE') {
        context.go(AppRoutes.home);
        return;
      }

      if (modStatus == 'PENDING' ||
          (modStatus == 'APPROVED' && resolvedAuthStatus == 'PENDING')) {
        context.go(AppRoutes.workerPendingReview);
        return;
      }

      if (modStatus == 'INCOMPLETE') {
        context.go(AppRoutes.workerResolve);
        return;
      }

      setState(() {
        _rejectionReason = fetchedReason;
      });

      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Статус анкеты обновлён'),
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
            content: Text('Не удалось обновить статус. Попробуйте позже.'),
            backgroundColor: Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _startCorrection(String targetRoute, {required int step}) async {
    if (_isNavigating || _isLoggingOut || _isLoading) return;
    setState(() => _isNavigating = true);

    try {
      await ref.read(authControllerProvider).updateCurrentUser({
        'moderationStatus': 'INCOMPLETE',
        'moderation_status': 'INCOMPLETE',
        'onboardingCompleted': false,
        'onboarding_completed': false,
        'requiresOnboarding': true,
        'onboardingStep': step,
      });
      if (mounted) {
        context.go(targetRoute);
      }
    } finally {
      if (mounted) {
        setState(() => _isNavigating = false);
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
    final reasonText =
        (_rejectionReason != null && _rejectionReason!.trim().isNotEmpty)
        ? _rejectionReason!.trim()
        : 'Модератор обнаружил неточности в анкете или нечёткие фотографии документов. Пожалуйста, проверьте данные и отправьте анкету повторно.';

    final bool actionsDisabled = _isLoading || _isNavigating || _isLoggingOut;

    return Scaffold(
      backgroundColor: _surfaceCanvas,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Статус анкеты',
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
            icon: const Icon(LucideIcons.refresh_cw, color: _inkPrimary),
            tooltip: 'Обновить статус',
            onPressed: actionsDisabled
                ? null
                : () => _fetchLatestReason(silent: false),
          ),
          IconButton(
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
            tooltip: 'Выйти из аккаунта',
            onPressed: _isLoggingOut ? null : _handleLogout,
          ),
        ],
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator(color: _inkPrimary))
            : RefreshIndicator(
                color: _inkPrimary,
                onRefresh: () => _fetchLatestReason(silent: false),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final minHeight = (constraints.maxHeight - 48).clamp(
                      0.0,
                      double.infinity,
                    );
                    return SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(24.0),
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
                                  width: 88,
                                  height: 88,
                                  decoration: BoxDecoration(
                                    color: Colors.red.shade50,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    LucideIcons.circle_alert,
                                    size: 48,
                                    color: Colors.red.shade600,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 24),
                              const Text(
                                'Анкета отклонена',
                                style: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w900,
                                  color: _inkPrimary,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Исправьте указанные замечания и отправьте заявку на повторную проверку.',
                                style: TextStyle(
                                  fontSize: 15,
                                  color: _inkSecondary,
                                  height: 1.4,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 24),
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: Colors.red.shade50,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: Colors.red.shade200,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          LucideIcons.message_square_warning,
                                          size: 18,
                                          color: Colors.red.shade800,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Комментарий модератора:',
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              color: Colors.red.shade900,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      reasonText,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        color: Colors.red.shade900,
                                        height: 1.45,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 28),
                              SizedBox(
                                height: 54,
                                child: ElevatedButton.icon(
                                  onPressed: actionsDisabled
                                      ? null
                                      : () => _startCorrection(
                                          AppRoutes.workerStep3,
                                          step: 3,
                                        ),
                                  icon: const Icon(
                                    LucideIcons.camera,
                                    size: 18,
                                  ),
                                  label: const Text(
                                    'Переснять документы (Шаг 3)',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _inkPrimary,
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                height: 52,
                                child: OutlinedButton.icon(
                                  onPressed: actionsDisabled
                                      ? null
                                      : () => _startCorrection(
                                          AppRoutes.workerStep2,
                                          step: 2,
                                        ),
                                  icon: const Icon(
                                    LucideIcons.file_pen,
                                    size: 18,
                                  ),
                                  label: const Text(
                                    'Редактировать анкету (Шаг 2)',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: _inkPrimary,
                                    side: const BorderSide(
                                      color: Color(0xFFCBD5E1),
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              TextButton.icon(
                                onPressed: _isLoggingOut
                                    ? null
                                    : () => context.push(AppRoutes.support),
                                icon: const Icon(
                                  LucideIcons.headphones,
                                  size: 16,
                                ),
                                label: const Text('Связаться с поддержкой'),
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
