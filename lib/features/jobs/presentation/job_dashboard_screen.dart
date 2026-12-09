import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../../shared/widgets/global_error_widget.dart';
import '../../auth/providers/auth_provider.dart';
import '../../wallet/providers/worker_wallet_provider.dart';
import '../providers/job_provider.dart';

class JobDashboardScreen extends ConsumerWidget {
  const JobDashboardScreen({super.key});

  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceCanvas = Color(0xFFF8FAFC);
  static const Color _borderSubtle = Color(0xFFE2E8F0);

  String _extractWorkerId(Map<String, dynamic>? user) {
    if (user == null) return '';
    return (user['id'] ?? user['user_id'] ?? user['userId'] ?? '')
        .toString()
        .trim();
  }

  Future<void> _safeRefresh(WidgetRef ref, String workerId) async {
    final tasks = <Future<void>>[
      ref.refresh(jobStatsProvider.future).then((_) {}).catchError((_) {}),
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
    final statsAsync = ref.watch(jobStatsProvider);
    final user = ref.watch(currentUserProvider);
    final isAuth = ref.watch(isAuthenticatedProvider) && user != null;
    final workerId = _extractWorkerId(user);
    final wallet = (isAuth && workerId.isNotEmpty)
        ? ref.watch(workerWalletLedgerProvider(workerId)).valueOrNull?.wallet
        : null;

    final bool isBusyRefreshing =
        statsAsync.isRefreshing || statsAsync.isLoading;
    final double bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: _surfaceCanvas,
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 20,
        automaticallyImplyLeading: false,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: _borderSubtle),
        ),
        title: const Text(
          'Мои задания',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 19,
            letterSpacing: -0.3,
            color: _inkPrimary,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Кошелёк и комиссии',
            onPressed: () => context.push(AppRoutes.workerWallet),
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(LucideIcons.wallet, size: 20, color: _inkPrimary),
                if (wallet != null && (wallet.isCashBlocked || wallet.hasDebt))
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: wallet.isCashBlocked
                            ? const Color(0xFFEF4444)
                            : const Color(0xFFF59E0B),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.5),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Обновить',
            onPressed: isBusyRefreshing
                ? null
                : () => _safeRefresh(ref, workerId),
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
                    size: 20,
                    color: _inkPrimary,
                  ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: RefreshIndicator(
        color: _inkPrimary,
        onRefresh: () => _safeRefresh(ref, workerId),
        child: statsAsync.when(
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
                    onRetry: () => _safeRefresh(ref, workerId),
                  ),
                ),
              ),
            );
          },
          data: (stats) {
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(20, 20, 20, 110 + bottomInset),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(24),
                    clipBehavior: Clip.antiAlias,
                    child: Ink(
                      padding: const EdgeInsets.all(20),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _BannerStatItem(
                              label: 'Ожидают оплаты',
                              count: stats.paymentPending,
                              color: const Color(0xFFFBBF24),
                              onTap: () => context.push(
                                '${AppRoutes.jobList}?status=PAYMENT_PENDING',
                              ),
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 44,
                            color: Colors.white.withValues(alpha: 0.15),
                          ),
                          Expanded(
                            child: _BannerStatItem(
                              label: 'Оплачено',
                              count: stats.paid,
                              color: const Color(0xFF34D399),
                              onTap: () => context.push(
                                '${AppRoutes.jobList}?status=PAID',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                const Text(
                  'Категории заявок',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: _inkPrimary,
                  ),
                ),
                const SizedBox(height: 14),

                _StatCard(
                  title: 'Входящие запросы',
                  subtitle: 'Назначены вам и ждут подтверждения',
                  count: stats.accepted,
                  icon: LucideIcons.bell_ring,
                  color: Colors.amber.shade800,
                  bgColor: Colors.amber.shade50,
                  highlightBadge: stats.accepted > 0,
                  onTap: () =>
                      context.push('${AppRoutes.jobList}?status=ACCEPTED'),
                ),
                _StatCard(
                  title: 'В работе (Активные)',
                  subtitle: 'Текущие выполняемые заказы',
                  count: stats.ongoing,
                  icon: LucideIcons.timer,
                  color: Colors.blue.shade700,
                  bgColor: Colors.blue.shade50,
                  onTap: () =>
                      context.push('${AppRoutes.jobList}?status=ONGOING'),
                ),
                _StatCard(
                  title: 'Выполненные',
                  subtitle: 'Все успешно завершённые заказы',
                  count: stats.completed,
                  icon: LucideIcons.circle_check,
                  color: Colors.green.shade700,
                  bgColor: Colors.green.shade50,
                  onTap: () =>
                      context.push('${AppRoutes.jobList}?status=COMPLETED'),
                ),
                _StatCard(
                  title: 'Спорные ситуации',
                  subtitle: 'Заказы на рассмотрении у модератора',
                  count: stats.disputed,
                  icon: LucideIcons.shield_alert,
                  color: Colors.orange.shade800,
                  bgColor: Colors.orange.shade50,
                  onTap: () =>
                      context.push('${AppRoutes.jobList}?status=DISPUTED'),
                ),
                _StatCard(
                  title: 'Отклонённые',
                  subtitle: 'Непринятые или возвращённые заказы',
                  count: stats.refused,
                  icon: LucideIcons.ban,
                  color: Colors.red.shade700,
                  bgColor: Colors.red.shade50,
                  onTap: () =>
                      context.push('${AppRoutes.jobList}?status=REFUSED'),
                ),
                _StatCard(
                  title: 'Отменённые клиентом',
                  subtitle: 'Заявки, снятые заказчиком',
                  count: stats.cancelled,
                  icon: LucideIcons.circle_x,
                  color: _inkSecondary,
                  bgColor: const Color(0xFFF1F5F9),
                  onTap: () =>
                      context.push('${AppRoutes.jobList}?status=CANCELLED'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _BannerStatItem extends StatelessWidget {
  final String label;
  final int count;
  final Color color;
  final VoidCallback onTap;

  const _BannerStatItem({
    required this.label,
    required this.count,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      splashColor: Colors.white.withValues(alpha: 0.12),
      highlightColor: Colors.white.withValues(alpha: 0.06),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
        child: Column(
          children: [
            Text(
              count.toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w900,
                color: color,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final int count;
  final IconData icon;
  final Color color;
  final Color bgColor;
  final bool highlightBadge;
  final VoidCallback onTap;

  const _StatCard({
    required this.title,
    required this.subtitle,
    required this.count,
    required this.icon,
    required this.color,
    required this.bgColor,
    this.highlightBadge = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: highlightBadge
                ? color.withValues(alpha: 0.5)
                : const Color(0xFFE2E8F0),
            width: highlightBadge ? 1.5 : 1.0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: color, size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: count > 0 ? bgColor : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    count.toString(),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: count > 0 ? color : const Color(0xFF64748B),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(
                  LucideIcons.chevron_right,
                  size: 18,
                  color: Color(0xFF94A3B8),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
