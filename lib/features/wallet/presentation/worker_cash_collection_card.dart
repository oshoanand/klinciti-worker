import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_exceptions.dart';
import '../providers/worker_wallet_provider.dart';

class WorkerCashCollectionCard extends ConsumerStatefulWidget {
  final String jobId;
  final String? workerId;
  final String jobStatus;
  final String paymentMethod;
  final String? paymentStatus;
  final int totalAmountKopeks;
  final int platformCommissionKopeks;
  final DateTime? workerCashConfirmedAt;
  final String? cashDisputeReason;
  final VoidCallback? onStatusUpdated;

  const WorkerCashCollectionCard({
    super.key,
    required this.jobId,
    this.workerId,
    this.jobStatus = 'COMPLETED',
    this.paymentMethod = 'CASH',
    required this.paymentStatus,
    required this.totalAmountKopeks,
    this.platformCommissionKopeks = 0,
    this.workerCashConfirmedAt,
    this.cashDisputeReason,
    this.onStatusUpdated,
  });

  @override
  ConsumerState<WorkerCashCollectionCard> createState() =>
      _WorkerCashCollectionCardState();
}

class _WorkerCashCollectionCardState
    extends ConsumerState<WorkerCashCollectionCard> {
  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _borderSubtle = Color(0xFFE2E8F0);

  bool _isDialogOpen = false;

  Future<void> _handleConfirmCash() async {
    if (_isDialogOpen || ref.read(workerCashMutationProvider)) return;

    final totalStr = formatRubFromKopeks(widget.totalAmountKopeks);
    final hasCommission = widget.platformCommissionKopeks > 0;
    final commStr = formatRubFromKopeks(widget.platformCommissionKopeks);

    _isDialogOpen = true;
    bool? approved;
    try {
      approved = await showDialog<bool>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text(
            'Подтвердить получение наличных?',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),
          content: Text(
            hasCommission
                ? 'Подтвердите, что вы уже получили $totalStr наличными от клиента.\n\nКомиссия платформы ($commStr) будет учтена в вашем кошельке, а клиенту придёт запрос на финальное подтверждение.'
                : 'Подтвердите, что вы уже получили $totalStr наличными от клиента. Клиенту придёт запрос на финальное подтверждение.',
            style: const TextStyle(
              fontSize: 14,
              color: Color(0xFF475569),
              height: 1.4,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _inkPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => Navigator.pop(dialogCtx, true),
              child: const Text('Да, деньги получены'),
            ),
          ],
        ),
      );
    } finally {
      _isDialogOpen = false;
    }

    if (approved != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);

    try {
      await ref
          .read(workerCashMutationProvider.notifier)
          .confirmCashReceived(jobId: widget.jobId, workerId: widget.workerId);

      if (!mounted) return;
      widget.onStatusUpdated?.call();

      messenger.showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF059669),
          behavior: SnackBarBehavior.floating,
          content: Text(
            'Получение наличных зафиксировано. Ожидаем подтверждение клиента.',
          ),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
          content: Text(e.message),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
          content: Text(ApiException.fromDioException(e).message),
        ),
      );
    }
  }

  void _handleRefreshStatus() {
    if (widget.onStatusUpdated != null) {
      widget.onStatusUpdated!();
    } else {
      ref
          .read(workerCashMutationProvider.notifier)
          .refreshJobAndWalletState(
            jobId: widget.jobId,
            workerId: widget.workerId,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final normalizedJobStatus = widget.jobStatus.trim().toUpperCase();
    final payMethod = widget.paymentMethod.trim().toUpperCase();
    final payStatus = (widget.paymentStatus ?? '').trim().toUpperCase();

    if (payMethod != 'CASH') return const SizedBox.shrink();
    if (normalizedJobStatus != 'COMPLETED' &&
        normalizedJobStatus != 'DISPUTED') {
      return const SizedBox.shrink();
    }

    final isSubmitting = ref.watch(workerCashMutationProvider);
    final totalText = formatRubFromKopeks(widget.totalAmountKopeks);

    // 1. Fully Paid Cash Receipt
    if (payStatus == 'CASH_CONFIRMED') {
      return _BannerCard(
        icon: LucideIcons.circle_check,
        accentColor: const Color(0xFF059669),
        bgColor: const Color(0xFFECFDF5),
        title: 'Оплата наличными подтверждена',
        subtitle:
            'Клиент подтвердил передачу $totalText. Теперь вы можете оставить приватную оценку заказчику.',
      );
    }

    // 2. Open Cash Dispute
    if (payStatus == 'DISPUTED' || normalizedJobStatus == 'DISPUTED') {
      final hasReason =
          widget.cashDisputeReason != null &&
          widget.cashDisputeReason!.trim().isNotEmpty;
      return _BannerCard(
        icon: LucideIcons.triangle_alert,
        accentColor: const Color(0xFFD97706),
        bgColor: const Color(0xFFFFFBEB),
        title: 'Спор по оплате наличными',
        subtitle: hasReason ? widget.cashDisputeReason!.trim() : 'Клиент открыл спор по оплате. Администратор Klinciti рассмотрит обращение.',
      );
    }

    if (payStatus != 'CASH_DUE') return const SizedBox.shrink();

    // 3. Worker Confirmed -> Waiting for Customer Final Tap
    if (widget.workerCashConfirmedAt != null) {
      final confirmedTime = DateFormat('dd.MM.yyyy HH:mm')
          .format(widget.workerCashConfirmedAt!.toLocal());

      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFBAE6FD), width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0F2FE),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    LucideIcons.clock,
                    color: Color(0xFF0284C7),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Ожидаем подтверждение клиента',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: _inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Вы отметили получение $totalText наличными ($confirmedTime).',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF475569),
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: isSubmitting ? null : _handleRefreshStatus,
                icon: const Icon(LucideIcons.refresh_cw, size: 15),
                label: const Text('Обновить статус'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _inkPrimary,
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 4. Customer Selected CASH -> Worker Collects & Taps "Наличные получены"
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF0EA5E9), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0EA5E9).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  LucideIcons.banknote,
                  color: Color(0xFF0284C7),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Клиент выбрал оплату наличными',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: _inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Получите $totalText наличными и подтвердите ниже',
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (widget.platformCommissionKopeks > 0) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _borderSubtle),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Комиссия платформы (в кошелёк):',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: _inkSecondary),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    formatRubFromKopeks(widget.platformCommissionKopeks),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _inkPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF059669),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: isSubmitting ? null : _handleConfirmCash,
              icon: isSubmitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(LucideIcons.check, size: 18),
              label: Text(
                isSubmitting
                    ? 'Подтверждение...'
                    : 'Наличные получены ($totalText)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BannerCard extends StatelessWidget {
  final IconData icon;
  final Color accentColor;
  final Color bgColor;
  final String title;
  final String subtitle;

  const _BannerCard({
    required this.icon,
    required this.accentColor,
    required this.bgColor,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accentColor.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: accentColor, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                    color: accentColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFF475569),
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
