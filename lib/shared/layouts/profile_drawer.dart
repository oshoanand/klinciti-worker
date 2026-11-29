import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/route_names.dart';
import '../../core/utils/phone_formatter.dart';
import '../../features/auth/providers/auth_provider.dart';
import '../../features/notifications/providers/notification_provider.dart';
import '../../features/wallet/providers/worker_wallet_provider.dart';

final isAvatarUploadingProvider = StateProvider.autoDispose<bool>(
  (ref) => false,
);

class ProfileDrawer extends ConsumerWidget {
  const ProfileDrawer({super.key});

  String _extractWorkerId(Map<String, dynamic>? user) {
    if (user == null) return '';
    return (user['id'] ?? user['user_id'] ?? user['userId'] ?? '')
        .toString()
        .trim();
  }

  String _extractDisplayName(Map<String, dynamic>? user) {
    if (user == null) return 'Партнер';

    final fullName = (user['name'] ?? '').toString().trim();
    if (fullName.isNotEmpty) return fullName;

    final first = (user['first_name'] ?? user['firstName'] ?? '')
        .toString()
        .trim();
    final last = (user['last_name'] ?? user['lastName'] ?? '')
        .toString()
        .trim();
    final combined = [first, last].where((s) => s.isNotEmpty).join(' ');
    return combined.isNotEmpty ? combined : 'Партнер';
  }

  void _closeAndPush(BuildContext context, String location) {
    FocusManager.instance.primaryFocus?.unfocus();
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.push(location);
  }

  Future<void> _confirmAndLogout(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Выйти из аккаунта?'),
        content: const Text(
          'Вы перестанете получать push-уведомления о новых заказах до повторного входа.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    // Capture controller and root context before popping the drawer
    final authController = ref.read(authControllerProvider);
    final rootContext = Navigator.of(context, rootNavigator: true).context;
    Navigator.of(context).pop();
    if (rootContext.mounted) {
      await authController.logout(rootContext);
    }
  }

  Widget _buildAvatarFallback() {
    return Container(
      width: 64,
      height: 64,
      color: const Color(0xFF0F172A).withValues(alpha: 0.08),
      alignment: Alignment.center,
      child: const Icon(LucideIcons.user, color: Color(0xFF0F172A), size: 26),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAuthenticated = ref.watch(isAuthenticatedProvider);
    final user = ref.watch(currentUserProvider);
    final isUploading = ref.watch(isAvatarUploadingProvider);
    final unreadNotifications = isAuthenticated
        ? ref.watch(unreadCountProvider)
        : 0;

    final workerId = _extractWorkerId(user);
    final wallet = (isAuthenticated && workerId.isNotEmpty)
        ? ref.watch(workerWalletLedgerProvider(workerId)).valueOrNull?.wallet
        : null;

    final String? rawAvatarUrl =
        user?['image']?.toString() ?? user?['photo']?.toString();
    final String avatarUrl = rawAvatarUrl?.trim() ?? '';
    final bool hasAvatar = avatarUrl.isNotEmpty;

    final String name = _extractDisplayName(user);
    final String? mobile = user?['mobile']?.toString();
    final String? email = user?['email']?.toString();

    final String walletSubtitle = wallet == null
        ? 'Баланс и комиссия за наличные'
        : wallet.hasDebt
        ? 'Задолженность: ${formatRubFromKopeks(wallet.debtKopeks)}'
        : 'Баланс: ${formatRubFromKopeks(wallet.balanceKopeks)}';

    final String? walletStatusPill = wallet == null
        ? null
        : wallet.isCashBlocked
        ? 'Блок'
        : wallet.hasDebt
        ? formatRubFromKopeks(wallet.debtKopeks)
        : null;

    final Color walletStatusColor = wallet?.isCashBlocked == true
        ? const Color(0xFFEF4444)
        : wallet?.hasDebt == true
        ? const Color(0xFFF59E0B)
        : const Color(0xFF0EA5E9);

    final double drawerWidth = (MediaQuery.sizeOf(context).width * 0.85).clamp(
      260.0,
      360.0,
    );

    return Drawer(
      width: drawerWidth,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(20)),
      ),
      child: SafeArea(
        child: Column(
          children: [
            // Top bar
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(left: 8),
                      child: Text(
                        'Меню профиля',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.x, color: Color(0xFF64748B)),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                children: [
                  if (isAuthenticated) ...[
                    // ==========================================
                    // LOGGED IN PROFILE CARD
                    // ==========================================
                    Container(
                      padding: const EdgeInsets.all(16),
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              ClipOval(
                                child: SizedBox(
                                  width: 64,
                                  height: 64,
                                  child: hasAvatar
                                      ? CachedNetworkImage(
                                          imageUrl: avatarUrl,
                                          width: 64,
                                          height: 64,
                                          memCacheWidth: 160,
                                          memCacheHeight: 160,
                                          fit: BoxFit.cover,
                                          placeholder: (_, __) =>
                                              _buildAvatarFallback(),
                                          errorWidget: (_, __, ___) =>
                                              _buildAvatarFallback(),
                                        )
                                      : _buildAvatarFallback(),
                                ),
                              ),
                              if (isUploading)
                                Positioned.fill(
                                  child: Container(
                                    decoration: const BoxDecoration(
                                      color: Colors.black26,
                                      shape: BoxShape.circle,
                                    ),
                                    padding: const EdgeInsets.all(16),
                                    child: const CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 3,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 16.5,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                if (mobile != null && mobile.trim().isNotEmpty)
                                  Text(
                                    PhoneFormatter.format(mobile),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFF64748B),
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                if (email != null && email.trim().isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      email,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFF94A3B8),
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Compact cash-blocked alert pill inside drawer
                    if (wallet != null && wallet.isCashBlocked) ...[
                      InkWell(
                        onTap: () =>
                            _closeAndPush(context, AppRoutes.workerWallet),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 18),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFFCA5A5)),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                LucideIcons.triangle_alert,
                                size: 17,
                                color: Color(0xFFB91C1C),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Прием наличных ограничен • Долг ${formatRubFromKopeks(wallet.debtKopeks)}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFFB91C1C),
                                  ),
                                ),
                              ),
                              const Icon(
                                LucideIcons.chevron_right,
                                size: 16,
                                color: Color(0xFFB91C1C),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],

                    // ==========================================
                    // SECTION 1: PROFILE & ORDERS
                    // ==========================================
                    const _SectionHeader(title: 'Профиль и заказы'),
                    _MenuItem(
                      icon: LucideIcons.user_pen,
                      title: 'Редактировать профиль',
                      subtitle: 'Личные данные, категории и авто',
                      onTap: () =>
                          _closeAndPush(context, AppRoutes.profileEdit),
                    ),
                    _MenuItem(
                      icon: LucideIcons.clipboard_list,
                      title: 'История заказов',
                      subtitle: 'Выполненные заявки и отчеты',
                      iconColor: const Color(0xFF059669),
                      onTap: () => _closeAndPush(
                        context,
                        '${AppRoutes.jobList}?status=COMPLETED',
                      ),
                    ),
                    _MenuItem(
                      icon: LucideIcons.bell,
                      title: 'Уведомления',
                      subtitle: 'Оповещения по заказам и системе',
                      iconColor: const Color(0xFF6366F1),
                      badgeCount: unreadNotifications,
                      onTap: () =>
                          _closeAndPush(context, AppRoutes.notifications),
                    ),

                    const Divider(height: 28, color: Color(0xFFF1F5F9)),

                    // ==========================================
                    // SECTION 2: FINANCES & PAYOUTS
                    // ==========================================
                    const _SectionHeader(title: 'Финансы и выплаты'),
                    _MenuItem(
                      icon: LucideIcons.wallet,
                      title: 'Кошелек и комиссии',
                      subtitle: walletSubtitle,
                      iconColor: walletStatusColor,
                      statusPill: walletStatusPill,
                      statusPillColor: walletStatusColor,
                      onTap: () =>
                          _closeAndPush(context, AppRoutes.workerWallet),
                    ),
                    _MenuItem(
                      icon: LucideIcons.credit_card,
                      title: 'Способы выплат',
                      subtitle: 'Привязанные карты для выплат',
                      iconColor: Colors.teal,
                      onTap: () =>
                          _closeAndPush(context, AppRoutes.paymentMethods),
                    ),
                    _MenuItem(
                      icon: LucideIcons.arrow_left_right,
                      title: 'Транзакции',
                      subtitle: 'История поступлений и списаний',
                      iconColor: const Color(0xFF2563EB),
                      onTap: () =>
                          _closeAndPush(context, AppRoutes.workerTransactions),
                    ),
                    _MenuItem(
                      icon: LucideIcons.file_text,
                      title: 'Реквизиты и ИНН',
                      subtitle: 'Налоговые и банковские данные',
                      iconColor: const Color(0xFF475569),
                      onTap: () =>
                          _closeAndPush(context, AppRoutes.workerStep4),
                    ),

                    const Divider(height: 28, color: Color(0xFFF1F5F9)),
                  ] else ...[
                    // ==========================================
                    // NOT LOGGED IN HEADER
                    // ==========================================
                    Container(
                      padding: const EdgeInsets.all(24),
                      margin: const EdgeInsets.only(bottom: 20),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: const Column(
                        children: [
                          Icon(
                            LucideIcons.user,
                            size: 40,
                            color: Color(0xFF0F172A),
                          ),
                          SizedBox(height: 12),
                          Text(
                            'Войдите, чтобы принимать заказы и зарабатывать.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Color(0xFF64748B),
                              fontSize: 13.5,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _MenuItem(
                      icon: LucideIcons.log_in,
                      title: 'Вход и Регистрация',
                      subtitle: 'Войти или создать аккаунт партнера',
                      onTap: () => _closeAndPush(context, AppRoutes.login),
                    ),
                    const Divider(height: 28, color: Color(0xFFF1F5F9)),
                  ],

                  // ==========================================
                  // SECTION 3: SUPPORT & ACCOUNT
                  // ==========================================
                  const _SectionHeader(title: 'Помощь'),
                  _MenuItem(
                    icon: LucideIcons.message_square_text,
                    title: 'Служба поддержки',
                    subtitle: 'Помощь и вопросы по заказам',
                    iconColor: const Color(0xFFF59E0B),
                    onTap: () {
                      if (!isAuthenticated) {
                        final encodedFrom = Uri.encodeComponent(
                          AppRoutes.support,
                        );
                        _closeAndPush(
                          context,
                          '${AppRoutes.login}?from=$encodedFrom',
                        );
                      } else {
                        _closeAndPush(context, AppRoutes.support);
                      }
                    },
                  ),
                  if (isAuthenticated) ...[
                    const Divider(height: 28, color: Color(0xFFF1F5F9)),
                    _MenuItem(
                      icon: LucideIcons.log_out,
                      title: 'Выйти',
                      subtitle: 'Завершить сеанс',
                      iconColor: Colors.red,
                      isDestructive: true,
                      showChevron: false,
                      onTap: () => _confirmAndLogout(context, ref),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
      child: Text(
        title.toUpperCase(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: Color(0xFF94A3B8),
        ),
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color iconColor;
  final bool isDestructive;
  final int badgeCount;
  final String? statusPill;
  final Color? statusPillColor;
  final bool showChevron;
  final VoidCallback onTap;

  const _MenuItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.iconColor = const Color(0xFF0F172A),
    this.isDestructive = false,
    this.badgeCount = 0,
    this.statusPill,
    this.statusPillColor,
    this.showChevron = true,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveColor = isDestructive ? Colors.red : iconColor;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: effectiveColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: effectiveColor, size: 21),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                      color: isDestructive
                          ? Colors.red
                          : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            if (badgeCount > 0) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  badgeCount > 99 ? '99+' : badgeCount.toString(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ] else if (statusPill != null) ...[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 92),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: (statusPillColor ?? const Color(0xFF0EA5E9))
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    statusPill!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: statusPillColor ?? const Color(0xFF0EA5E9),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
            if (showChevron) ...[
              const SizedBox(width: 4),
              const Icon(
                LucideIcons.chevron_right,
                size: 17,
                color: Color(0xFFCBD5E1),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
