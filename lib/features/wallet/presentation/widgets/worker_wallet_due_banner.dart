import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/route_names.dart';
import '../../providers/worker_wallet_provider.dart';

/// Persistent HomeScreen banner that stays visible whenever the worker's
/// commission wallet balance is negative or cash orders are blocked.
class WorkerWalletDueBanner extends ConsumerWidget {
  final String workerId;
  final EdgeInsetsGeometry margin;

  const WorkerWalletDueBanner({
    super.key,
    required this.workerId,
    this.margin = const EdgeInsets.symmetric(horizontal: 20),
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (workerId.trim().isEmpty) return const SizedBox.shrink();

    final wallet = ref
        .watch(workerWalletLedgerProvider(workerId))
        .valueOrNull
        ?.wallet;

    if (wallet == null || (!wallet.hasDebt && !wallet.isCashBlocked)) {
      return const SizedBox.shrink();
    }

    final isDanger = wallet.isCashBlocked || wallet.isApproachingLimit;
    final bgColor = isDanger
        ? const Color(0xFFFEF2F2)
        : const Color(0xFFFFFBEB);
    final borderColor = isDanger
        ? const Color(0xFFFECACA)
        : const Color(0xFFFDE68A);
    final accentColor = isDanger
        ? const Color(0xFFDC2626)
        : const Color(0xFFD97706);

    final debtStr = formatRubFromKopeks(wallet.debtKopeks);
    final usagePercent = (wallet.debtUsageRatio * 100).round();

    final String title;
    final String subtitle;

    if (wallet.manualCashBan) {
      title = 'Наличные заказы отключены';
      subtitle = 'Администратор ограничил прием наличных. Нажмите, чтобы открыть кошелек.';
    } else if (wallet.isCashBlocked) {
      title = 'Долг $debtStr — лимит превышен';
      subtitle = 'Наличные заказы приостановлены. Оплатите картой в кошельке для разблокировки.';
    } else {
      title = 'Задолженность по комиссии: $debtStr';
      subtitle =
          'Использовано $usagePercent% лимита. Нажмите, чтобы оплатить картой.';
    }

    return Padding(
      padding: margin,
      child: Material(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => context.push(AppRoutes.workerWallet),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: borderColor, width: 1.2),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    isDanger ? LucideIcons.triangle_alert : LucideIcons.wallet,
                    color: accentColor,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: accentColor,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF334155),
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(LucideIcons.chevron_right, color: accentColor, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
