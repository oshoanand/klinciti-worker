import 'package:flutter/material.dart';

import '../../data/worker_wallet_models.dart' show formatRubFromKopeks;

/// Live preview showing how a wallet top-up is split when the worker has
/// unpaid cash commission debt: debt is deducted first, remainder credits balance.
class WalletTopUpAllocationPreview extends StatelessWidget {
  final int currentBalanceKopeks;
  final int enteredAmountKopeks;

  const WalletTopUpAllocationPreview({
    super.key,
    required this.currentBalanceKopeks,
    required this.enteredAmountKopeks,
  });

  @override
  Widget build(BuildContext context) {
    if (enteredAmountKopeks <= 0 || currentBalanceKopeks >= 0) {
      return const SizedBox.shrink();
    }

    final currentDebtKopeks = -currentBalanceKopeks;
    final debtDeductedKopeks = enteredAmountKopeks < currentDebtKopeks
        ? enteredAmountKopeks
        : currentDebtKopeks;
    final netCreditedKopeks = enteredAmountKopeks - debtDeductedKopeks;
    final projectedBalanceKopeks = currentBalanceKopeks + enteredAmountKopeks;

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          _AllocationRow(
            label: 'Погашение комиссии (долг)',
            value: '−${formatRubFromKopeks(debtDeductedKopeks)}',
            valueColor: const Color(0xFFDC2626),
          ),
          if (netCreditedKopeks > 0) ...[
            const SizedBox(height: 6),
            _AllocationRow(
              label: 'Зачислится на баланс кошелька',
              value: '+${formatRubFromKopeks(netCreditedKopeks)}',
              valueColor: const Color(0xFF059669),
            ),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Divider(height: 1, color: Color(0xFFE2E8F0)),
          ),
          _AllocationRow(
            label: 'Баланс после пополнения',
            value: formatRubFromKopeks(
              projectedBalanceKopeks,
              showPlusSign: projectedBalanceKopeks > 0,
            ),
            valueColor: projectedBalanceKopeks < 0
                ? const Color(0xFFDC2626)
                : const Color(0xFF0F172A),
            isBold: true,
          ),
        ],
      ),
    );
  }
}

class _AllocationRow extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;
  final bool isBold;

  const _AllocationRow({
    required this.label,
    required this.value,
    required this.valueColor,
    this.isBold = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
              color: isBold ? const Color(0xFF0F172A) : const Color(0xFF64748B),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isBold ? FontWeight.w800 : FontWeight.w700,
            color: valueColor,
          ),
        ),
      ],
    );
  }
}
