import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../../shared/widgets/global_error_widget.dart';
import '../providers/payment_provider.dart';

class LinkedCardsScreen extends ConsumerStatefulWidget {
  const LinkedCardsScreen({super.key});

  @override
  ConsumerState<LinkedCardsScreen> createState() => _LinkedCardsScreenState();
}

class _LinkedCardsScreenState extends ConsumerState<LinkedCardsScreen>
    with WidgetsBindingObserver {
  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceCanvas = Color(0xFFF8FAFC);
  static const Color _borderSubtle = Color(0xFFE2E8F0);

  bool _awaitingBankReturn = false;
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingBankReturn) {
      _awaitingBankReturn = false;
      ref.read(paymentMutationProvider.notifier).syncAfterBankReturn();

      _cancelSyncTimers();
      for (final delaySeconds in const [2, 5]) {
        _syncTimers.add(
          Timer(Duration(seconds: delaySeconds), () {
            if (!mounted) return;
            ref.read(paymentMutationProvider.notifier).syncAfterBankReturn();
          }),
        );
      }
    }
  }

  void _handleBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.home);
    }
  }

  Future<void> _refreshCards() async {
    try {
      await ref.refresh(linkedCardsProvider.future);
    } catch (_) {
      // Rendered by cardsAsync.when
    }
  }

  Future<void> _handleAddCard() async {
    if (ref.read(paymentMutationProvider)) return;
    final messenger = ScaffoldMessenger.of(context);

    try {
      final result = await ref
          .read(paymentMutationProvider.notifier)
          .initiateCardLinking(purpose: WorkerCardPurpose.payout);

      final uri = Uri.tryParse(result.paymentUrl.trim());
      final isAllowed =
          uri != null &&
          uri.hasAuthority &&
          (uri.scheme == 'https' || (kDebugMode && uri.scheme == 'http'));
      if (!isAllowed) {
        throw ApiException('Некорректная ссылка на страницу банка');
      }

      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        throw ApiException('Не удалось открыть браузер для привязки карты');
      }

      _awaitingBankReturn = true;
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
    }
  }

  Future<void> _handleSetDefault(LinkedCardModel card) async {
    if (card.isDefault || ref.read(paymentMutationProvider)) return;
    final messenger = ScaffoldMessenger.of(context);

    try {
      await ref.read(paymentMutationProvider.notifier).setDefaultCard(card.id);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Карта ${card.displayPan} назначена основной'),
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
    }
  }

  Future<void> _handleUnlink(LinkedCardModel card) async {
    if (ref.read(paymentMutationProvider)) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text(
          'Отвязать карту?',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Карта ${card.displayPan} будет удалена из вашего профиля. Вы сможете привязать её снова в любой момент.',
          style: const TextStyle(fontSize: 14, color: _inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Отвязать'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);

    try {
      await ref.read(paymentMutationProvider.notifier).unlinkCard(card.id);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Карта ${card.displayPan} отвязана'),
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
    }
  }

  @override
  Widget build(BuildContext context) {
    final cardsAsync = ref.watch(linkedCardsProvider);
    final isMutating = ref.watch(paymentMutationProvider);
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
          'Банковские карты',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: _inkPrimary,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Обновить',
            onPressed: (cardsAsync.isLoading || isMutating)
                ? null
                : _refreshCards,
            icon: const Icon(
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
        onRefresh: _refreshCards,
        child: cardsAsync.when(
          loading: () => const Center(
            child: CircularProgressIndicator(color: _inkPrimary),
          ),
          error: (err, _) {
            final msg = err is ApiException
                ? err.message
                : ApiException.fromDioException(err).message;
            return LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: GlobalErrorWidget(
                    message: msg,
                    onRetry: _refreshCards,
                  ),
                ),
              ),
            );
          },
          data: (rawCards) {
            final cards = rawCards.where((c) => c.isActive).toList()
              ..sort((a, b) {
                if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
                return a.displayPan.compareTo(b.displayPan);
              });

            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 24),
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _borderSubtle),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        LucideIcons.shield_check,
                        size: 18,
                        color: Color(0xFF059669),
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Основная карта используется для получения выплат за заказы и быстрого пополнения кошелька. Данные карт защищены по стандарту PCI DSS.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: _inkSecondary,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (cards.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 28,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: _borderSubtle),
                    ),
                    child: const Column(
                      children: [
                        Icon(
                          LucideIcons.credit_card,
                          size: 38,
                          color: Color(0xFF94A3B8),
                        ),
                        SizedBox(height: 12),
                        Text(
                          'Нет привязанных карт',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: _inkPrimary,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Привяжите банковскую карту, чтобы автоматически получать выплаты за онлайн-заказы и оплачивать комиссию.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: _inkSecondary,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  ...cards.map(
                    (card) => _LinkedCardItem(
                      card: card,
                      isBusy: isMutating,
                      onSetDefault: () => _handleSetDefault(card),
                      onUnlink: () => _handleUnlink(card),
                    ),
                  ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton.icon(
                    onPressed: isMutating ? null : _handleAddCard,
                    style: FilledButton.styleFrom(
                      backgroundColor: _inkPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: isMutating
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(LucideIcons.plus, size: 18),
                    label: Text(
                      isMutating ? 'Переход в банк...' : 'Добавить карту',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _LinkedCardItem extends StatelessWidget {
  final LinkedCardModel card;
  final bool isBusy;
  final VoidCallback onSetDefault;
  final VoidCallback onUnlink;

  const _LinkedCardItem({
    required this.card,
    required this.isBusy,
    required this.onSetDefault,
    required this.onUnlink,
  });

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      if (card.cardType != null && card.cardType!.trim().isNotEmpty)
        card.cardType!.trim().toUpperCase(),
      if (card.formattedExpDate.isNotEmpty) 'до ${card.formattedExpDate}',
    ];

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: card.isDefault
              ? const Color(0xFF0F172A)
              : const Color(0xFFE2E8F0),
          width: card.isDefault ? 1.5 : 1,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  LucideIcons.credit_card,
                  size: 19,
                  color: Color(0xFF0F172A),
                ),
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
                            card.displayPan,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        if (card.isDefault) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFECFDF5),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'Основная',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF059669),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitleParts.isEmpty
                          ? 'Банковская карта'
                          : subtitleParts.join(' • '),
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Отвязать карту',
                onPressed: isBusy ? null : onUnlink,
                icon: const Icon(
                  LucideIcons.trash,
                  size: 18,
                  color: Color(0xFF94A3B8),
                ),
              ),
            ],
          ),
          if (!card.isDefault) ...[
            const SizedBox(height: 10),
            const Divider(height: 1, color: Color(0xFFE2E8F0)),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: isBusy ? null : onSetDefault,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF0F172A),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                ),
                icon: const Icon(LucideIcons.star, size: 15),
                label: const Text(
                  'Сделать основной для выплат и оплат',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
