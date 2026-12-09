import 'dart:async';
import 'dart:math';
import 'dart:ui' show FontFeature;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../../shared/widgets/global_error_widget.dart';
import '../../payments/providers/payment_provider.dart'
    show
        HeldPayoutDeal,
        LinkedCardModel,
        PayoutCardSummary,
        WorkerCardPurpose,
        WorkerPayoutWallet,
        linkedCardsByPurposeProvider,
        linkedCardsProvider,
        paymentMutationProvider,
        workerPayoutWalletProvider;
import '../providers/worker_wallet_provider.dart';
import 'widgets/wallet_topup_preview.dart';

enum _WalletSheetAction { launchedBrowser, openSbp, completed }

/// Strict string-to-kopeks parser to avoid binary floating-point rounding drift.
int? _parseRublesToKopeks(String rawInput) {
  final normalized = rawInput
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll(',', '.')
      .trim();
  if (normalized.isEmpty) return null;

  final match = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(normalized);
  if (match == null) return null;

  final wholeRubles = int.tryParse(match.group(1)!);
  if (wholeRubles == null) return null;

  final fracStr = match.group(2) ?? '';
  final kopeksPart = fracStr.isEmpty
      ? 0
      : int.tryParse(fracStr.padRight(2, '0'));
  if (kopeksPart == null) return null;

  final total = wholeRubles * 100 + kopeksPart;
  return total > 0 ? total : null;
}

/// Validates bank redirect URLs (strict HTTPS in release builds) and launches externally.
Future<void> _launchSecureBankUrl(String? rawUrl) async {
  final trimmed = (rawUrl ?? '').trim();
  final uri = Uri.tryParse(trimmed);
  final bool hasAllowedScheme =
      uri != null &&
      uri.hasAuthority &&
      (uri.scheme == 'https' || (kDebugMode && uri.scheme == 'http'));

  if (!hasAllowedScheme) {
    throw ApiException(
      'Некорректная или небезопасная ссылка на страницу банка',
    );
  }

  final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!launched) {
    throw ApiException(
      'Не удалось открыть браузер для перехода на страницу банка',
    );
  }
}

class WorkerWalletScreen extends ConsumerStatefulWidget {
  /// Authenticated worker's user ID (UUID)
  final String workerId;

  const WorkerWalletScreen({super.key, required this.workerId});

  @override
  ConsumerState<WorkerWalletScreen> createState() => _WorkerWalletScreenState();
}

class _WorkerWalletScreenState extends ConsumerState<WorkerWalletScreen>
    with WidgetsBindingObserver {
  static const int _recentLedgerLimit = 5;

  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceCanvas = Color(0xFFF8FAFC);
  static const Color _borderSubtle = Color(0xFFE2E8F0);

  bool _awaitingBrowserPayment = false;
  bool _isSheetOpen = false;
  final List<Timer> _syncTimers = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _cancelSyncTimers();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _cancelSyncTimers() {
    for (final timer in _syncTimers) {
      timer.cancel();
    }
    _syncTimers.clear();
  }

  /// Auto-refreshes commission wallet, nominal payout wallet, and linked cards
  /// on return from T-Bank 3-DS, with 2s and 5s catch-up syncs for async webhooks.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingBrowserPayment) {
      _awaitingBrowserPayment = false;
      _invalidateWalletAndCards();

      _cancelSyncTimers();
      for (final delaySeconds in const [2, 5]) {
        _syncTimers.add(
          Timer(Duration(seconds: delaySeconds), () {
            if (!mounted) return;
            _invalidateWalletAndCards();
          }),
        );
      }
    }
  }

  void _invalidateWalletAndCards() {
    ref.invalidate(workerWalletLedgerProvider(widget.workerId));
    ref.invalidate(workerPayoutWalletProvider);
    ref.invalidate(linkedCardsProvider);
    ref.invalidate(linkedCardsByPurposeProvider);
  }

  void _handleBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.home);
    }
  }

  Future<void> _refreshWallet() async {
    ref.invalidate(linkedCardsProvider);
    ref.invalidate(linkedCardsByPurposeProvider);
    await Future.wait([
      ref
          .refresh(workerWalletLedgerProvider(widget.workerId).future)
          .then((_) {})
          .catchError((_) {}),
      ref
          .refresh(workerPayoutWalletProvider.future)
          .then((_) {})
          .catchError((_) {}),
    ]);
  }

  String _buildRefCode() {
    final clean = widget.workerId.trim();
    if (clean.isEmpty) return 'KL-WORKER';
    final prefix = clean.length >= 8 ? clean.substring(0, 8) : clean;
    return 'KL-${prefix.toUpperCase()}';
  }

  Future<void> _linkPayoutCardDirectly() async {
    if (ref.read(paymentMutationProvider)) return;
    final messenger = ScaffoldMessenger.of(context);

    try {
      final result = await ref
          .read(paymentMutationProvider.notifier)
          .initiateCardLinking(purpose: WorkerCardPurpose.payout);

      await _launchSecureBankUrl(result.paymentUrl);
      _awaitingBrowserPayment = true;
    } on ApiException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Не удалось начать привязку карты для выплат. Попробуйте позже.',
          ),
          backgroundColor: Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openPayoutWithdrawSheet(WorkerPayoutWallet payoutWallet) async {
    if (_isSheetOpen) return;
    _isSheetOpen = true;

    // Sync latest E2C payout cards & held deals before opening modal
    ref.invalidate(workerPayoutWalletProvider);

    _WalletSheetAction? outcome;
    try {
      outcome = await showModalBottomSheet<_WalletSheetAction>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) => _PayoutWithdrawSheet(initialWallet: payoutWallet),
      );
    } finally {
      _isSheetOpen = false;
    }

    if (!mounted) return;

    if (outcome == _WalletSheetAction.launchedBrowser) {
      _awaitingBrowserPayment = true;
    } else if (outcome == _WalletSheetAction.completed) {
      _invalidateWalletAndCards();
    }
  }

  Future<void> _openWalletTopUpSheet(WorkerWalletSnapshot wallet) async {
    if (_isSheetOpen) return;
    _isSheetOpen = true;

    ref.invalidate(linkedCardsProvider);

    _WalletSheetAction? outcome;
    try {
      outcome = await showModalBottomSheet<_WalletSheetAction>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) =>
            _WalletTopUpSheet(workerId: widget.workerId, wallet: wallet),
      );
    } finally {
      _isSheetOpen = false;
    }

    if (!mounted) return;

    if (outcome == _WalletSheetAction.launchedBrowser) {
      _awaitingBrowserPayment = true;
    } else if (outcome == _WalletSheetAction.completed) {
      _invalidateWalletAndCards();
    } else if (outcome == _WalletSheetAction.openSbp) {
      await _showSettlementInstructionsSheet(wallet);
    }
  }

  Future<void> _openFullLedgerSheet(List<WorkerLedgerEntry> entries) async {
    if (_isSheetOpen || entries.isEmpty) return;
    _isSheetOpen = true;

    try {
      await showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          minChildSize: 0.45,
          maxChildSize: 0.94,
          builder: (sheetCtx, scrollController) => SafeArea(
            top: false,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _borderSubtle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'История операций (${entries.length})',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: _inkPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Закрыть',
                        onPressed: () =>
                            Navigator.of(sheetCtx, rootNavigator: true).pop(),
                        icon: const Icon(LucideIcons.x, size: 20),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: _borderSubtle),
                Expanded(
                  child: ListView.builder(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                    itemCount: entries.length,
                    itemBuilder: (_, index) =>
                        _LedgerEntryTile(entry: entries[index]),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      _isSheetOpen = false;
    }
  }

  Future<void> _showSettlementInstructionsSheet(
    WorkerWalletSnapshot wallet,
  ) async {
    if (_isSheetOpen) return;
    _isSheetOpen = true;

    final debtStr = formatRubFromKopeks(wallet.debtKopeks);
    final refCode = _buildRefCode();
    final descriptionText = wallet.hasDebt
        ? 'Текущая задолженность: $debtStr. Укажите код назначения платежа при переводе, чтобы администратор быстро зачислил оплату.'
        : 'Укажите код назначения платежа в комментарии к переводу по СБП или реквизитам, чтобы средства были зачислены на ваш кошелёк.';

    try {
      await showModalBottomSheet<void>(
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
                      color: _borderSubtle,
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
                    color: _inkPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  descriptionText,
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
                    color: _surfaceCanvas,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _borderSubtle),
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
                                color: _inkSecondary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              refCode,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: _inkPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Скопировать код',
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: refCode));
                          if (sheetCtx.mounted) {
                            Navigator.of(sheetCtx, rootNavigator: true).pop();
                          }
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Код $refCode скопирован'),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          }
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
                      backgroundColor: _inkPrimary,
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
    } finally {
      _isSheetOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final walletAsync = ref.watch(workerWalletLedgerProvider(widget.workerId));
    final payoutWalletAsync = ref.watch(workerPayoutWalletProvider);
    final isMutating = ref.watch(paymentMutationProvider);
    final isBusyRefreshing =
        walletAsync.isRefreshing ||
        walletAsync.isLoading ||
        payoutWalletAsync.isRefreshing;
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
          onPressed: () => _handleBack(context),
        ),
        title: const Text(
          'Кошелёк и выплаты',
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
            onPressed: isBusyRefreshing ? null : _refreshWallet,
            icon: isBusyRefreshing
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
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: _borderSubtle),
        ),
      ),
      body: RefreshIndicator(
        color: _inkPrimary,
        onRefresh: _refreshWallet,
        child: walletAsync.when(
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
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: GlobalErrorWidget(
                    message: message,
                    onRetry: _refreshWallet,
                  ),
                ),
              ),
            );
          },
          data: (data) {
            final wallet = data.wallet;
            final allEntries = data.entries;
            final recentEntries = allEntries.take(_recentLedgerLimit).toList();
            final hasMoreEntries = allEntries.length > _recentLedgerLimit;
            final payoutWallet = payoutWalletAsync.valueOrNull;

            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 24),
              children: [
                _buildBalanceHeroCard(wallet),
                if (payoutWallet != null) ...[
                  const SizedBox(height: 14),
                  _NominalPayoutWalletCard(
                    payoutWallet: payoutWallet,
                    isBusy: isMutating,
                    onLinkPayoutCard: _linkPayoutCardDirectly,
                    onWithdrawTap: () => _openPayoutWithdrawSheet(payoutWallet),
                  ),
                ],
                if (wallet.isCashBlocked || wallet.hasDebt) ...[
                  const SizedBox(height: 14),
                  _buildDebtAlertCard(wallet),
                ],
                const SizedBox(height: 22),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Последние операции',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: _inkPrimary,
                        ),
                      ),
                    ),
                    if (hasMoreEntries)
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _openFullLedgerSheet(allEntries),
                        child: Text(
                          'Все (${allEntries.length})',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0284C7),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                if (recentEntries.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: _borderSubtle),
                    ),
                    child: const Text(
                      'Операций по кошельку пока нет. Здесь будут отображаться последние 5 операций: комиссии за наличные заказы и пополнения.',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: _inkSecondary,
                        height: 1.4,
                      ),
                    ),
                  )
                else ...[
                  ...recentEntries.map(
                    (entry) => _LedgerEntryTile(entry: entry),
                  ),
                  if (hasMoreEntries)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _inkPrimary,
                            backgroundColor: Colors.white,
                            side: const BorderSide(color: _borderSubtle),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () => _openFullLedgerSheet(allEntries),
                          child: Text(
                            'Показать все операции (${allEntries.length})',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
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
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.14),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Баланс кошелька',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, color: Color(0xFF94A3B8)),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Container(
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
                      Flexible(
                        child: Text(
                          isBlocked
                              ? 'Наличные заблокированы'
                              : 'Наличные доступны',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: statusColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatRubFromKopeks(wallet.balanceKopeks),
              maxLines: 1,
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: wallet.hasDebt ? const Color(0xFFFCA5A5) : Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Задолженность: ${formatRubFromKopeks(wallet.debtKopeks)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFCBD5E1),
                  ),
                ),
              ),
              const SizedBox(width: 8),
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
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: _inkPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: () => _openWalletTopUpSheet(wallet),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: Text(
                wallet.hasDebt
                    ? 'Пополнить кошелёк (долг ${formatRubFromKopeks(wallet.debtKopeks)})'
                    : 'Пополнить кошелёк',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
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

    final bool isOverCap =
        wallet.debtCapKopeks > 0 && wallet.debtKopeks >= wallet.debtCapKopeks;

    final String message;
    if (wallet.manualCashBan) {
      message = 'Приём наличных заказов ограничен администратором. Обратитесь в поддержку.';
    } else if (isBlocked && !wallet.hasDebt) {
      message =
          'Приём наличных заказов временно приостановлен$blockedSince и ожидает разблокировки администратором.';
    } else if (isBlocked && isOverCap) {
      message =
          'Достигнут лимит задолженности (${formatRubFromKopeks(wallet.debtCapKopeks)})$blockedSince. Пополните кошелёк, чтобы погасить комиссию и снова принимать наличные заказы.';
    } else if (isBlocked) {
      message =
          'Приём наличных приостановлен из-за просроченной комиссии (${formatRubFromKopeks(wallet.debtKopeks)})$blockedSince. Пополните кошелёк для снятия ограничения.';
    } else {
      message =
          'У вас есть задолженность по комиссии ${formatRubFromKopeks(wallet.debtKopeks)}. При пополнении кошелька или выводе выплат комиссия спишется автоматически.';
    }

    final bool needsSupport =
        wallet.manualCashBan || (isBlocked && !wallet.hasDebt);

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
          if (needsSupport) ...[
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
                    onPressed: () => _openWalletTopUpSheet(wallet),
                    icon: const Icon(LucideIcons.credit_card, size: 16),
                    label: const Text(
                      'Пополнить картой',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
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

// ============================================================
// NOMINAL ACCOUNT SAFE DEAL PAYOUTS CARD
// ============================================================
class _NominalPayoutWalletCard extends StatelessWidget {
  final WorkerPayoutWallet payoutWallet;
  final bool isBusy;
  final VoidCallback onLinkPayoutCard;
  final VoidCallback onWithdrawTap;

  const _NominalPayoutWalletCard({
    required this.payoutWallet,
    required this.isBusy,
    required this.onLinkPayoutCard,
    required this.onWithdrawTap,
  });

  @override
  Widget build(BuildContext context) {
    final hasAvailable = payoutWallet.hasAvailableFunds;
    final hasProcessing = payoutWallet.hasProcessingFunds;
    final hasCard = payoutWallet.hasActivePayoutCard;
    final defaultCard = payoutWallet.defaultPayoutCard;
    final canWithdrawNow =
        hasAvailable && (hasCard || payoutWallet.isFullyAbsorbedByDebt);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: hasAvailable
              ? const Color(0xFFA7F3D0)
              : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  LucideIcons.wallet,
                  size: 18,
                  color: Color(0xFF059669),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Выплаты по заказам (Безопасная сделка)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      hasCard && defaultCard != null
                          ? 'Карта выплат: ${defaultCard.displayPan}'
                          : 'Карта для получения выплат не привязана',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: hasCard
                            ? const Color(0xFF64748B)
                            : const Color(0xFFD97706),
                        fontWeight: hasCard ? FontWeight.w400 : FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (hasAvailable || hasProcessing) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Доступно к выводу',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        formatRubFromKopeks(payoutWallet.availableKopeks),
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          fontFeatures: [FontFeature.tabularFigures()],
                          color: Color(0xFF059669),
                        ),
                      ),
                    ],
                  ),
                ),
                if (hasProcessing)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text(
                          'В обработке',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        Text(
                          formatRubFromKopeks(payoutWallet.processingKopeks),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          if (hasAvailable && payoutWallet.estimatedDebtOffsetKopeks > 0) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                children: [
                  _MiniBreakdownRow(
                    label: 'Зачёт долга по комиссии',
                    value:
                        '−${formatRubFromKopeks(payoutWallet.estimatedDebtOffsetKopeks)}',
                    valueColor: const Color(0xFFDC2626),
                  ),
                  const SizedBox(height: 4),
                  _MiniBreakdownRow(
                    label: 'К зачислению на карту',
                    value: formatRubFromKopeks(
                      payoutWallet.estimatedNetWithdrawKopeks,
                    ),
                    valueColor: const Color(0xFF0F172A),
                    isBold: true,
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          if (canWithdrawNow)
            SizedBox(
              width: double.infinity,
              height: 44,
              child: FilledButton.icon(
                onPressed: isBusy ? null : onWithdrawTap,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(LucideIcons.arrow_up_right, size: 17),
                label: Text(
                  payoutWallet.isFullyAbsorbedByDebt
                      ? 'Зачесть в счёт долга (${formatRubFromKopeks(payoutWallet.availableKopeks)})'
                      : 'Вывести на карту (${formatRubFromKopeks(payoutWallet.estimatedNetWithdrawKopeks)})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            )
          else if (!hasCard)
            SizedBox(
              width: double.infinity,
              height: 44,
              child: OutlinedButton.icon(
                onPressed: isBusy ? null : onLinkPayoutCard,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0F172A),
                  side: const BorderSide(color: Color(0xFF0F172A)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(LucideIcons.credit_card, size: 16),
                label: Text(
                  hasAvailable
                      ? 'Привязать карту для вывода ${formatRubFromKopeks(payoutWallet.estimatedNetWithdrawKopeks)}'
                      : 'Привязать карту для получения выплат',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            )
          else
            const Text(
              'Средства за онлайн-заказы автоматически переводятся на вашу основную карту выплат.',
              style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
        ],
      ),
    );
  }
}

class _MiniBreakdownRow extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;
  final bool isBold;

  const _MiniBreakdownRow({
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
              fontSize: 12,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
              color: isBold ? const Color(0xFF0F172A) : const Color(0xFF64748B),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: isBold ? FontWeight.w800 : FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: valueColor,
          ),
        ),
      ],
    );
  }
}

// ============================================================
// NOMINAL ACCOUNT PAYOUT WITHDRAWAL BOTTOM SHEET
// ============================================================
class _PayoutWithdrawSheet extends ConsumerStatefulWidget {
  final WorkerPayoutWallet initialWallet;

  const _PayoutWithdrawSheet({required this.initialWallet});

  @override
  ConsumerState<_PayoutWithdrawSheet> createState() =>
      _PayoutWithdrawSheetState();
}

class _PayoutWithdrawSheetState extends ConsumerState<_PayoutWithdrawSheet> {
  String? _selectedPayoutCardId;
  bool _hasInitializedSelection = false;
  bool _isSubmittingLocal = false;

  Future<void> _handleLinkNewPayoutCard() async {
    if (_isSubmittingLocal) return;
    setState(() => _isSubmittingLocal = true);
    final messenger = ScaffoldMessenger.of(context);

    try {
      final result = await ref
          .read(paymentMutationProvider.notifier)
          .initiateCardLinking(purpose: WorkerCardPurpose.payout);

      if (!mounted) return;
      await _launchSecureBankUrl(result.paymentUrl);

      if (mounted) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).pop(_WalletSheetAction.launchedBrowser);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Не удалось начать привязку карты для выплат. Попробуйте позже.',
          ),
          backgroundColor: Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _isSubmittingLocal = false);
    }
  }

  Future<void> _submitWithdraw(WorkerPayoutWallet payoutWallet) async {
    if (_isSubmittingLocal) return;

    final needsCard = !payoutWallet.isFullyAbsorbedByDebt;
    if (needsCard &&
        (_selectedPayoutCardId == null || _selectedPayoutCardId!.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Выберите или привяжите карту для получения выплат'),
          backgroundColor: Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _isSubmittingLocal = true);
    final messenger = ScaffoldMessenger.of(context);

    try {
      final result = await ref
          .read(paymentMutationProvider.notifier)
          .withdrawNominalPayouts(
            cardId: needsCard ? _selectedPayoutCardId : null,
          );

      if (!mounted) return;
      Navigator.of(
        context,
        rootNavigator: true,
      ).pop(_WalletSheetAction.completed);

      messenger.showSnackBar(
        SnackBar(
          content: Text(result.message),
          backgroundColor: result.hasFailures
              ? const Color(0xFFD97706)
              : const Color(0xFF059669),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Не удалось выполнить вывод средств. Попробуйте позже.',
          ),
          backgroundColor: Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _isSubmittingLocal = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final liveAsync = ref.watch(workerPayoutWalletProvider);
    final payoutWallet = liveAsync.valueOrNull ?? widget.initialWallet;
    final isBusy = _isSubmittingLocal || ref.watch(paymentMutationProvider);
    final cards = payoutWallet.payoutCards;

    if (!_hasInitializedSelection && cards.isNotEmpty) {
      _hasInitializedSelection = true;
      _selectedPayoutCardId =
          payoutWallet.defaultPayoutCard?.id ?? cards.first.id;
    } else if (_selectedPayoutCardId != null &&
        cards.isNotEmpty &&
        !cards.any((c) => c.id == _selectedPayoutCardId)) {
      _selectedPayoutCardId = cards.first.id;
    }

    final needsCard = !payoutWallet.isFullyAbsorbedByDebt;
    final canSubmit =
        !isBusy &&
        payoutWallet.hasAvailableFunds &&
        (!needsCard ||
            (_selectedPayoutCardId != null &&
                _selectedPayoutCardId!.isNotEmpty));

    return PopScope(
      canPop: !isBusy,
      child: SafeArea(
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
                  'Вывод средств на карту',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 12),

                // Breakdown Box
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    children: [
                      _MiniBreakdownRow(
                        label:
                            'Накоплено по заказам (${payoutWallet.heldDealsCount})',
                        value: formatRubFromKopeks(
                          payoutWallet.availableKopeks,
                        ),
                        valueColor: const Color(0xFF0F172A),
                      ),
                      if (payoutWallet.estimatedDebtOffsetKopeks > 0) ...[
                        const SizedBox(height: 6),
                        _MiniBreakdownRow(
                          label: 'Погашение задолженности по комиссии',
                          value:
                              '−${formatRubFromKopeks(payoutWallet.estimatedDebtOffsetKopeks)}',
                          valueColor: const Color(0xFFDC2626),
                        ),
                      ],
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Divider(height: 1, color: Color(0xFFE2E8F0)),
                      ),
                      _MiniBreakdownRow(
                        label: needsCard
                            ? 'К перечислению на карту'
                            : 'Будет зачтено в счёт долга',
                        value: formatRubFromKopeks(
                          needsCard
                              ? payoutWallet.estimatedNetWithdrawKopeks
                              : payoutWallet.estimatedDebtOffsetKopeks,
                        ),
                        valueColor: const Color(0xFF059669),
                        isBold: true,
                      ),
                    ],
                  ),
                ),

                if (payoutWallet.heldDeals.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'Заказы к выводу',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF475569),
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...payoutWallet.heldDeals
                      .take(5)
                      .map((deal) => _HeldDealRow(deal: deal)),
                ],

                if (needsCard) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Карта для получения выплат',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: isBusy ? null : _handleLinkNewPayoutCard,
                        icon: const Icon(LucideIcons.plus, size: 14),
                        label: const Text(
                          'Новая карта',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (cards.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFFDE68A)),
                      ),
                      child: const Text(
                        'Привяжите карту российского банка для получения выплат (E2C). Средства хранятся на номинальном счёте Т-Банка и переведутся сразу после привязки.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF92400E),
                          height: 1.35,
                        ),
                      ),
                    )
                  else
                    ...cards.map(
                      (card) => _CardOptionTile(
                        title: card.displayPan,
                        subtitle: card.subtitle,
                        badgeText: card.isDefault ? 'Основная' : null,
                        icon: LucideIcons.credit_card,
                        selected: _selectedPayoutCardId == card.id,
                        onTap: isBusy
                            ? null
                            : () => setState(
                                () => _selectedPayoutCardId = card.id,
                              ),
                      ),
                    ),
                ],

                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton.icon(
                    onPressed: canSubmit
                        ? () => _submitWithdraw(payoutWallet)
                        : (needsCard && cards.isEmpty && !isBusy
                              ? _handleLinkNewPayoutCard
                              : null),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: isBusy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            needsCard && cards.isEmpty
                                ? LucideIcons.credit_card
                                : LucideIcons.shield_check,
                            size: 18,
                          ),
                    label: Text(
                      isBusy
                          ? 'Выполняем перевод...'
                          : needsCard && cards.isEmpty
                          ? 'Привязать карту для выплат'
                          : needsCard
                          ? 'Вывести ${formatRubFromKopeks(payoutWallet.estimatedNetWithdrawKopeks)}'
                          : 'Подтвердить зачёт долга',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeldDealRow extends StatelessWidget {
  final HeldPayoutDeal deal;

  const _HeldDealRow({required this.deal});

  @override
  Widget build(BuildContext context) {
    final shortJobId = deal.jobId.length > 8
        ? deal.jobId.substring(0, 8)
        : deal.jobId;
    final title =
        (deal.jobDescription != null && deal.jobDescription!.trim().isNotEmpty)
        ? deal.jobDescription!.trim()
        : 'Заказ #$shortJobId';

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                  ),
                ),
                if (deal.isFailed)
                  const Text(
                    'Предыдущая попытка не прошла — готово к повтору',
                    style: TextStyle(fontSize: 11, color: Color(0xFFD97706)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatRubFromKopeks(deal.amountKopeks),
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
              color: Color(0xFF059669),
            ),
          ),
        ],
      ),
    );
  }
}

/// Unified bottom sheet for worker wallet top-up supporting:
/// 1) Worker's default/linked bank cards (same list as LinkedCardsScreen, silent EACQ pairing)
/// 2) Instant SBP (T-Bank GetQr PAYLOAD -> bank app launch)
/// 3) New bank card (3-DS checkout)
class _WalletTopUpSheet extends ConsumerStatefulWidget {
  final String workerId;
  final WorkerWalletSnapshot wallet;

  const _WalletTopUpSheet({required this.workerId, required this.wallet});

  @override
  ConsumerState<_WalletTopUpSheet> createState() => _WalletTopUpSheetState();
}

class _WalletTopUpSheetState extends ConsumerState<_WalletTopUpSheet> {
  static const String _sbpOption = '__SBP__';
  static const String _newCardOption = '__NEW_CARD__';
  static const int _minTopUpKopeks = 10000; // 100 ₽
  static const int _maxTopUpKopeks = 15000000; // 150 000 ₽
  static const List<int> _presetRubles = [500, 1000, 2000, 5000];

  late final TextEditingController _amountCtrl;
  String _selectedOption = _sbpOption;
  bool _hasInitializedSelection = false;
  bool _saveNewCard = true;
  bool _isSubmittingLocal = false;
  String? _amountError;
  String? _attemptIdempotencyKey;

  @override
  void initState() {
    super.initState();
    final initialKopeks = widget.wallet.hasDebt
        ? (widget.wallet.debtKopeks >= _minTopUpKopeks
              ? widget.wallet.debtKopeks
              : _minTopUpKopeks)
        : 100000; // Default 1 000 ₽
    _setAmountFromKopeks(initialKopeks, initOnly: true);
  }

  void _resetAttemptKey() {
    _attemptIdempotencyKey = null;
  }

  String _getOrCreateAttemptKey() {
    if (_attemptIdempotencyKey != null) return _attemptIdempotencyKey!;
    final rand = Random.secure().nextInt(0x7fffffff).toRadixString(36);
    final cleanId = widget.workerId.trim();
    final shortUser = cleanId.length >= 8
        ? cleanId.substring(0, 8)
        : (cleanId.isNotEmpty ? cleanId : 'worker');
    _attemptIdempotencyKey =
        'wtopup_${shortUser}_${DateTime.now().millisecondsSinceEpoch}_$rand';
    return _attemptIdempotencyKey!;
  }

  void _setAmountFromKopeks(int kopeks, {bool initOnly = false}) {
    final rub = kopeks / 100;
    final formatted = kopeks % 100 == 0
        ? rub.toStringAsFixed(0)
        : rub.toStringAsFixed(2);
    if (initOnly) {
      _amountCtrl = TextEditingController(text: formatted);
    } else {
      setState(() {
        _amountCtrl.text = formatted;
        _amountError = null;
        _resetAttemptKey();
      });
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  String _cardSubtitle(LinkedCardModel card) {
    final parts = <String>[
      if (card.cardType != null && card.cardType!.trim().isNotEmpty)
        card.cardType!.trim().toUpperCase(),
      if (card.formattedExpDate.isNotEmpty) 'до ${card.formattedExpDate}',
    ];
    return parts.isEmpty ? 'Привязанная банковская карта' : parts.join(' • ');
  }

  Future<void> _handleStandaloneLinkCard() async {
    if (_isSubmittingLocal) return;

    setState(() => _isSubmittingLocal = true);
    final messenger = ScaffoldMessenger.of(context);

    try {
      // Single-card architecture: always link primary E2C card
      final result = await ref
          .read(paymentMutationProvider.notifier)
          .initiateCardLinking(purpose: WorkerCardPurpose.payout);

      if (!mounted) return;
      await _launchSecureBankUrl(result.paymentUrl);

      if (mounted) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).pop(_WalletSheetAction.launchedBrowser);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Не удалось начать привязку карты. Попробуйте позже.'),
          backgroundColor: Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSubmittingLocal = false);
      }
    }
  }

  Future<void> _submitTopUp(List<LinkedCardModel> linkedCards) async {
    if (_isSubmittingLocal) return;
    FocusScope.of(context).unfocus();

    final kopeks = _parseRublesToKopeks(_amountCtrl.text);
    if (kopeks == null) {
      setState(() => _amountError = 'Введите корректную сумму (до 2 знаков)');
      return;
    }
    if (kopeks < _minTopUpKopeks) {
      setState(() => _amountError = 'Минимальная сумма пополнения — 100 ₽');
      return;
    }
    if (kopeks > _maxTopUpKopeks) {
      setState(() => _amountError = 'Максимальная сумма операции — 150 000 ₽');
      return;
    }

    setState(() {
      _amountError = null;
      _isSubmittingLocal = true;
    });

    final isSbp = _selectedOption == _sbpOption;
    final isNewCard = _selectedOption == _newCardOption;

    LinkedCardModel? selectedCard;
    if (!isSbp && !isNewCard) {
      for (final card in linkedCards) {
        if (card.id == _selectedOption) {
          selectedCard = card;
          break;
        }
      }
    }

    final messenger = ScaffoldMessenger.of(context);
    final idempotencyKey = _getOrCreateAttemptKey();

    try {
      final topUpRes = await ref
          .read(paymentMutationProvider.notifier)
          .topUpWallet(
            amountKopeks: kopeks,
            paymentMethod: isSbp ? 'SBP' : 'CARD',
            cardId: selectedCard?.id,
            saveCard: isNewCard && _saveNewCard,
            idempotencyKey: idempotencyKey,
          );

      if (!mounted) return;

      if (topUpRes.requiresBrowserRedirect) {
        await _launchSecureBankUrl(topUpRes.paymentUrl);
        if (mounted) {
          Navigator.of(
            context,
            rootNavigator: true,
          ).pop(_WalletSheetAction.launchedBrowser);
        }
        return;
      }

      Navigator.of(
        context,
        rootNavigator: true,
      ).pop(_WalletSheetAction.completed);
      messenger.showSnackBar(
        SnackBar(
          content: Text(topUpRes.message),
          backgroundColor: const Color(0xFF059669),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Не удалось провести оплату. Попробуйте позже.'),
          backgroundColor: Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSubmittingLocal = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cardsAsync = ref.watch(linkedCardsProvider);
    final isBusy = _isSubmittingLocal || ref.watch(paymentMutationProvider);
    final cardsLoading = cardsAsync.isLoading && cardsAsync.valueOrNull == null;

    // Single-card architecture: show all active linked worker cards (default first)
    final linkedCards =
        (cardsAsync.valueOrNull ?? const <LinkedCardModel>[])
            .where((c) => c.isActive)
            .toList()
          ..sort((a, b) {
            if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
            return a.displayPan.compareTo(b.displayPan);
          });

    // Pre-select default linked card when available; otherwise default to instant SBP
    if (cardsAsync.hasValue && !_hasInitializedSelection) {
      _hasInitializedSelection = true;
      _selectedOption = linkedCards.isNotEmpty
          ? linkedCards.first.id
          : _sbpOption;
    } else if (_selectedOption != _sbpOption &&
        _selectedOption != _newCardOption &&
        !linkedCards.any((c) => c.id == _selectedOption)) {
      _selectedOption = linkedCards.isNotEmpty
          ? linkedCards.first.id
          : _sbpOption;
    }

    final hasDebt = widget.wallet.hasDebt;
    final debtPresetKopeks = widget.wallet.debtKopeks >= _minTopUpKopeks
        ? widget.wallet.debtKopeks
        : _minTopUpKopeks;
    final parsedKopeks = _parseRublesToKopeks(_amountCtrl.text) ?? 0;

    final isSbpSelected = _selectedOption == _sbpOption;
    final ctaLabel = isBusy
        ? 'Переход к оплате...'
        : parsedKopeks <= 0
        ? 'Пополнить кошелёк'
        : isSbpSelected
        ? 'Оплатить через СБП — ${formatRubFromKopeks(parsedKopeks)}'
        : 'Пополнить на ${formatRubFromKopeks(parsedKopeks)}';

    return PopScope(
      canPop: !isBusy,
      child: SafeArea(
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
                Text(
                  hasDebt
                      ? 'Пополнение кошелька и оплата долга'
                      : 'Пополнение кошелька',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 12),

                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (hasDebt)
                      ActionChip(
                        label: Text(
                          widget.wallet.debtKopeks >= _minTopUpKopeks
                              ? 'Весь долг (${formatRubFromKopeks(widget.wallet.debtKopeks)})'
                              : 'Погасить долг (мин. 100 ₽)',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        onPressed: isBusy
                            ? null
                            : () => _setAmountFromKopeks(debtPresetKopeks),
                      ),
                    ..._presetRubles.map(
                      (rub) => ActionChip(
                        label: Text(
                          '$rub ₽',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: isBusy
                            ? null
                            : () => _setAmountFromKopeks(rub * 100),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                TextField(
                  controller: _amountCtrl,
                  enabled: !isBusy,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[\d.,\s]')),
                    LengthLimitingTextInputFormatter(12),
                  ],
                  onChanged: (_) => setState(() {
                    _amountError = null;
                    _resetAttemptKey();
                  }),
                  decoration: InputDecoration(
                    labelText: 'Сумма пополнения (₽)',
                    errorText: _amountError,
                    suffixText: '₽',
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),

                WalletTopUpAllocationPreview(
                  currentBalanceKopeks: widget.wallet.balanceKopeks,
                  enteredAmountKopeks: parsedKopeks,
                ),

                const SizedBox(height: 18),

                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Способ оплаты',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: isBusy ? null : _handleStandaloneLinkCard,
                      icon: const Icon(LucideIcons.plus, size: 14),
                      label: const Text(
                        'Привязать карту',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // Instant SBP Option
                _CardOptionTile(
                  title: 'СБП (Система быстрых платежей)',
                  subtitle: 'Быстрая оплата в приложении вашего банка',
                  badgeText: 'Быстро',
                  icon: LucideIcons.zap,
                  selected: isSbpSelected,
                  onTap: isBusy
                      ? null
                      : () => setState(() {
                          _selectedOption = _sbpOption;
                          _resetAttemptKey();
                        }),
                ),

                if (cardsLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else ...[
                  if (cardsAsync.hasError)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFFDE68A)),
                      ),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Не удалось загрузить привязанные карты. Можно оплатить через СБП или новой картой.',
                              style: TextStyle(
                                fontSize: 12,
                                color: Color(0xFF92400E),
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: isBusy
                                ? null
                                : () => ref.invalidate(linkedCardsProvider),
                            child: const Text('Повторить'),
                          ),
                        ],
                      ),
                    ),

                  // Worker's Single Linked Card List (Default First)
                  ...linkedCards.map((card) {
                    return _CardOptionTile(
                      title: card.displayPan,
                      subtitle: _cardSubtitle(card),
                      badgeText: card.isDefault ? 'Основная' : null,
                      icon: LucideIcons.credit_card,
                      selected: _selectedOption == card.id,
                      onTap: isBusy
                          ? null
                          : () => setState(() {
                              _selectedOption = card.id;
                              _resetAttemptKey();
                            }),
                    );
                  }),

                  // New Bank Card Option
                  _CardOptionTile(
                    title: 'Новая банковская карта',
                    subtitle: 'Оплата на защищённой странице банка',
                    icon: LucideIcons.plus,
                    selected: _selectedOption == _newCardOption,
                    onTap: isBusy
                        ? null
                        : () => setState(() {
                            _selectedOption = _newCardOption;
                            _resetAttemptKey();
                          }),
                  ),
                ],

                if (_selectedOption == _newCardOption) ...[
                  const SizedBox(height: 2),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: _saveNewCard,
                    onChanged: isBusy
                        ? null
                        : (v) => setState(() => _saveNewCard = v ?? true),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text(
                      'Запомнить карту для быстрых пополнений',
                      style: TextStyle(
                        fontSize: 13,
                        color: Color(0xFF0F172A),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 8),
                const Row(
                  children: [
                    Icon(LucideIcons.lock, size: 13, color: Color(0xFF64748B)),
                    SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Данные карты защищены по стандарту PCI DSS и не хранятся в приложении.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton.icon(
                    onPressed: isBusy ? null : () => _submitTopUp(linkedCards),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0F172A),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: isBusy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            isSbpSelected
                                ? LucideIcons.zap
                                : LucideIcons.shield_check,
                            size: 18,
                          ),
                    label: Text(
                      ctaLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
                    onPressed: isBusy
                        ? null
                        : () => Navigator.of(
                            context,
                            rootNavigator: true,
                          ).pop(_WalletSheetAction.openSbp),
                    child: const Text(
                      'Реквизиты для ручного перевода',
                      style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CardOptionTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final String? badgeText;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  const _CardOptionTile({
    required this.title,
    required this.subtitle,
    this.badgeText,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? const Color(0xFFF8FAFC) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? const Color(0xFF0F172A) : const Color(0xFFE2E8F0),
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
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
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          if (badgeText != null) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F172A)
                                    .withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                badgeText!,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: selected
                      ? const Color(0xFF0F172A)
                      : const Color(0xFF94A3B8),
                  size: 20,
                ),
              ],
            ),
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
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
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
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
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
              fontFeatures: const [FontFeature.tabularFigures()],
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
