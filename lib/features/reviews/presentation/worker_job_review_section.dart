import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exceptions.dart';
import '../data/review_models.dart';
import '../providers/review_provider.dart';
import 'worker_review_bottom_sheet.dart';

class WorkerJobReviewSection extends ConsumerWidget {
  final String jobId;
  final String? customerName;

  const WorkerJobReviewSection({
    super.key,
    required this.jobId,
    this.customerName,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statusAsync = ref.watch(jobReviewStatusProvider(jobId));
    final dismissed = ref.watch(dismissedReviewPromptsProvider);

    return statusAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
      data: (status) {
        final cards = <Widget>[];

        // --------------------------------------------------------------------
        // 1. Optional Payment-Gated Private Customer Rating CTA
        // --------------------------------------------------------------------
        if (status.canReview && !dismissed.contains(jobId)) {
          cards.add(
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.star_rounded,
                        color: Color(0xFFF59E0B),
                        size: 22,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Оцените заказчика (приватно)',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Оплата полностью подтверждена. Оценка необязательна и видна только мастерам и поддержке Klinciti.',
                    style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0F172A),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () => showWorkerReviewSheet(
                            context,
                            jobId: jobId,
                            customerName: customerName,
                            requireCommentOnLowRating:
                                status.requireCommentOnLowRating,
                            autoFlagMaxRating: status.autoFlagMaxRating,
                          ),
                          child: const Text('Оценить заказчика'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () {
                          ref
                              .read(dismissedReviewPromptsProvider.notifier)
                              .state = {
                            ...dismissed,
                            jobId,
                          };
                        },
                        child: const Text('Не сейчас'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        } else if (status.blockedReason == 'PAYMENT_REQUIRED') {
          cards.add(
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: const Row(
                children: [
                  Icon(LucideIcons.lock, size: 16, color: Color(0xFFB45309)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Оценка заказчика откроется сразу после полной оплаты заказа клиентом.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        // --------------------------------------------------------------------
        // 2. Worker's Own Submitted Private Review (Edit + Reply-Locked Delete)
        // --------------------------------------------------------------------
        if (status.myReview != null) {
          final r = status.myReview!;
          final replyLocksDelete =
              status.deleteDisabledReason == 'REPLY_EXISTS';
          final stateLabel = r.status == 'PENDING_MODERATION'
              ? 'На модерации'
              : !r.isRevealed
              ? 'Ожидает раскрытия'
              : 'Сохранено приватно';

          cards.add(
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.star_rounded,
                        size: 20,
                        color: Color(0xFFF59E0B),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Ваша оценка клиента: ${r.rating} ★',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14.5,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      if (r.isEdited) ...[
                        const SizedBox(width: 6),
                        const Text(
                          '(изменено)',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                      const Spacer(),
                      Text(
                        stateLabel,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF15803D),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  if (r.tags.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _buildTagWrap(r.tags),
                  ],
                  if (r.comment != null && r.comment!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      r.comment!,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ],
                  if (r.adminReplyText != null &&
                      r.adminReplyText!.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _replyBox(
                      title: 'Ответ службы поддержки Klinciti',
                      body: r.adminReplyText!,
                      bgColor: const Color(0xFFEFF6FF),
                      borderColor: const Color(0xFFBFDBFE),
                    ),
                  ],
                  if (status.canEdit ||
                      status.canDelete ||
                      replyLocksDelete) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        if (status.canEdit)
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => showWorkerReviewSheet(
                                context,
                                jobId: jobId,
                                customerName: customerName,
                                existingReview: r,
                                requireCommentOnLowRating:
                                    status.requireCommentOnLowRating,
                                autoFlagMaxRating: status.autoFlagMaxRating,
                              ),
                              icon: const Icon(LucideIcons.pencil, size: 15),
                              label: const Text('Редактировать'),
                            ),
                          ),
                        if (status.canEdit) const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: status.canDelete
                                  ? const Color(0xFFDC2626)
                                  : const Color(0xFF94A3B8),
                              side: BorderSide(
                                color: status.canDelete
                                    ? const Color(0xFFFCA5A5)
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            onPressed: status.canDelete
                                ? () => _confirmSoftDelete(context, ref, r.id)
                                : null,
                            icon: Icon(
                              status.canDelete
                                  ? LucideIcons.trash
                                  : LucideIcons.lock,
                              size: 15,
                            ),
                            label: const Text('Удалить'),
                          ),
                        ),
                      ],
                    ),
                    if (replyLocksDelete)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'Удаление недоступно после ответа администратора. Вы можете отредактировать текст.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          );
        }

        // --------------------------------------------------------------------
        // 3. Customer's Published Review of Worker (Public Reply + Appeal)
        // --------------------------------------------------------------------
        if (status.counterpartReview != null) {
          final cr = status.counterpartReview!;
          cards.add(
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        'Отзыв заказчика о вашей работе',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14.5,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${cr.rating} ★',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            color: Color(0xFFB45309),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (cr.isEdited)
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Text(
                        'Отредактирован клиентом',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ),
                  if (cr.tags.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _buildTagWrap(cr.tags),
                  ],
                  if (cr.comment != null && cr.comment!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      cr.comment!,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: Color(0xFF0F172A),
                        height: 1.4,
                      ),
                    ),
                  ],
                  if (cr.replyText != null && cr.replyText!.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _replyBox(
                      title: 'Ваш публичный ответ',
                      body: cr.replyText!,
                      bgColor: const Color(0xFFF8FAFC),
                      borderColor: const Color(0xFFE2E8F0),
                    ),
                  ],
                  if (cr.adminReplyText != null &&
                      cr.adminReplyText!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _replyBox(
                      title: 'Официальный ответ Klinciti',
                      body: cr.adminReplyText!,
                      bgColor: const Color(0xFFEFF6FF),
                      borderColor: const Color(0xFFBFDBFE),
                    ),
                  ],
                  if (cr.appealStatus != 'NONE') ...[
                    const SizedBox(height: 10),
                    _buildAppealStatusBox(cr),
                  ],
                  if (status.canReply || status.canAppeal) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        if (status.canReply)
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  _showReplyDialog(context, ref, cr.id),
                              icon: const Icon(LucideIcons.reply, size: 15),
                              label: const Text('Ответить публично'),
                            ),
                          ),
                        if (status.canReply && status.canAppeal)
                          const SizedBox(width: 8),
                        if (status.canAppeal)
                          TextButton.icon(
                            onPressed: () =>
                                _showAppealDialog(context, ref, cr.id),
                            icon: const Icon(
                              LucideIcons.flag,
                              size: 15,
                              color: Color(0xFFDC2626),
                            ),
                            label: const Text(
                              'Обжаловать',
                              style: TextStyle(color: Color(0xFFDC2626)),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          );
        }

        if (cards.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              cards[i],
            ],
          ],
        );
      },
    );
  }

  Widget _buildTagWrap(List<String> tags) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: tags
          .map(
            (code) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                resolveReviewTagLabel(code),
                style: const TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFF334155),
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _replyBox({
    required String title,
    required String body,
    required Color bgColor,
    required Color borderColor,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: Color(0xFF475569),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            body,
            style: const TextStyle(fontSize: 13, color: Color(0xFF1E293B)),
          ),
        ],
      ),
    );
  }

  Widget _buildAppealStatusBox(JobReviewModel review) {
    final Color color;
    final Color bg;
    final String label;

    switch (review.appealStatus) {
      case 'PENDING':
        color = const Color(0xFFB45309);
        bg = const Color(0xFFFFFBEB);
        label = 'Жалоба на рассмотрении модератора';
        break;
      case 'UPHELD':
        color = const Color(0xFF059669);
        bg = const Color(0xFFECFDF5);
        label = 'Жалоба удовлетворена';
        break;
      default:
        color = const Color(0xFF475569);
        bg = const Color(0xFFF1F5F9);
        label = 'Жалоба отклонена модератором';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.shield_alert, size: 15, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          if (review.appealResolutionNote != null &&
              review.appealResolutionNote!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              review.appealResolutionNote!,
              style: const TextStyle(fontSize: 12, color: Color(0xFF334155)),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmSoftDelete(
    BuildContext context,
    WidgetRef ref,
    String reviewId,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить оценку?'),
        content: const Text(
          'Ваша приватная оценка заказчика будет удалена и исключена из его рейтинга.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );

    if (ok != true || !context.mounted) return;

    try {
      final msg = await ref
          .read(reviewControllerProvider)
          .softDeleteReview(reviewId: reviewId, jobId: jobId);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: const Color(0xFF059669),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ApiException.fromDioException(e).message),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  Future<void> _showReplyDialog(
    BuildContext context,
    WidgetRef ref,
    String reviewId,
  ) async {
    final ctrl = TextEditingController();
    String? errorText;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Публичный ответ на отзыв'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Ответ будет виден всем клиентам в вашем профиле. Ответить можно один раз.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                maxLines: 4,
                maxLength: 600,
                onChanged: (_) {
                  if (errorText != null) setDialogState(() => errorText = null);
                },
                decoration: InputDecoration(
                  hintText: 'Поблагодарите заказчика или дайте пояснение...',
                  errorText: errorText,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
              ),
              onPressed: () {
                if (ctrl.text.trim().length < 2) {
                  setDialogState(() => errorText = 'Введите минимум 2 символа');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Опубликовать'),
            ),
          ],
        ),
      ),
    );

    final text = ctrl.text.trim();
    ctrl.dispose();

    if (ok != true || !context.mounted) return;

    try {
      final msg = await ref
          .read(reviewControllerProvider)
          .replyToReview(reviewId: reviewId, jobId: jobId, replyText: text);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: const Color(0xFF059669),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ApiException.fromDioException(e).message),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  Future<void> _showAppealDialog(
    BuildContext context,
    WidgetRef ref,
    String reviewId,
  ) async {
    String selectedReason = 'FALSE_CLAIMS';
    final detailsCtrl = TextEditingController();
    String? errorText;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Обжаловать отзыв'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: selectedReason,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Причина жалобы',
                    border: OutlineInputBorder(),
                  ),
                  items: kAppealReasonLabels.entries
                      .map(
                        (e) => DropdownMenuItem(
                          value: e.key,
                          child: Text(e.value, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedReason = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: detailsCtrl,
                  maxLines: 4,
                  maxLength: 1000,
                  onChanged: (_) {
                    if (errorText != null) {
                      setDialogState(() => errorText = null);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: 'Подробности (минимум 10 символов)',
                    errorText: errorText,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFDC2626),
              ),
              onPressed: () {
                if (detailsCtrl.text.trim().length < 10) {
                  setDialogState(
                    () => errorText = 'Опишите ситуацию (минимум 10 символов)',
                  );
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Отправить жалобу'),
            ),
          ],
        ),
      ),
    );

    final details = detailsCtrl.text.trim();
    detailsCtrl.dispose();

    if (ok != true || !context.mounted) return;

    try {
      final msg = await ref
          .read(reviewControllerProvider)
          .appealReview(
            reviewId: reviewId,
            jobId: jobId,
            reason: selectedReason,
            details: details,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: const Color(0xFF059669),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ApiException.fromDioException(e).message),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }
}
