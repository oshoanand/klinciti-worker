import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../providers/worker_wallet_provider.dart';

class WorkerWalletScreen extends ConsumerStatefulWidget {
  /// Authenticated worker's user ID (UUID)
  final String workerId;

  const WorkerWalletScreen({super.key, required this.workerId});

  @override
  ConsumerState<WorkerWalletScreen> createState() => _WorkerWalletScreenState();
}

class _WorkerWalletScreenState extends ConsumerState<WorkerWalletScreen>
    with WidgetsBindingObserver {
  bool _awaitingBrowserPayment = false;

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

  /// Auto-refresh wallet balance when returning from external bank payment page
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingBrowserPayment) {
      _awaitingBrowserPayment = false;
      ref.invalidate(workerWalletLedgerProvider(widget.workerId));
      ref.invalidate(workerSavedCardsProvider);
    }
  }

  void _handleBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.home);
    }
  }

  String _buildRefCode() {
    final clean = widget.workerId.trim();
    if (clean.isEmpty) return 'KL-WORKER';
    final prefix = clean.length >= 8 ? clean.substring(0, 8) : clean;
    return 'KL-${prefix.toUpperCase()}';
  }

  Future<void> _openCardPaymentSheet(WorkerWalletSnapshot wallet) async {
    final launchedExternal = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _PayDebtByCardSheet(
        workerId: widget.workerId,
        wallet: wallet,
        onShowSbpFallback: () => _showSettlementInstructionsSheet(wallet),
      ),
    );

    if (launchedExternal == true) {
      _awaitingBrowserPayment = true;
    }
  }

  void _showSettlementInstructionsSheet(WorkerWalletSnapshot wallet) {
    final debtStr = formatRubFromKopeks(wallet.debtKopeks);
    final refCode = _buildRefCode();

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE2E8F0),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Оплата по СБП / реквизитам',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Текущая задолженность: $debtStr. Укажите код назначения платежа при переводе, чтобы администратор быстро зачислил оплату.',
                style: const TextStyle(
                  fontSize: 13.5,
                  color: Color(0xFF475569),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Код в комментарии к переводу',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF64748B),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            refCode,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Скопировать код',
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: refCode));
                        Navigator.of(sheetCtx, rootNavigator: true).pop();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Код $refCode скопирован')),
                        );
                      },
                      icon: const Icon(
                        LucideIcons.copy,
                        size: 18,
                        color: Color(0xFF0284C7),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () =>
                      Navigator.of(sheetCtx, rootNavigator: true).pop(),
                  child: const Text('Понятно'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final walletAsync = ref.watch(workerWalletLedgerProvider(widget.workerId));
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(LucideIcons.arrow_left, color: Color(0xFF0F172A)),
          onPressed: () => _handleBack(context),
        ),
        title: const Text(
          'Кошелек и комиссии',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: Color(0xFF0F172A),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Обновить',
            icon: const Icon(
              LucideIcons.refresh_cw,
              size: 18,
              color: Color(0xFF0F172A),
            ),
            onPressed: () {
              ref.invalidate(workerWalletLedgerProvider(widget.workerId));
              ref.invalidate(workerSavedCardsProvider);
            },
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: Colors.grey.shade200),
        ),
      ),
      body: RefreshIndicator(
        color: const Color(0xFF0F172A),
        onRefresh: () async {
          ref.invalidate(workerWalletLedgerProvider(widget.workerId));
          try {
            await ref.read(workerWalletLedgerProvider(widget.workerId).future);
          } catch (_) {}
        },
        child: walletAsync.when(
          loading: () => const Center(
            child: CircularProgressIndicator(color: Color(0xFF0F172A)),
          ),
          error: (err, _) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              const SizedBox(height: 120),
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      LucideIcons.circle_alert,
                      color: Colors.red,
                      size: 40,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      err is ApiException
                          ? err.message
                          : 'Не удалось загрузить кошелек',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 14),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0F172A),
                      ),
                      onPressed: () => ref.invalidate(
                        workerWalletLedgerProvider(widget.workerId),
                      ),
                      child: const Text('Повторить'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          data: (data) {
            final wallet = data.wallet;
            final entries = data.entries;

            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 24),
              children: [
                _buildBalanceHeroCard(wallet),
                if (wallet.isCashBlocked || wallet.hasDebt) ...[
                  const SizedBox(height: 14),
                  _buildDebtAlertCard(wallet),
                ],
                const SizedBox(height: 22),
                const Text(
                  'История операций',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 10),
                if (entries.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: const Text(
                      'Операций по кошельку пока нет. Здесь будут отображаться комиссии за наличные заказы и пополнения.',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: Color(0xFF64748B),
                        height: 1.4,
                      ),
                    ),
                  )
                else
                  ...entries.map((entry) => _LedgerEntryTile(entry: entry)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildBalanceHeroCard(WorkerWalletSnapshot wallet) {
    final isBlocked = wallet.isCashBlocked;
    final statusColor = isBlocked
        ? const Color(0xFFDC2626)
        : wallet.isApproachingLimit
        ? const Color(0xFFD97706)
        : const Color(0xFF059669);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Баланс кошелька',
                style: TextStyle(fontSize: 13.5, color: Color(0xFF94A3B8)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isBlocked ? LucideIcons.ban : LucideIcons.circle_check,
                      size: 13,
                      color: statusColor,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      isBlocked
                          ? 'Наличные заблокированы'
                          : 'Наличные доступны',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            formatRubFromKopeks(wallet.balanceKopeks),
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: wallet.hasDebt ? const Color(0xFFFCA5A5) : Colors.white,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Задолженность: ${formatRubFromKopeks(wallet.debtKopeks)}',
                style: const TextStyle(fontSize: 12, color: Color(0xFFCBD5E1)),
              ),
              Text(
                'Лимит: ${formatRubFromKopeks(wallet.debtCapKopeks)}',
                style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: wallet.debtUsageRatio,
              minHeight: 7,
              backgroundColor: Colors.white.withValues(alpha: 0.14),
              color: statusColor,
            ),
          ),
          if (!isBlocked) ...[
            const SizedBox(height: 8),
            Text(
              'Доступный запас до блокировки: ${formatRubFromKopeks(wallet.remainingCashHeadroomKopeks)}',
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
            ),
          ],
          if (wallet.hasDebt) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF0F172A),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () => _openCardPaymentSheet(wallet),
                icon: const Icon(LucideIcons.credit_card, size: 17),
                label: Text(
                  'Оплатить картой (${formatRubFromKopeks(wallet.debtKopeks)})',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDebtAlertCard(WorkerWalletSnapshot wallet) {
    final isBlocked = wallet.isCashBlocked;
    final bg = isBlocked ? const Color(0xFFFEF2F2) : const Color(0xFFFFFBEB);
    final border = isBlocked
        ? const Color(0xFFFECACA)
        : const Color(0xFFFDE68A);
    final fg = isBlocked ? const Color(0xFF991B1B) : const Color(0xFF92400E);

    final blockedSince = wallet.debtBlockedAt != null
        ? ' (с ${DateFormat('dd.MM.yyyy HH:mm').format(wallet.debtBlockedAt!.toLocal())})'
        : '';

    final message = wallet.manualCashBan
        ? 'Прием наличных заказов ограничен администратором. Обратитесь в поддержку.'
        : isBlocked
        ? 'Достигнут лимит задолженности (${formatRubFromKopeks(wallet.debtCapKopeks)})$blockedSince. Погасите комиссию, чтобы снова принимать наличные заказы.'
        : 'У вас есть задолженность по комиссии ${formatRubFromKopeks(wallet.debtKopeks)}. Погасите ее заранее, чтобы избежать блокировки наличных заказов.';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(LucideIcons.triangle_alert, size: 19, color: fg),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(fontSize: 13, color: fg, height: 1.35),
                ),
              ),
            ],
          ),
          if (wallet.manualCashBan) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: fg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => context.push(AppRoutes.support),
                icon: const Icon(LucideIcons.message_square, size: 16),
                label: const Text('Написать в поддержку'),
              ),
            ),
          ] else if (wallet.hasDebt) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: fg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => _openCardPaymentSheet(wallet),
                    icon: const Icon(LucideIcons.credit_card, size: 16),
                    label: const Text('Оплатить картой'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: fg,
                    side: BorderSide(color: fg.withValues(alpha: 0.4)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () => _showSettlementInstructionsSheet(wallet),
                  child: const Text('СБП'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PayDebtByCardSheet extends ConsumerStatefulWidget {
  final String workerId;
  final WorkerWalletSnapshot wallet;
  final VoidCallback onShowSbpFallback;

  const _PayDebtByCardSheet({
    required this.workerId,
    required this.wallet,
    required this.onShowSbpFallback,
  });

  @override
  ConsumerState<_PayDebtByCardSheet> createState() =>
      _PayDebtByCardSheetState();
}

class _PayDebtByCardSheetState extends ConsumerState<_PayDebtByCardSheet> {
  static const String _newCardOption = '__NEW_CARD__';

  late final TextEditingController _amountCtrl;
  String _selectedCardOption = _newCardOption;
  bool _hasInitializedSelection = false;
  bool _saveNewCard = true;
  String? _amountError;

  @override
  void initState() {
    super.initState();
    final rub = widget.wallet.debtKopeks / 100;
    _amountCtrl = TextEditingController(
      text: widget.wallet.debtKopeks % 100 == 0
          ? rub.toStringAsFixed(0)
          : rub.toStringAsFixed(2),
    );
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  int? _parseAmountKopeks() {
    final normalized = _amountCtrl.text
        .replaceAll(' ', '')
        .replaceAll(',', '.')
        .trim();
    final rub = double.tryParse(normalized);
    if (rub == null || rub <= 0) return null;
    return (rub * 100).round();
  }

  Future<void> _submitPayment() async {
    final kopeks = _parseAmountKopeks();
    if (kopeks == null || kopeks < 100) {
      setState(() => _amountError = 'Минимальная сумма оплаты — 1 ₽');
      return;
    }
    if (kopeks > widget.wallet.debtKopeks) {
      setState(
        () => _amountError =
            'Сумма не может превышать долг (${formatRubFromKopeks(widget.wallet.debtKopeks)})',
      );
      return;
    }

    setState(() => _amountError = null);

    final isNewCard = _selectedCardOption == _newCardOption;

    try {
      final result = await ref
          .read(workerDebtPaymentProvider.notifier)
          .payDebt(
            workerId: widget.workerId,
            amountKopeks: kopeks,
            cardId: isNewCard ? null : _selectedCardOption,
            saveCard: isNewCard && _saveNewCard,
          );

      if (!mounted) return;

      if (result.requiresBrowserRedirect) {
        final uri = Uri.tryParse(result.paymentUrl!);
        if (uri == null) {
          throw ApiException('Некорректная ссылка на страницу оплаты');
        }
        Navigator.of(context, rootNavigator: true).pop(true);
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }

      Navigator.of(context, rootNavigator: true).pop(false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.message),
          backgroundColor: const Color(0xFF059669),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: Colors.red),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Не удалось провести оплату: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cardsAsync = ref.watch(workerSavedCardsProvider);
    final isSubmitting = ref.watch(workerDebtPaymentProvider);

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 14,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE2E8F0),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Оплата комиссии картой',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 14),

              // Amount Input
              TextField(
                controller: _amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) {
                  if (_amountError != null) {
                    setState(() => _amountError = null);
                  }
                },
                decoration: InputDecoration(
                  labelText: 'Сумма к оплате (₽)',
                  errorText: _amountError,
                  suffixText: '₽',
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              const Text(
                'Способ оплаты',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 8),

              // Linked Bank Cards List + New Card Option
              cardsAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
                error: (_, __) => _buildNewCardTile(),
                data: (cards) {
                  if (!_hasInitializedSelection) {
                    _hasInitializedSelection = true;
                    if (cards.isNotEmpty) {
                      final defaultCard = cards.firstWhere(
                        (c) => c.isDefault,
                        orElse: () => cards.first,
                      );
                      _selectedCardOption = defaultCard.cardId;
                    }
                  }

                  return Column(
                    children: [
                      ...cards.map((card) {
                        final selected = _selectedCardOption == card.cardId;
                        return _CardOptionTile(
                          title: card.displayPan,
                          subtitle: card.expDate != null
                              ? 'Привязанная карта • до ${card.expDate}'
                              : 'Привязанная банковская карта',
                          icon: LucideIcons.credit_card,
                          selected: selected,
                          onTap: () =>
                              setState(() => _selectedCardOption = card.cardId),
                        );
                      }),
                      _buildNewCardTile(),
                    ],
                  );
                },
              ),

              if (_selectedCardOption == _newCardOption) ...[
                const SizedBox(height: 4),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _saveNewCard,
                  onChanged: (v) => setState(() => _saveNewCard = v ?? true),
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'Сохранить карту для следующих оплат',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ],

              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  onPressed: isSubmitting ? null : _submitPayment,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: isSubmitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(LucideIcons.shield_check, size: 18),
                  label: Text(
                    isSubmitting
                        ? 'Переход к оплате...'
                        : 'Оплатить ${_amountCtrl.text.trim()} ₽',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  onPressed: () {
                    Navigator.of(context, rootNavigator: true).pop(false);
                    widget.onShowSbpFallback();
                  },
                  child: const Text(
                    'Или перевести по СБП / реквизитам',
                    style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNewCardTile() {
    return _CardOptionTile(
      title: 'Новая банковская карта',
      subtitle: 'Откроется защищенная страница оплаты банка',
      icon: LucideIcons.plus,
      selected: _selectedCardOption == _newCardOption,
      onTap: () => setState(() => _selectedCardOption = _newCardOption),
    );
  }
}

class _CardOptionTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _CardOptionTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFFF8FAFC) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: selected ? const Color(0xFF0F172A) : const Color(0xFFE2E8F0),
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: const Color(0xFF0F172A)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                color: selected
                    ? const Color(0xFF0F172A)
                    : const Color(0xFF94A3B8),
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LedgerEntryTile extends StatelessWidget {
  final WorkerLedgerEntry entry;

  const _LedgerEntryTile({required this.entry});

  @override
  Widget build(BuildContext context) {
    final isCredit = entry.isCredit;
    final dateStr = entry.createdAt != null
        ? DateFormat('dd.MM.yyyy HH:mm').format(entry.createdAt!.toLocal())
        : '—';
    final shortJobId = entry.jobId != null && entry.jobId!.isNotEmpty
        ? (entry.jobId!.length > 8
              ? entry.jobId!.substring(0, 8)
              : entry.jobId!)
        : null;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: isCredit
                  ? const Color(0xFFECFDF5)
                  : const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isCredit
                  ? LucideIcons.arrow_down_left
                  : LucideIcons.arrow_up_right,
              size: 18,
              color: isCredit
                  ? const Color(0xFF059669)
                  : const Color(0xFFDC2626),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.displayTitle,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                  ),
                ),
                if (entry.note != null && entry.note!.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    entry.note!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  [
                    dateStr,
                    if (shortJobId != null) 'Заказ #$shortJobId',
                    'Баланс: ${formatRubFromKopeks(entry.balanceAfterKopeks)}',
                  ].join(' • '),
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFF94A3B8),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatRubFromKopeks(entry.amountKopeks, showPlusSign: true),
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: isCredit
                  ? const Color(0xFF059669)
                  : const Color(0xFFDC2626),
            ),
          ),
        ],
      ),
    );
  }
}
