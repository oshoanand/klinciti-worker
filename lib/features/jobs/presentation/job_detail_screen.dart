import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../../shared/widgets/global_error_widget.dart';
import '../../auth/providers/auth_provider.dart';
import '../../chat/data/models/chat_session_model.dart';
import '../../chat/providers/chat_sessions_provider.dart';
import '../../reviews/presentation/worker_job_review_section.dart';
import '../../reviews/providers/review_provider.dart';
import '../../wallet/presentation/worker_cash_collection_card.dart';
import '../../wallet/providers/worker_wallet_provider.dart';
import '../data/job_model.dart';
import '../providers/job_provider.dart';

class _AcceptFormResult {
  final double agreedBudget;
  final String commentary;

  const _AcceptFormResult({
    required this.agreedBudget,
    required this.commentary,
  });
}

class _CompleteFormResult {
  final List<File> photos;
  final String commentary;

  const _CompleteFormResult({required this.photos, required this.commentary});
}

class JobDetailScreen extends ConsumerStatefulWidget {
  final String jobId;

  const JobDetailScreen({super.key, required this.jobId});

  @override
  ConsumerState<JobDetailScreen> createState() => _JobDetailScreenState();
}

class _JobDetailScreenState extends ConsumerState<JobDetailScreen> {
  bool _isOpeningChat = false;

  String _extractWorkerId(Map<String, dynamic>? user) {
    if (user == null) return '';
    return (user['id'] ?? user['user_id'] ?? user['userId'] ?? '')
        .toString()
        .trim();
  }

  void _handleBack() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.jobDashboard);
    }
  }

  Future<void> _refreshJobAndWallet(String workerId) async {
    ref.invalidate(jobDetailProvider(widget.jobId));
    ref.invalidate(jobReviewStatusProvider(widget.jobId));
    ref.invalidate(jobStatsProvider);
    ref.invalidate(jobsByStatusProvider);
    if (workerId.isNotEmpty) {
      ref.invalidate(workerWalletLedgerProvider(workerId));
    }
    try {
      await ref.read(jobDetailProvider(widget.jobId).future);
    } catch (_) {
      // Error UI is rendered by AsyncValue.when
    }
  }

  String _formatDateTime(DateTime? dt) {
    if (dt == null) return '—';
    return DateFormat('dd.MM.yyyy HH:mm').format(dt.toLocal());
  }

  String _localizedJobStatus(String status) {
    switch (status.toUpperCase()) {
      case 'PENDING':
        return 'Поиск мастера';
      case 'ACCEPTED':
        return 'Назначен';
      case 'ONGOING':
        return 'В работе';
      case 'COMPLETED':
        return 'Выполнен';
      case 'DISPUTED':
        return 'Спор';
      case 'CANCELLED':
        return 'Отменен';
      case 'REFUSED':
        return 'Отказ';
      default:
        return status;
    }
  }

  String _localizedPaymentStatus(String paymentStatus) {
    switch (paymentStatus.toUpperCase()) {
      case 'PAID':
      case 'CAPTURED':
      case 'AUTHORIZED':
        return 'Оплачен картой';
      case 'CASH_CONFIRMED':
        return 'Оплачен наличными';
      case 'CASH_DUE':
        return 'Ожидает наличные';
      case 'DISPUTED':
        return 'Спор по оплате';
      case 'FAILED':
      case 'CANCELED':
        return 'Ошибка оплаты';
      default:
        return 'Ожидает оплаты';
    }
  }

  bool _isCashBlockedError(String message) {
    final lower = message.toLowerCase();
    return lower.contains('cash_blocked') ||
        lower.contains('debt_limit') ||
        lower.contains('лимит') ||
        lower.contains('задолженност') ||
        (lower.contains('наличн') &&
            (lower.contains('заблок') ||
                lower.contains('приостанов') ||
                lower.contains('огранич')));
  }

  void _showCashBlockedDialog(String message) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Row(
          children: [
            Icon(
              LucideIcons.triangle_alert,
              color: Color(0xFFDC2626),
              size: 22,
            ),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Наличные заказы недоступны',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: const TextStyle(fontSize: 14, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('Закрыть'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0F172A),
            ),
            onPressed: () {
              Navigator.pop(dialogCtx);
              context.push(AppRoutes.workerWallet);
            },
            icon: const Icon(LucideIcons.wallet, size: 16),
            label: const Text('Открыть кошелек'),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // INITIATE OR RESUME CHAT WITH THE CUSTOMER
  // ==========================================================
  Future<void> _openCustomerChat(JobModel job) async {
    if (job.isPaid) return;

    final customerId = job.customerId;
    if (customerId == null || customerId.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Данные клиента недоступны для начала диалога'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    if (_isOpeningChat) return;
    setState(() => _isOpeningChat = true);

    try {
      final ChatSessionModel session = await ref
          .read(chatSessionsProvider.notifier)
          .resolveOrInitiateSession(
            partnerId: customerId,
            fallbackName: job.customerName ?? 'Клиент',
            fallbackAvatar: job.customerImage,
          );

      if (!mounted) return;

      final targetUri = Uri(
        path: '${AppRoutes.chatDetail}/${session.id}',
        queryParameters: {
          'partnerId': session.partnerId.isNotEmpty
              ? session.partnerId
              : customerId,
          'partnerName': session.partnerName ?? job.customerName ?? 'Клиент',
          if (session.partnerAvatar != null &&
              session.partnerAvatar!.isNotEmpty)
            'partnerAvatar': session.partnerAvatar!,
          'jobId': job.id,
          'jobTitle': job.displayTitle,
        },
      );

      context.push(targetUri.toString(), extra: session);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message), backgroundColor: Colors.red),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Не удалось открыть чат с клиентом: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isOpeningChat = false);
      }
    }
  }

  // ==========================================================
  // CALL CUSTOMER PHONE NUMBER
  // ==========================================================
  Future<void> _callCustomer(JobModel job) async {
    if (job.isPaid) return;

    final phone = job.customerMobile;
    if (phone == null || phone.trim().isEmpty) return;
    final cleanPhone = phone.replaceAll(RegExp(r'[^\d+]'), '');
    final uri = Uri(scheme: 'tel', path: cleanPhone);

    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось открыть телефонный набор'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  // ==========================================================
  // FULLSCREEN PHOTO PREVIEW
  // ==========================================================
  void _openPhotoViewer(String imageUrl, String title) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16),
            ),
          ),
          body: Center(
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 4.5,
              child: Image.network(
                imageUrl,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Icon(
                  LucideIcons.image_off,
                  color: Colors.white54,
                  size: 48,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ==========================================================
  // 1. ACCEPT JOB MODAL
  // ==========================================================
  Future<void> _showAcceptModal(JobModel job) async {
    final result = await showModalBottomSheet<_AcceptFormResult>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _AcceptJobSheet(initialBudget: job.budget),
    );

    if (result != null && mounted) {
      final success = await ref
          .read(jobActionControllerProvider.notifier)
          .acceptJob(
            jobId: widget.jobId,
            agreedBudget: result.agreedBudget,
            commentary: result.commentary,
          );
      _handleActionResult(success, 'Заказ принят в работу');
    }
  }

  // ==========================================================
  // 2. COMPLETE JOB MODAL
  // ==========================================================
  Future<void> _showCompleteModal(String workerId) async {
    final result = await showModalBottomSheet<_CompleteFormResult>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const _CompleteJobSheet(),
    );

    if (result != null && mounted) {
      final success = await ref
          .read(jobActionControllerProvider.notifier)
          .completeJob(
            jobId: widget.jobId,
            localPhotos: result.photos,
            commentary: result.commentary,
          );
      _handleActionResult(
        success,
        'Заказ успешно завершен',
        workerIdToRefreshWallet: workerId,
      );
    }
  }

  // ==========================================================
  // 3. REJECT & DISPUTE HANDLERS
  // ==========================================================
  Future<void> _confirmReject() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Отказаться от заказа?'),
        content: const Text(
          'Заказ будет снят с вашего профиля и передан другому исполнителю.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Отказаться',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      final success = await ref
          .read(jobActionControllerProvider.notifier)
          .rejectJob(widget.jobId);
      if (success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Вы отказались от заказа')),
        );
        _handleBack();
      } else {
        _handleActionResult(false, '');
      }
    }
  }

  Future<void> _confirmDispute() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Открыть спор?'),
        content: const Text(
          'Заказ перейдет в статус спора, и администратор свяжется с вами и клиентом для решения вопроса.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Открыть спор',
              style: TextStyle(color: Colors.orange),
            ),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      final success = await ref
          .read(jobActionControllerProvider.notifier)
          .disputeJob(widget.jobId);
      _handleActionResult(success, 'Спор открыт. Ожидайте администратора.');
    }
  }

  void _handleActionResult(
    bool success,
    String successMsg, {
    String? workerIdToRefreshWallet,
  }) {
    if (!mounted) return;
    if (success) {
      ref.invalidate(jobReviewStatusProvider(widget.jobId));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(successMsg), backgroundColor: Colors.green),
      );
      if (workerIdToRefreshWallet != null &&
          workerIdToRefreshWallet.isNotEmpty) {
        ref.invalidate(workerWalletLedgerProvider(workerIdToRefreshWallet));
      }
    } else {
      final err = ref.read(jobActionControllerProvider).error;
      final msg = err != null
          ? ApiException.fromDioException(err).message
          : 'Ошибка выполнения действия';

      if (_isCashBlockedError(msg)) {
        _showCashBlockedDialog(msg);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: Colors.red),
        );
      }
    }
  }

  // ==========================================================
  // ORDER TIMELINE & CUSTOMER SECTION BUILDERS
  // ==========================================================
  Widget _buildTimestampsCard(JobModel job) {
    final paidAt = job.effectivePaidAt;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Хронология заказа',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 12),
          _buildTimestampRow(
            icon: LucideIcons.calendar_plus,
            iconColor: const Color(0xFF3B82F6),
            label: 'Заказ опубликован',
            value: _formatDateTime(job.createdAt),
          ),
          if (job.completedAt != null) ...[
            const SizedBox(height: 10),
            _buildTimestampRow(
              icon: LucideIcons.circle_check,
              iconColor: const Color(0xFF16A34A),
              label: 'Работа завершена',
              value: _formatDateTime(job.completedAt),
            ),
          ],
          if (job.isPaid) ...[
            const SizedBox(height: 10),
            _buildTimestampRow(
              icon: LucideIcons.wallet,
              iconColor: const Color(0xFF0D9488),
              label: 'Оплата получена',
              value: _formatDateTime(paidAt),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTimestampRow({
    required IconData icon,
    required Color iconColor,
    required String label,
    required String value,
  }) {
    return Row(
      children: [
        Icon(icon, size: 16, color: iconColor),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5, color: Color(0xFF64748B)),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: Color(0xFF0F172A),
          ),
        ),
      ],
    );
  }

  Widget _buildCustomerCard(JobModel job) {
    final isPaid = job.isPaid;
    final hasCustomerId =
        !isPaid && job.customerId != null && job.customerId!.trim().isNotEmpty;
    final canCallCustomer =
        !isPaid &&
        job.customerMobile != null &&
        job.customerMobile!.trim().isNotEmpty &&
        (job.status == 'ACCEPTED' ||
            job.status == 'ONGOING' ||
            job.status == 'COMPLETED');
    final displayName =
        (job.customerName != null && job.customerName!.trim().isNotEmpty)
        ? job.customerName!
        : 'Клиент';
    final hasAvatar =
        !isPaid &&
        job.customerImage != null &&
        job.customerImage!.trim().isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: const Color(0xFFF1F5F9),
                backgroundImage: hasAvatar
                    ? ResizeImage(NetworkImage(job.customerImage!), width: 120)
                    : null,
                onBackgroundImageError: hasAvatar ? (_, __) {} : null,
                child: !hasAvatar
                    ? const Icon(LucideIcons.user, color: Color(0xFF0F172A))
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Заказчик',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    if (isPaid) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Контакты скрыты после оплаты заказа',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.grey.shade500,
                          fontSize: 12,
                        ),
                      ),
                    ] else if (job.customerMobile != null &&
                        job.customerMobile!.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        job.customerMobile!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 13.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (canCallCustomer)
                Container(
                  margin: const EdgeInsets.only(left: 6, right: 6),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    icon: Icon(
                      LucideIcons.phone,
                      color: Colors.green.shade700,
                      size: 20,
                    ),
                    tooltip: 'Позвонить клиенту',
                    onPressed: () => _callCustomer(job),
                  ),
                ),
              if (hasCustomerId)
                Container(
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    icon: _isOpeningChat
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            LucideIcons.message_circle,
                            color: Colors.blue.shade700,
                            size: 20,
                          ),
                    tooltip: 'Написать клиенту',
                    onPressed: _isOpeningChat
                        ? null
                        : () => _openCustomerChat(job),
                  ),
                ),
            ],
          ),
          if (hasCustomerId) ...[
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _isOpeningChat ? null : () => _openCustomerChat(job),
              icon: _isOpeningChat
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.message_square, size: 18),
              label: Text(
                _isOpeningChat ? 'Открытие чата...' : 'Написать клиенту в чат',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.blue.shade700,
                side: BorderSide(color: Colors.blue.shade200),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ==========================================================
  // UI BUILD
  // ==========================================================
  @override
  Widget build(BuildContext context) {
    final jobAsync = ref.watch(jobDetailProvider(widget.jobId));
    final actionState = ref.watch(jobActionControllerProvider);
    final currentUser = ref.watch(currentUserProvider);
    final workerId = _extractWorkerId(currentUser);
    final isSubmitting = actionState.isLoading;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(LucideIcons.arrow_left, color: Color(0xFF0F172A)),
          onPressed: _handleBack,
        ),
        title: const Text(
          'Детали задания',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 18,
            color: Color(0xFF0F172A),
          ),
        ),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Обновить',
            icon: const Icon(
              LucideIcons.refresh_cw,
              size: 18,
              color: Color(0xFF0F172A),
            ),
            onPressed: () => _refreshJobAndWallet(workerId),
          ),
        ],
      ),
      body: jobAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => GlobalErrorWidget(
          message: ApiException.fromDioException(err).message,
          onRetry: () => _refreshJobAndWallet(workerId),
        ),
        data: (job) {
          final paymentSettled = job.isPaid;
          final isCashCompletedOrDisputed =
              (job.status == 'COMPLETED' || job.status == 'DISPUTED') &&
              job.isCashJob &&
              workerId.isNotEmpty;

          return RefreshIndicator(
            color: const Color(0xFF0F172A),
            onRefresh: () => _refreshJobAndWallet(workerId),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(20, 20, 20, bottomInset + 28),
              children: [
                // 1. CASH COLLECTION CARD (WHEN CUSTOMER CHOSE CASH)
                if (isCashCompletedOrDisputed) ...[
                  WorkerCashCollectionCard(
                    jobId: job.id,
                    workerId: workerId,
                    paymentStatus: job.paymentStatus,
                    totalAmountKopeks: job.effectiveAmountKopeks,
                    platformCommissionKopeks: job.platformCommissionKopeks,
                    workerCashConfirmedAt: job.workerCashConfirmedAt,
                    cashDisputeReason: job.cashDisputeReason,
                    onStatusUpdated: () => _refreshJobAndWallet(workerId),
                  ),
                  const SizedBox(height: 16),
                ],

                // 1B. TWO-SIDED REVIEW SUITE (PRIVATE CUSTOMER RATING + PUBLIC REPLY + APPEAL)
                if (job.status == 'COMPLETED') ...[
                  WorkerJobReviewSection(
                    jobId: job.id,
                    customerName: job.customerName,
                  ),
                  const SizedBox(height: 16),
                ],

                // 2. MAIN ORDER SUMMARY CARD
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: paymentSettled
                                    ? const Color(0xFFECFDF5)
                                    : Colors.blue.shade50,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${_localizedJobStatus(job.status)} • ${_localizedPaymentStatus(job.paymentStatus)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: paymentSettled
                                      ? const Color(0xFF059669)
                                      : Colors.blue.shade800,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${job.budget.toStringAsFixed(0)} ₽',
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF10B981),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        job.displayTitle,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Divider(),
                      const SizedBox(height: 12),
                      const Text(
                        'Описание заказа:',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.grey,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        job.description.isNotEmpty
                            ? job.description
                            : 'Описание отсутствует',
                        style: const TextStyle(fontSize: 15, height: 1.4),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 2),
                            child: Icon(
                              LucideIcons.map_pin,
                              size: 18,
                              color: Colors.blue,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${job.city.isNotEmpty ? '${job.city}, ' : ''}${job.pickupAddress}',
                              style: const TextStyle(fontSize: 15),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            job.isCashJob
                                ? LucideIcons.banknote
                                : LucideIcons.credit_card,
                            size: 18,
                            color: job.isCashJob
                                ? const Color(0xFF059669)
                                : const Color(0xFF2563EB),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              job.isCashJob
                                  ? 'Способ оплаты: Наличные'
                                  : 'Способ оплаты: Карта онлайн',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (job.timingLabel.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            const Icon(
                              LucideIcons.clock,
                              size: 18,
                              color: Colors.orange,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Сроки: ${job.timingLabel}',
                                style: const TextStyle(fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (job.workerComment != null &&
                          job.workerComment!.trim().isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.grey.shade200),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                LucideIcons.message_square,
                                size: 16,
                                color: Colors.blueGrey,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Ваш комментарий: ${job.workerComment}',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: Colors.grey.shade800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // 3. ORDER TIMELINE
                const SizedBox(height: 16),
                _buildTimestampsCard(job),

                // 4. CUSTOMER PHOTOS
                if (job.photos.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text(
                    'Фотографии от клиента',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 100,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: job.photos.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (context, idx) {
                        final url = job.photos[idx];
                        return GestureDetector(
                          onTap: () =>
                              _openPhotoViewer(url, 'Фото заказа (${idx + 1})'),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.network(
                              url,
                              width: 100,
                              height: 100,
                              cacheWidth: 240,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 100,
                                height: 100,
                                color: Colors.grey.shade200,
                                child: const Icon(
                                  LucideIcons.image_off,
                                  color: Colors.grey,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],

                // 5. COMPLETION REPORT PHOTOS
                if (job.completionPhotos.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text(
                    'Фотоотчет о выполнении',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 100,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: job.completionPhotos.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (context, idx) {
                        final url = job.completionPhotos[idx];
                        return GestureDetector(
                          onTap: () =>
                              _openPhotoViewer(url, 'Фотоотчет (${idx + 1})'),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.network(
                              url,
                              width: 100,
                              height: 100,
                              cacheWidth: 240,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 100,
                                height: 100,
                                color: Colors.grey.shade200,
                                child: const Icon(
                                  LucideIcons.image_off,
                                  color: Colors.grey,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],

                const SizedBox(height: 20),

                // 6. CUSTOMER CARD
                _buildCustomerCard(job),

                const SizedBox(height: 28),

                // 7. STATUS-AWARE JOB ACTION BUTTONS
                if (isSubmitting)
                  const Center(child: CircularProgressIndicator())
                else ...[
                  if (job.status == 'ACCEPTED')
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _confirmReject,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.red,
                              padding: const EdgeInsets.symmetric(
                                vertical: 16,
                                horizontal: 10,
                              ),
                            ),
                            child: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Отказаться', maxLines: 1),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () => _showAcceptModal(job),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.green.shade600,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                vertical: 16,
                                horizontal: 10,
                              ),
                            ),
                            child: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Принять в работу', maxLines: 1),
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (job.status == 'ONGOING') ...[
                    ElevatedButton.icon(
                      onPressed: () => _showCompleteModal(workerId),
                      icon: const Icon(LucideIcons.circle_check),
                      label: const Text(
                        'Завершить задание (Фотоотчет)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue.shade600,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _confirmDispute,
                      icon: const Icon(LucideIcons.shield_alert, size: 18),
                      label: const Text('Открыть спор'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.orange.shade800,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ],
                  if (job.status == 'COMPLETED' &&
                      !paymentSettled &&
                      job.paymentStatus.toUpperCase() != 'DISPUTED')
                    OutlinedButton.icon(
                      onPressed: _confirmDispute,
                      icon: const Icon(LucideIcons.shield_alert, size: 18),
                      label: const Text('Открыть спор по оплате'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.orange.shade800,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _AcceptJobSheet extends StatefulWidget {
  final double initialBudget;

  const _AcceptJobSheet({required this.initialBudget});

  @override
  State<_AcceptJobSheet> createState() => _AcceptJobSheetState();
}

class _AcceptJobSheetState extends State<_AcceptJobSheet> {
  late final TextEditingController _budgetCtrl;
  final _commentCtrl = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _budgetCtrl = TextEditingController(
      text: widget.initialBudget > 0
          ? widget.initialBudget.toStringAsFixed(0)
          : '',
    );
  }

  @override
  void dispose() {
    _budgetCtrl.dispose();
    _commentCtrl.dispose();
    super.dispose();
  }

  double? _parseBudget(String raw) {
    final normalized = raw.replaceAll(' ', '').replaceAll(',', '.').trim();
    return double.tryParse(normalized);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          left: 24,
          right: 24,
          top: 24,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Принять заказ в работу',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _budgetCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Согласованная стоимость (₽) *',
                  prefixIcon: Icon(LucideIcons.wallet),
                ),
                validator: (v) {
                  final parsed = _parseBudget(v ?? '');
                  if (parsed == null || parsed <= 0) {
                    return 'Укажите корректную сумму';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _commentCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Комментарий к заказу *',
                  hintText: 'Например: Выезжаю, буду через 40 минут',
                  prefixIcon: Icon(LucideIcons.message_square),
                ),
                validator: (v) => v == null || v.trim().isEmpty
                    ? 'Добавьте краткий комментарий'
                    : null,
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () {
                  if (_formKey.currentState!.validate()) {
                    final parsed =
                        _parseBudget(_budgetCtrl.text) ?? widget.initialBudget;
                    Navigator.of(context, rootNavigator: true).pop(
                      _AcceptFormResult(
                        agreedBudget: parsed,
                        commentary: _commentCtrl.text.trim(),
                      ),
                    );
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green.shade600,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                child: const Text('Подтвердить и начать работу'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompleteJobSheet extends StatefulWidget {
  const _CompleteJobSheet();

  @override
  State<_CompleteJobSheet> createState() => _CompleteJobSheetState();
}

class _CompleteJobSheetState extends State<_CompleteJobSheet> {
  final ImagePicker _picker = ImagePicker();
  final _commentCtrl = TextEditingController();
  final List<File> _selectedPhotos = [];
  String? _pickerError;

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      setState(() => _pickerError = null);
      final xFile = await _picker.pickImage(source: source, imageQuality: 75);
      if (xFile != null && mounted) {
        setState(() => _selectedPhotos.add(File(xFile.path)));
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _pickerError = 'Не удалось выбрать фото. Проверьте разрешения.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          left: 24,
          right: 24,
          top: 24,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Завершение заказа',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Прикрепите фото выполненной работы и комментарий.',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                ..._selectedPhotos.asMap().entries.map((entry) {
                  return Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.file(
                          entry.value,
                          width: 76,
                          height: 76,
                          cacheWidth: 200,
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        right: 2,
                        top: 2,
                        child: GestureDetector(
                          onTap: () => setState(
                            () => _selectedPhotos.removeAt(entry.key),
                          ),
                          child: Container(
                            decoration: const BoxDecoration(
                              color: Colors.black54,
                              shape: BoxShape.circle,
                            ),
                            padding: const EdgeInsets.all(4),
                            child: const Icon(
                              Icons.close,
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                }),
                OutlinedButton.icon(
                  onPressed: () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined, size: 18),
                  label: const Text('Камера'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('Галерея'),
                ),
              ],
            ),
            if (_pickerError != null) ...[
              const SizedBox(height: 10),
              Text(
                _pickerError!,
                style: const TextStyle(color: Colors.red, fontSize: 12.5),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _commentCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Комментарий (необязательно)',
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: _selectedPhotos.isEmpty
                  ? null
                  : () => Navigator.of(context, rootNavigator: true).pop(
                      _CompleteFormResult(
                        photos: List<File>.from(_selectedPhotos),
                        commentary: _commentCtrl.text.trim(),
                      ),
                    ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              child: const Text('Отправить фотоотчет и завершить'),
            ),
          ],
        ),
      ),
    );
  }
}
