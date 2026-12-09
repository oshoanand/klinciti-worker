import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../../shared/widgets/global_error_widget.dart';
import '../../wallet/data/worker_wallet_models.dart' show formatRubFromKopeks;
import '../providers/payment_provider.dart';

class WorkerTransactionsScreen extends ConsumerStatefulWidget {
  const WorkerTransactionsScreen({super.key});

  @override
  ConsumerState<WorkerTransactionsScreen> createState() =>
      _WorkerTransactionsScreenState();
}

class _WorkerTransactionsScreenState
    extends ConsumerState<WorkerTransactionsScreen> {
  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceCanvas = Color(0xFFF8FAFC);
  static const Color _borderSubtle = Color(0xFFE2E8F0);

  String _selectedDirection = 'ALL'; // 'ALL' | 'INCOMING' | 'OUTGOING'
  bool _isRefreshing = false;

  static const List<({String id, String label})> _filters = [
    (id: 'ALL', label: 'Все'),
    (id: 'INCOMING', label: 'Поступления'),
    (id: 'OUTGOING', label: 'Списания'),
  ];

  void _handleBack() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.home);
    }
  }

  Future<void> _refresh({bool showLoading = false}) async {
    if (_isRefreshing) return;
    setState(() => _isRefreshing = true);
    try {
      await ref
          .read(workerTransactionsProvider(_selectedDirection).notifier)
          .refresh(showLoading: showLoading);
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final txAsync = ref.watch(workerTransactionsProvider(_selectedDirection));
    final bool isBusy =
        _isRefreshing || txAsync.isLoading || txAsync.isRefreshing;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: _surfaceCanvas,
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 4,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        leading: IconButton(
          tooltip: 'Назад',
          icon: const Icon(LucideIcons.arrow_left, color: _inkPrimary),
          onPressed: _handleBack,
        ),
        title: const Text(
          'Транзакции',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
            color: _inkPrimary,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Обновить',
            onPressed: isBusy ? null : () => _refresh(showLoading: false),
            icon: isBusy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _inkPrimary,
                    ),
                  )
                : const Icon(
                    LucideIcons.refresh_cw,
                    size: 18,
                    color: _inkPrimary,
                  ),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(
        children: [
          // Horizontally scrollable filter bar (All / Incoming / Outgoing)
          Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: _borderSubtle)),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: _filters.map((filter) {
                  final isSelected = _selectedDirection == filter.id;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(filter.label),
                      selected: isSelected,
                      showCheckmark: false,
                      onSelected: (selected) {
                        if (selected && _selectedDirection != filter.id) {
                          setState(() => _selectedDirection = filter.id);
                        }
                      },
                      backgroundColor: const Color(0xFFF1F5F9),
                      selectedColor: _inkPrimary,
                      side: BorderSide.none,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isSelected
                            ? Colors.white
                            : const Color(0xFF475569),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),

          Expanded(
            child: RefreshIndicator(
              color: _inkPrimary,
              onRefresh: () => _refresh(showLoading: false),
              child: txAsync.when(
                loading: () => const Center(
                  child: CircularProgressIndicator(color: _inkPrimary),
                ),
                error: (err, _) {
                  final message = err is ApiException
                      ? err.message
                      : ApiException.fromDioException(err).message;
                  return LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: GlobalErrorWidget(
                          message: message,
                          onRetry: () => _refresh(showLoading: true),
                        ),
                      ),
                    ),
                  );
                },
                data: (paginated) {
                  if (paginated.items.isEmpty) {
                    return LayoutBuilder(
                      builder: (context, constraints) => SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: constraints.maxHeight,
                          ),
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(18),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: _borderSubtle),
                                    ),
                                    child: const Icon(
                                      LucideIcons.arrow_left_right,
                                      size: 36,
                                      color: Color(0xFF94A3B8),
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  const Text(
                                    'Транзакций пока нет',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: _inkPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    'Здесь будет отображаться история ваших выплат и списаний.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: _inkSecondary,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }

                  final loadedCount = paginated.items.length;
                  final displayTotal = paginated.total >= loadedCount
                      ? paginated.total
                      : loadedCount;

                  return ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 28),
                    itemCount: loadedCount + (paginated.hasMore ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == loadedCount) {
                        return Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: OutlinedButton(
                              onPressed: paginated.isLoadingMore
                                  ? null
                                  : () => ref
                                        .read(
                                          workerTransactionsProvider(
                                            _selectedDirection,
                                          ).notifier,
                                        )
                                        .loadMore(),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: _inkPrimary,
                                side: const BorderSide(
                                  color: Color(0xFFCBD5E1),
                                ),
                                backgroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: paginated.isLoadingMore
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: _inkPrimary,
                                      ),
                                    )
                                  : Text(
                                      'Загрузить ещё ($loadedCount из $displayTotal)',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                            ),
                          ),
                        );
                      }

                      final tx = paginated.items[index];
                      final jobId = tx.jobId?.trim();
                      return _TransactionTile(
                        tx: tx,
                        onTap: (jobId != null && jobId.isNotEmpty)
                            ? () =>
                                  context.push('${AppRoutes.jobDetail}/$jobId')
                            : null,
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TransactionTile extends StatelessWidget {
  final WorkerTransactionModel tx;
  final VoidCallback? onTap;

  const _TransactionTile({required this.tx, this.onTap});

  @override
  Widget build(BuildContext context) {
    final isIncoming = tx.isIncoming;
    final accentColor = isIncoming
        ? const Color(0xFF16A34A)
        : const Color(0xFFDC2626);
    final sign = isIncoming ? '+' : '−';
    final amountKopeks = (tx.amount.abs() * 100).round();
    final formattedAmount = '$sign${formatRubFromKopeks(amountKopeks)}';

    final dateStr = tx.createdAt != null
        ? DateFormat('dd.MM.yyyy, HH:mm').format(tx.createdAt!.toLocal())
        : '—';

    final rawJobId = tx.jobId?.trim() ?? '';
    final shortJobId = rawJobId.isEmpty
        ? ''
        : '#${rawJobId.length > 8 ? rawJobId.substring(0, 8) : rawJobId}';

    final hasError =
        tx.errorMessage != null && tx.errorMessage!.trim().isNotEmpty;
    final hasJobDesc =
        tx.jobDescription != null && tx.jobDescription!.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Direction Icon
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: accentColor.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        isIncoming
                            ? LucideIcons.arrow_down_left
                            : LucideIcons.arrow_up_right,
                        size: 20,
                        color: accentColor,
                      ),
                    ),
                    const SizedBox(width: 12),

                    // Title, Job Ref & Date
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tx.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          if (shortJobId.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              hasJobDesc
                                  ? 'Заказ $shortJobId • ${tx.jobDescription!.trim()}'
                                  : 'Заказ $shortJobId',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                          const SizedBox(height: 4),
                          Text(
                            dateStr,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),

                    // Amount & Status Badge
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          formattedAmount,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: accentColor,
                          ),
                        ),
                        const SizedBox(height: 6),
                        _buildStatusBadge(tx.status),
                      ],
                    ),
                  ],
                ),
                if (hasError) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Text(
                      tx.errorMessage!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF991B1B),
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBadge(String status) {
    final Color color;
    final String label;

    switch (status.trim().toUpperCase()) {
      case 'COMPLETED':
      case 'CONFIRMED':
      case 'PAID':
      case 'PAID_OUT':
      case 'CAPTURED':
      case 'SUCCEEDED':
      case 'ACCRUED':
        color = const Color(0xFF0D9488);
        label = 'Выполнено';
        break;
      case 'PROCESSING':
      case 'PENDING':
      case 'AUTHORIZED':
      case 'NEW':
        color = const Color(0xFFD97706);
        label = 'В обработке';
        break;
      case 'CANCELED':
      case 'CANCELLED':
      case 'REVERSED':
        color = const Color(0xFF64748B);
        label = 'Отменено';
        break;
      case 'FAILED':
      case 'REJECTED':
        color = const Color(0xFFDC2626);
        label = 'Ошибка';
        break;
      default:
        color = const Color(0xFF64748B);
        label = status;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
