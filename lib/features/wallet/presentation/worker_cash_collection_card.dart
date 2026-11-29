import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../providers/worker_wallet_provider.dart';

class WorkerCashCollectionCard extends ConsumerWidget {
  final String jobId;
  final String workerId;
  final String paymentStatus; // 'CASH_DUE' | 'CASH_CONFIRMED' | 'DISPUTED'
  final int totalAmountKopeks;
  final int platformCommissionKopeks;
  final DateTime? workerCashConfirmedAt;
  final String? cashDisputeReason;
  final VoidCallback onStatusUpdated;

  const WorkerCashCollectionCard({
    super.key,
    required this.jobId,
    required this.workerId,
    required this.paymentStatus,
    required this.totalAmountKopeks,
    required this.platformCommissionKopeks,
    this.workerCashConfirmedAt,
    this.cashDisputeReason,
    required this.onStatusUpdated,
  });

  Future<void> _confirmCashFlow(BuildContext context, WidgetRef ref) async {
    final amountStr = formatRubFromKopeks(totalAmountKopeks);
    final commissionStr = formatRubFromKopeks(platformCommissionKopeks);

    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Подтвердить получение наличных?'),
        content: Text(
          'Подтвердите, что вы получили $amountStr наличными от клиента.\n\n'
          'Комиссия платформы ($commissionStr) будет списана с баланса вашего кошелька.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF059669),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Наличные получены'),
          ),
        ],
      ),
    );

    if (approved != true || !context.mounted) return;

    try {
      final res = await ref
          .read(workerCashMutationProvider.notifier)
          .confirmCashReceived(jobId: jobId, workerId: workerId);

      if (!context.mounted) return;
      final isNowBlocked = res.wallet?.isCashBlocked == true;
      final baseMsg = res.message.trim().endsWith('.')
          ? res.message.trim()
          : '${res.message.trim()}.';
      final blockedWarning = isNowBlocked
          ? ' Достигнут лимит задолженности — пополните кошелек.'
          : '';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$baseMsg$blockedWarning'),
          backgroundColor: isNowBlocked
              ? Colors.deepOrange
              : const Color(0xFF059669),
          action: isNowBlocked
              ? SnackBarAction(
                  label: 'Кошелек',
                  textColor: Colors.white,
                  onPressed: () => context.push(AppRoutes.workerWallet),
                )
              : null,
        ),
      );
      onStatusUpdated();
    } on ApiException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: Colors.red),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Ошибка подтверждения: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isSubmitting = ref.watch(workerCashMutationProvider);
    final normalizedStatus = paymentStatus.toUpperCase();
    final isConfirmedByCustomer = normalizedStatus == 'CASH_CONFIRMED';
    final isDisputed = normalizedStatus == 'DISPUTED';
    final isWorkerConfirmed = workerCashConfirmedAt != null;

    final netKopeks = math.max(0, totalAmountKopeks - platformCommissionKopeks);

    Color borderColor;
    Color accentColor;
    IconData headerIcon;
    String headerTitle;

    if (isDisputed) {
      borderColor = const Color(0xFFFED7AA);
      accentColor = Colors.deepOrange;
      headerIcon = LucideIcons.triangle_alert;
      headerTitle = 'Спор по оплате наличными';
    } else if (isConfirmedByCustomer) {
      borderColor = const Color(0xFFA7F3D0);
      accentColor = const Color(0xFF059669);
      headerIcon = LucideIcons.circle_check;
      headerTitle = 'Наличная оплата подтверждена';
    } else if (isWorkerConfirmed) {
      borderColor = const Color(0xFFBAE6FD);
      accentColor = const Color(0xFF0284C7);
      headerIcon = LucideIcons.clock;
      headerTitle = 'Ожидаем подтверждения клиента';
    } else {
      borderColor = const Color(0xFFBAE6FD);
      accentColor = const Color(0xFF0F172A);
      headerIcon = LucideIcons.banknote;
      headerTitle = 'Получите оплату наличными';
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(headerIcon, size: 20, color: accentColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  headerTitle,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: accentColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Financial breakdown box
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              children: [
                _BreakdownRow(
                  label: 'К получению от клиента',
                  value: formatRubFromKopeks(totalAmountKopeks),
                  valueStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 6),
                _BreakdownRow(
                  label: 'Комиссия сервиса (в кошелек)',
                  value: platformCommissionKopeks > 0
                      ? '-${formatRubFromKopeks(platformCommissionKopeks)}'
                      : formatRubFromKopeks(0),
                  valueStyle: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: platformCommissionKopeks > 0
                        ? const Color(0xFFDC2626)
                        : const Color(0xFF64748B),
                  ),
                ),
                const Divider(height: 16),
                _BreakdownRow(
                  label: 'Ваш чистый доход',
                  value: formatRubFromKopeks(netKopeks),
                  valueStyle: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF059669),
                  ),
                ),
              ],
            ),
          ),

          if (isDisputed &&
              cashDisputeReason != null &&
              cashDisputeReason!.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Причина спора: $cashDisputeReason',
              style: const TextStyle(
                fontSize: 13,
                color: Colors.deepOrange,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],

          const SizedBox(height: 14),

          if (!isWorkerConfirmed && !isConfirmedByCustomer && !isDisputed) ...[
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: isSubmitting
                    ? null
                    : () => _confirmCashFlow(context, ref),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: isSubmitting
                    ? const SizedBox.shrink()
                    : const Icon(LucideIcons.check, size: 19),
                label: isSubmitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        'Наличные получены (${formatRubFromKopeks(totalAmountKopeks)})',
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
              ),
            ),
          ] else ...[
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => context.push(AppRoutes.workerWallet),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0F172A),
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(LucideIcons.wallet, size: 16),
                label: const Text('Открыть кошелек комиссий'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BreakdownRow extends StatelessWidget {
  final String label;
  final String value;
  final TextStyle valueStyle;

  const _BreakdownRow({
    required this.label,
    required this.value,
    required this.valueStyle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            label,
            style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
          ),
        ),
        const SizedBox(width: 8),
        Text(value, style: valueStyle),
      ],
    );
  }
}
