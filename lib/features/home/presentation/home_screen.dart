import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../../shared/widgets/global_error_widget.dart';
import '../../auth/providers/auth_provider.dart';
import '../../jobs/data/job_model.dart';
import '../../jobs/providers/job_provider.dart';
import '../../notifications/providers/notification_provider.dart';
import '../../wallet/presentation/widgets/worker_wallet_due_banner.dart';
import '../../wallet/providers/worker_wallet_provider.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  String _extractWorkerId(Map<String, dynamic>? user) {
    if (user == null) return '';
    return (user['id'] ?? user['user_id'] ?? user['userId'] ?? '')
        .toString()
        .trim();
  }

  Future<void> _handleRefresh(
    WidgetRef ref,
    bool isAuth,
    String workerId,
  ) async {
    if (!isAuth) return;

    final tasks = <Future<void>>[
      ref.refresh(jobStatsProvider.future).then((_) {}).catchError((_) {}),
      ref
          .read(notificationsProvider.notifier)
          .fetchInitial(silent: true)
          .catchError((_) {}),
    ];

    if (workerId.isNotEmpty) {
      tasks.add(
        ref
            .refresh(workerWalletLedgerProvider(workerId).future)
            .then((_) {})
            .catchError((_) {}),
      );
    }

    await Future.wait(tasks);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool isAuth = ref.watch(isAuthenticatedProvider);
    final user = ref.watch(currentUserProvider);
    final workerId = _extractWorkerId(user);
    final wallet = (isAuth && workerId.isNotEmpty)
        ? ref.watch(workerWalletLedgerProvider(workerId)).valueOrNull?.wallet
        : null;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        body: RefreshIndicator(
          onRefresh: () => _handleRefresh(ref, isAuth, workerId),
          color: const Color(0xFF0F172A),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              // ==========================================
              // 0. PINNED DARK APP BAR
              // ==========================================
              SliverAppBar(
                pinned: true,
                elevation: 0,
                scrolledUnderElevation: 2,
                backgroundColor: const Color(0xFF0F172A),
                surfaceTintColor: const Color(0xFF0F172A),
                automaticallyImplyLeading: false,
                title: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        LucideIcons.briefcase,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Flexible(
                      child: Text(
                        'Klinciti Партнер',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 17,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                  ],
                ),
                actions: [
                  if (isAuth && workerId.isNotEmpty)
                    IconButton(
                      tooltip: 'Кошелек и комиссии',
                      icon: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          const Icon(LucideIcons.wallet, color: Colors.white),
                          if (wallet != null &&
                              (wallet.isCashBlocked || wallet.hasDebt))
                            Positioned(
                              right: -2,
                              top: -2,
                              child: Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: wallet.isCashBlocked
                                      ? const Color(0xFFEF4444)
                                      : const Color(0xFFF59E0B),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: const Color(0xFF0F172A),
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      onPressed: () => context.push(AppRoutes.workerWallet),
                    ),
                  if (isAuth)
                    Consumer(
                      builder: (context, ref, child) {
                        final unreadCount = ref.watch(unreadCountProvider);
                        return IconButton(
                          tooltip: 'Уведомления',
                          icon: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              const Icon(LucideIcons.bell, color: Colors.white),
                              if (unreadCount > 0)
                                Positioned(
                                  right: -6,
                                  top: -4,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 250),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 2,
                                    ),
                                    constraints: const BoxConstraints(
                                      minWidth: 18,
                                      minHeight: 18,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEF4444),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: const Color(0xFF0F172A),
                                        width: 1.5,
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      unreadCount > 99
                                          ? '99+'
                                          : unreadCount.toString(),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                        height: 1,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          onPressed: () =>
                              context.push(AppRoutes.notifications),
                        );
                      },
                    ),
                  const SizedBox(width: 8),
                ],
              ),

              // ==========================================
              // 1. WORKER HERO SECTION
              // ==========================================
              SliverToBoxAdapter(
                child: _buildHeroSection(context, isAuth, user, wallet),
              ),

              // ==========================================
              // 2. PERSISTENT WALLET NEGATIVE BALANCE BANNER
              // ==========================================
              if (isAuth && workerId.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: WorkerWalletDueBanner(workerId: workerId),
                  ),
                ),

              // ==========================================
              // 3. AUTHENTICATED WORKER LIVE SUMMARY
              // ==========================================
              if (isAuth)
                SliverToBoxAdapter(
                  child: _buildAuthenticatedWorkerBody(context, ref, wallet),
                ),

              // ==========================================
              // 4. HOW IT WORKS / WORKER STANDARDS
              // ==========================================
              SliverToBoxAdapter(child: _buildWorkflowSection(context, isAuth)),

              // Extra bottom spacing for floating MainScaffold nav bar
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // 1. WORKER HERO SECTION BUILDER
  // ============================================================
  Widget _buildHeroSection(
    BuildContext context,
    bool isAuth,
    Map<String, dynamic>? user,
    WorkerWalletSnapshot? wallet,
  ) {
    final rawName =
        user?['first_name']?.toString() ?? user?['name']?.toString() ?? '';
    final firstName = rawName.trim().split(' ').first;
    final isCashBlocked = wallet?.isCashBlocked == true;
    final hasDebt = wallet?.hasDebt == true;

    final Color badgeColor = isCashBlocked
        ? const Color(0xFFEF4444)
        : hasDebt
        ? const Color(0xFFF59E0B)
        : const Color(0xFF10B981);

    final Color dotColor = isCashBlocked
        ? const Color(0xFFF87171)
        : hasDebt
        ? const Color(0xFFFBBF24)
        : const Color(0xFF34D399);

    final Color textColor = isCashBlocked
        ? const Color(0xFFFEE2E2)
        : hasDebt
        ? const Color(0xFFFEF3C7)
        : const Color(0xFFD1FAE5);

    final String badgeText = isCashBlocked
        ? 'Наличные ограничены • Погасите комиссию'
        : hasDebt
        ? 'Долг по комиссии ${formatRubFromKopeks(wallet!.debtKopeks)} • Оплатить'
        : 'Аккаунт активен • Готов к заказам';

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
        ),
        borderRadius: BorderRadius.only(
          bottomLeft: Radius.circular(32),
          bottomRight: Radius.circular(32),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isAuth)
                  GestureDetector(
                    onTap: (isCashBlocked || hasDebt)
                        ? () => context.push(AppRoutes.workerWallet)
                        : null,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: badgeColor.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.circle, size: 8, color: dotColor),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              badgeText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: textColor,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Text(
                  isAuth && firstName.isNotEmpty
                      ? 'Здравствуйте,\n$firstName!'
                      : 'Зарабатывайте на\nсвоих услугах',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w900,
                    height: 1.15,
                    color: Colors.white,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  isAuth
                      ? 'Проверяйте назначенные заявки, согласовывайте бюджет с клиентом и отправляйте фотоотчеты.'
                      : 'Присоединяйтесь к платформе Klinciti, выполняйте заказы в своем городе и получайте стабильный доход.',
                  style: TextStyle(
                    fontSize: 14.5,
                    color: Colors.white.withValues(alpha: 0.8),
                    height: 1.4,
                  ),
                ),
                if (!isAuth) ...[
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton.icon(
                      onPressed: () => context.push(AppRoutes.login),
                      icon: const Icon(LucideIcons.log_in, size: 18),
                      label: const Text(
                        'Войти или стать партнером',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF0F172A),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 24),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            physics: const BouncingScrollPhysics(),
            child: Row(
              children: [
                _buildFeatureCard(
                  icon: LucideIcons.shield_check,
                  title: 'Безопасные сделки',
                  subtitle: 'Гарантия оплаты',
                ),
                _buildFeatureCard(
                  icon: LucideIcons.wallet,
                  title: 'Быстрые выплаты',
                  subtitle: 'Карта и наличные',
                ),
                _buildFeatureCard(
                  icon: LucideIcons.calendar_check,
                  title: 'Гибкий график',
                  subtitle: 'Работайте когда удобно',
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildFeatureCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.all(16),
      width: 162,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: Colors.white, size: 20),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // 2. AUTHENTICATED WORKER DASHBOARD OVERVIEW
  // ============================================================
  Widget _buildAuthenticatedWorkerBody(
    BuildContext context,
    WidgetRef ref,
    WorkerWalletSnapshot? wallet,
  ) {
    final statsAsync = ref.watch(jobStatsProvider);

    final walletSubtitle = wallet == null
        ? 'Баланс и комиссии'
        : wallet.hasDebt
        ? 'Долг: ${formatRubFromKopeks(wallet.debtKopeks)}'
        : 'Баланс: ${formatRubFromKopeks(wallet.balanceKopeks)}';

    final walletColor = wallet?.isCashBlocked == true
        ? const Color(0xFFEF4444)
        : wallet?.hasDebt == true
        ? const Color(0xFFF59E0B)
        : const Color(0xFF0EA5E9);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          statsAsync.when(
            loading: () => Container(
              height: 180,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Center(
                child: CircularProgressIndicator(color: Color(0xFF0F172A)),
              ),
            ),
            error: (err, _) => GlobalErrorWidget(
              message: ApiException.fromDioException(err).message,
              onRetry: () => ref.invalidate(jobStatsProvider),
            ),
            data: (stats) =>
                _buildStatsAndWalletSection(context, stats, wallet),
          ),
          const SizedBox(height: 24),
          const Text(
            'Управление профилем',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 12),
          GridView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: 118,
            ),
            children: [
              _QuickActionTile(
                icon: LucideIcons.wallet,
                title: 'Кошелек',
                subtitle: walletSubtitle,
                color: walletColor,
                onTap: () => context.push(AppRoutes.workerWallet),
              ),
              _QuickActionTile(
                icon: LucideIcons.credit_card,
                title: 'Мои карты',
                subtitle: 'Выплаты и оплата',
                color: const Color(0xFF10B981),
                onTap: () => context.push(AppRoutes.paymentMethods),
              ),
              _QuickActionTile(
                icon: LucideIcons.sliders_horizontal,
                title: 'Анкета и авто',
                subtitle: 'Услуги и данные',
                color: const Color(0xFF3B82F6),
                onTap: () => context.push(AppRoutes.profileEdit),
              ),
              _QuickActionTile(
                icon: LucideIcons.headphones,
                title: 'Поддержка',
                subtitle: 'Чат с админом',
                color: const Color(0xFFF59E0B),
                onTap: () => context.push(AppRoutes.support),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ============================================================
  // STATS & WALLET SUMMARY SECTION
  // ============================================================
  Widget _buildStatsAndWalletSection(
    BuildContext context,
    JobStatsModel stats,
    WorkerWalletSnapshot? wallet,
  ) {
    final balanceText = wallet != null
        ? formatRubFromKopeks(wallet.balanceKopeks)
        : '0 ₽';
    final hasDebt = wallet?.hasDebt == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Wallet & Payout Status Card
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color:
                                (hasDebt
                                        ? const Color(0xFFEF4444)
                                        : const Color(0xFF10B981))
                                    .withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            LucideIcons.wallet,
                            color: hasDebt
                                ? const Color(0xFFEF4444)
                                : const Color(0xFF10B981),
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                hasDebt
                                    ? 'Комиссия к оплате'
                                    : 'Баланс кошелька',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.grey.shade600,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  balanceText,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w900,
                                    color: hasDebt
                                        ? const Color(0xFFDC2626)
                                        : const Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => context.push(AppRoutes.workerWallet),
                    child: Text(
                      hasDebt ? 'Оплатить' : 'Кошелек',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1, color: Color(0xFFF1F5F9)),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () =>
                          context.push('${AppRoutes.jobList}?status=PAID'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Оплаченных заказов',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade500,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${stats.paid}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF10B981),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Container(
                    width: 1,
                    height: 30,
                    color: const Color(0xFFE2E8F0),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => context.push(
                        '${AppRoutes.jobList}?status=PAYMENT_PENDING',
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Ожидают оплаты',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade500,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${stats.paymentPending}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFFF59E0B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 24),

        // 2. Section Header
        Row(
          children: [
            const Expanded(
              child: Text(
                'Сводка по заказам',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => context.go(AppRoutes.jobDashboard),
              child: const Text('Все заказы'),
            ),
          ],
        ),
        const SizedBox(height: 8),

        // 3. 2x2 Status Grid (fixed height prevents narrow-screen pixel overflow)
        GridView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            mainAxisExtent: 110,
          ),
          children: [
            _StatusMiniCard(
              title: 'Новые заявки',
              count: stats.accepted,
              icon: LucideIcons.bell_ring,
              color: const Color(0xFF3B82F6),
              onTap: () => context.push('${AppRoutes.jobList}?status=ACCEPTED'),
            ),
            _StatusMiniCard(
              title: 'В работе',
              count: stats.ongoing,
              icon: LucideIcons.play,
              color: const Color(0xFFF59E0B),
              onTap: () => context.push('${AppRoutes.jobList}?status=ONGOING'),
            ),
            _StatusMiniCard(
              title: 'Выполнено',
              count: stats.completed,
              icon: LucideIcons.circle_check,
              color: const Color(0xFF10B981),
              onTap: () =>
                  context.push('${AppRoutes.jobList}?status=COMPLETED'),
            ),
            _StatusMiniCard(
              title: 'Споры',
              count: stats.disputed,
              icon: LucideIcons.shield_alert,
              color: const Color(0xFFEF4444),
              onTap: () => context.push('${AppRoutes.jobList}?status=DISPUTED'),
            ),
          ],
        ),
      ],
    );
  }

  // ============================================================
  // 3. WORKER WORKFLOW & PLATFORM RULES
  // ============================================================
  Widget _buildWorkflowSection(BuildContext context, bool isAuth) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Порядок выполнения заказов',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: const Column(
              children: [
                _WorkflowStepTile(
                  number: '1',
                  title: 'Получение заявки',
                  description: 'Новые заказы по вашей специализации поступают в раздел «Новые заявки» с push-уведомлением.',
                ),
                Divider(height: 24, color: Color(0xFFF1F5F9)),
                _WorkflowStepTile(
                  number: '2',
                  title: 'Связь с клиентом и подтверждение',
                  description: 'Свяжитесь с заказчиком в чате или по телефону, укажите итоговую стоимость и нажмите «Принять в работу».',
                ),
                Divider(height: 24, color: Color(0xFFF1F5F9)),
                _WorkflowStepTile(
                  number: '3',
                  title: 'Фотоотчет о выполнении',
                  description: 'После завершения работы прикрепите фотографии результата в карточке заказа.',
                ),
                Divider(height: 24, color: Color(0xFFF1F5F9)),
                _WorkflowStepTile(
                  number: '4',
                  title: 'Оплата картой или наличными',
                  description: 'При оплате картой вознаграждение перечисляется по реквизитам. При оплате наличными подтвердите получение в заказе — комиссия учтется в кошельке.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusMiniCard extends StatelessWidget {
  final String title;
  final int count;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _StatusMiniCard({
    required this.title,
    required this.count,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: color, size: 18),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      count.toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  const _QuickActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 18),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.grey.shade500,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkflowStepTile extends StatelessWidget {
  final String number;
  final String title;
  final String description;

  const _WorkflowStepTile({
    required this.number,
    required this.title,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            number,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14.5,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.grey.shade600,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
