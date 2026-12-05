import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exceptions.dart';
import '../providers/worker_wallet_provider.dart';

class WorkerCashCollectionCard extends ConsumerWidget {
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

  String _formatRub(int kopeks) {
    final rub = kopeks / 100;
    return kopeks % 100 == 0
        ? '${rub.toStringAsFixed(0)} ₽'
        : '${rub.toStringAsFixed(2)} ₽';
  }

  Future<void> _handleConfirmCash(BuildContext context, WidgetRef ref) async {
    if (ref.read(workerCashMutationProvider)) return;

    final totalStr = _formatRub(totalAmountKopeks);
    final hasCommission = platformCommissionKopeks > 0;
    final commStr = _formatRub(platformCommissionKopeks);

    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Подтвердить получение наличных?'),
        content: Text(
          hasCommission
              ? 'Подтвердите, что вы уже получили $totalStr наличными от клиента.\n\nКомиссия платформы ($commStr) будет учтена в вашем кошельке, а клиенту придет запрос на финальное подтверждение.'
              : 'Подтвердите, что вы уже получили $totalStr наличными от клиента. Клиенту придет запрос на финальное подтверждение.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0F172A),
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Да, деньги получены'),
          ),
        ],
      ),
    );

    if (approved != true || !context.mounted) return;

    try {
      await ref
          .read(workerCashMutationProvider.notifier)
          .confirmCashReceived(jobId: jobId, workerId: workerId);

      if (!context.mounted) return;
      onStatusUpdated?.call();

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF059669),
          content: Text(
            'Получение наличных зафиксировано. Ожидаем подтверждение клиента.',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text(ApiException.fromDioException(e).message),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final normalizedJobStatus = jobStatus.trim().toUpperCase();
    final payMethod = paymentMethod.trim().toUpperCase();
    final payStatus = (paymentStatus ?? '').trim().toUpperCase();

    if (payMethod != 'CASH') return const SizedBox.shrink();
    if (normalizedJobStatus != 'COMPLETED' &&
        normalizedJobStatus != 'DISPUTED') {
      return const SizedBox.shrink();
    }

    final isSubmitting = ref.watch(workerCashMutationProvider);
    final totalText = _formatRub(totalAmountKopeks);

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
          cashDisputeReason != null && cashDisputeReason!.trim().isNotEmpty;
      return _BannerCard(
        icon: LucideIcons.triangle_alert,
        accentColor: const Color(0xFFD97706),
        bgColor: const Color(0xFFFFFBEB),
        title: 'Спор по оплате наличными',
        subtitle: hasReason ? cashDisputeReason!.trim() : 'Клиент открыл спор по оплате. Администратор Klinciti рассмотрит обращение.',
      );
    }

    if (payStatus != 'CASH_DUE') return const SizedBox.shrink();

    // 3. Worker Confirmed -> Waiting for Customer Final Tap
    if (workerCashConfirmedAt != null) {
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
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        'Вы отметили получение $totalText наличными.',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF475569),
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
                onPressed: () {
                  ref
                      .read(workerCashMutationProvider.notifier)
                      .refreshJobAndWalletState(
                        jobId: jobId,
                        workerId: workerId,
                      );
                  onStatusUpdated?.call();
                },
                icon: const Icon(LucideIcons.refresh_cw, size: 15),
                label: const Text('Обновить статус'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0F172A),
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
                        color: Color(0xFF0F172A),
                      ),
                    ),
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
          if (platformCommissionKopeks > 0) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Комиссия платформы (в кошелек):',
                    style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                  ),
                  Text(
                    _formatRub(platformCommissionKopeks),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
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
              onPressed: isSubmitting
                  ? null
                  : () => _handleConfirmCash(context, ref),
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
                'Наличные получены ($totalText)',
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
