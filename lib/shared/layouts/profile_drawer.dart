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

  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _brandKlin = Color(0xFFF59E0B);
  static const Color _brandCiti = Color(0xFF22C55E);

  String _extractWorkerId(Map<String, dynamic>? user) {
    if (user == null) return '';
    return (user['id'] ?? user['user_id'] ?? user['userId'] ?? '')
        .toString()
        .trim();
  }

  String _extractDisplayName(Map<String, dynamic>? user) {
    if (user == null) return 'Партнёр';

    final fullName = (user['name'] ?? '').toString().trim();
    if (fullName.isNotEmpty) return fullName;

    final first = (user['first_name'] ?? user['firstName'] ?? '')
        .toString()
        .trim();
    final last = (user['last_name'] ?? user['lastName'] ?? '')
        .toString()
        .trim();
    final combined = [first, last].where((s) => s.isNotEmpty).join(' ');
    return combined.isNotEmpty ? combined : 'Партнёр';
  }

  String _extractInitials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'К';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return '${parts[0].substring(0, 1)}${parts[1].substring(0, 1)}'
        .toUpperCase();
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Выйти из аккаунта?',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        content: const Text(
          'Вы перестанете получать push-уведомления о новых заказах до повторного входа.',
          style: TextStyle(color: _inkSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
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

  Widget _buildAvatarFallback(String initials) {
    return Container(
      width: 60,
      height: 60,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E293B), Color(0xFF334155)],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        initials,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _buildTopBrandBar(BuildContext context) {
    return Row(
      children: [
        // const Text.rich(
        //   TextSpan(
        //     children: [
        //       TextSpan(
        //         text: 'Klin',
        //         style: TextStyle(
        //           color: _brandKlin,
        //           fontSize: 20,
        //           fontWeight: FontWeight.w900,
        //           letterSpacing: -0.5,
        //         ),
        //       ),
        //       TextSpan(
        //         text: 'citi',
        //         style: TextStyle(
        //           color: _brandCiti,
        //           fontSize: 20,
        //           fontWeight: FontWeight.w900,
        //           letterSpacing: -0.5,
        //         ),
        //       ),
        //     ],
        //   ),
        // ),
        // const SizedBox(width: 8),
        // Container(
        //   padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        //   decoration: BoxDecoration(
        //     color: Colors.white.withValues(alpha: 0.1),
        //     borderRadius: BorderRadius.circular(20),
        //     border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        //   ),
        //   child: const Text(
        //     'ПАРТНЁР',
        //     style: TextStyle(
        //       color: Color(0xFFE2E8F0),
        //       fontSize: 9.5,
        //       fontWeight: FontWeight.w700,
        //       letterSpacing: 0.8,
        //     ),
        //   ),
        // ),
        const Spacer(),
        Material(
          color: Colors.white.withValues(alpha: 0.1),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => Navigator.of(context).pop(),
            child: const Padding(
              padding: EdgeInsets.all(8),
              child: Icon(LucideIcons.x, color: Colors.white, size: 18),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDarkHeader({
    required BuildContext context,
    required bool isAuthenticated,
    required bool isUploading,
    required String name,
    required String avatarUrl,
    required String? mobile,
    required String? email,
    required WorkerWalletSnapshot? wallet,
  }) {
    final topInset = MediaQuery.paddingOf(context).top;
    final bool hasAvatar = avatarUrl.isNotEmpty;
    final String initials = _extractInitials(name);
    final bool isCashBlocked = wallet?.isCashBlocked == true;
    final bool hasDebt = wallet?.hasDebt == true;

    final Color statusDotColor = isCashBlocked
        ? const Color(0xFFEF4444)
        : hasDebt
        ? const Color(0xFFF59E0B)
        : const Color(0xFF22C55E);

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF070D19), Color(0xFF0F172A), Color(0xFF132A2E)],
        ),
        // borderRadius: BorderRadius.only(
        //   topRight: Radius.circular(4),
        //   bottomLeft: Radius.circular(4),
        //   bottomRight: Radius.circular(4),
        // ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: -36,
            right: -36,
            child: IgnorePointer(
              child: Container(
                width: 140,
                height: 140,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _brandCiti.withValues(alpha: 0.1),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: -44,
            left: -28,
            child: IgnorePointer(
              child: Container(
                width: 120,
                height: 120,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _brandKlin.withValues(alpha: 0.08),
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, topInset + 14, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildTopBrandBar(context),
                const SizedBox(height: 20),

                if (isAuthenticated) ...[
                  InkWell(
                    onTap: () => _closeAndPush(context, AppRoutes.profileEdit),
                    borderRadius: BorderRadius.circular(16),
                    child: Row(
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(2.5),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.3),
                                  width: 1.5,
                                ),
                              ),
                              child: ClipOval(
                                child: SizedBox(
                                  width: 58,
                                  height: 58,
                                  child: hasAvatar
                                      ? CachedNetworkImage(
                                          imageUrl: avatarUrl,
                                          width: 58,
                                          height: 58,
                                          memCacheWidth: 160,
                                          memCacheHeight: 160,
                                          fit: BoxFit.cover,
                                          placeholder: (_, __) =>
                                              _buildAvatarFallback(initials),
                                          errorWidget: (_, __, ___) =>
                                              _buildAvatarFallback(initials),
                                        )
                                      : _buildAvatarFallback(initials),
                                ),
                              ),
                            ),
                            if (isUploading)
                              Positioned.fill(
                                child: Container(
                                  decoration: const BoxDecoration(
                                    color: Colors.black45,
                                    shape: BoxShape.circle,
                                  ),
                                  padding: const EdgeInsets.all(16),
                                  child: const CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2.5,
                                  ),
                                ),
                              )
                            else
                              Positioned(
                                right: 2,
                                bottom: 2,
                                child: Container(
                                  width: 14,
                                  height: 14,
                                  decoration: BoxDecoration(
                                    color: statusDotColor,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: _inkPrimary,
                                      width: 2.2,
                                    ),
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
                                  fontSize: 17,
                                  color: Colors.white,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              const SizedBox(height: 4),
                              if (mobile != null && mobile.trim().isNotEmpty)
                                Text(
                                  PhoneFormatter.format(mobile),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.78),
                                    fontSize: 13,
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
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.55,
                                      ),
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Icon(
                          LucideIcons.chevron_right,
                          size: 18,
                          color: Colors.white.withValues(alpha: 0.45),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Inline Wallet & Status Quick Pill inside Dark Hero
                  InkWell(
                    onTap: () => _closeAndPush(context, AppRoutes.workerWallet),
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isCashBlocked
                              ? const Color(0xFFEF4444).withValues(alpha: 0.5)
                              : Colors.white.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            LucideIcons.wallet,
                            size: 17,
                            color: isCashBlocked
                                ? const Color(0xFFFCA5A5)
                                : hasDebt
                                ? const Color(0xFFFCD34D)
                                : _brandCiti,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              wallet == null
                                  ? 'Кошелёк и комиссии'
                                  : hasDebt
                                  ? 'Комиссия к оплате'
                                  : 'Баланс кошелька',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.78),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (wallet != null)
                            Text(
                              hasDebt
                                  ? formatRubFromKopeks(wallet.debtKopeks)
                                  : formatRubFromKopeks(wallet.balanceKopeks),
                              style: TextStyle(
                                color: isCashBlocked
                                    ? const Color(0xFFFCA5A5)
                                    : hasDebt
                                    ? const Color(0xFFFCD34D)
                                    : Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          const SizedBox(width: 4),
                          Icon(
                            LucideIcons.chevron_right,
                            size: 15,
                            color: Colors.white.withValues(alpha: 0.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                ] else ...[
                  Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.18),
                          ),
                        ),
                        child: const Icon(
                          LucideIcons.briefcase,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Кабинет партнёра',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Войдите, чтобы принимать заказы и получать выплаты',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.7),
                                fontSize: 12.5,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: () => _closeAndPush(context, AppRoutes.login),
                      icon: const Icon(LucideIcons.log_in, size: 17),
                      label: const Text(
                        'Войти или стать партнёром',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: _inkPrimary,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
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

    final String avatarUrl =
        (user?['image']?.toString() ?? user?['photo']?.toString() ?? '').trim();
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
      270.0,
      360.0,
    );

    return Drawer(
      width: drawerWidth,
      backgroundColor: const Color(0xFFF8FAFC),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(24)),
      ),
      child: Column(
        children: [
          // Edge-to-edge Dark Hero Header
          _buildDarkHeader(
            context: context,
            isAuthenticated: isAuthenticated,
            isUploading: isUploading,
            name: name,
            avatarUrl: avatarUrl,
            mobile: mobile,
            email: email,
            wallet: wallet,
          ),

          // Scrollable Menu Body
          Expanded(
            child: SafeArea(
              top: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  if (isAuthenticated) ...[
                    // Cash-blocked alert banner
                    if (wallet != null && wallet.isCashBlocked) ...[
                      InkWell(
                        onTap: () =>
                            _closeAndPush(context, AppRoutes.workerWallet),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 16),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 11,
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
                                  'Приём наличных ограничен • Долг ${formatRubFromKopeks(wallet.debtKopeks)}',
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

                    const _SectionHeader(title: 'Профиль и заказы'),
                    _MenuGroupCard(
                      children: [
                        _MenuItem(
                          icon: LucideIcons.user_pen,
                          title: 'Редактировать профиль',
                          subtitle: 'Личные данные, категории и авто',
                          onTap: () =>
                              _closeAndPush(context, AppRoutes.profileEdit),
                        ),
                        const _MenuDivider(),
                        _MenuItem(
                          icon: LucideIcons.clipboard_list,
                          title: 'История заказов',
                          subtitle: 'Выполненные заявки и отчёты',
                          iconColor: const Color(0xFF059669),
                          onTap: () => _closeAndPush(
                            context,
                            '${AppRoutes.jobList}?status=COMPLETED',
                          ),
                        ),
                        const _MenuDivider(),
                        _MenuItem(
                          icon: LucideIcons.bell,
                          title: 'Уведомления',
                          subtitle: 'Оповещения по заказам и системе',
                          iconColor: const Color(0xFF6366F1),
                          badgeCount: unreadNotifications,
                          onTap: () =>
                              _closeAndPush(context, AppRoutes.notifications),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    const _SectionHeader(title: 'Финансы и выплаты'),
                    _MenuGroupCard(
                      children: [
                        _MenuItem(
                          icon: LucideIcons.wallet,
                          title: 'Кошелёк и комиссии',
                          subtitle: walletSubtitle,
                          iconColor: walletStatusColor,
                          statusPill: walletStatusPill,
                          statusPillColor: walletStatusColor,
                          onTap: () =>
                              _closeAndPush(context, AppRoutes.workerWallet),
                        ),
                        const _MenuDivider(),
                        _MenuItem(
                          icon: LucideIcons.credit_card,
                          title: 'Способы выплат',
                          subtitle: 'Привязанные карты для выплат',
                          iconColor: const Color(0xFF0D9488),
                          onTap: () =>
                              _closeAndPush(context, AppRoutes.paymentMethods),
                        ),
                        const _MenuDivider(),
                        _MenuItem(
                          icon: LucideIcons.arrow_left_right,
                          title: 'Транзакции',
                          subtitle: 'История поступлений и списаний',
                          iconColor: const Color(0xFF2563EB),
                          onTap: () => _closeAndPush(
                            context,
                            AppRoutes.workerTransactions,
                          ),
                        ),
                        const _MenuDivider(),
                        _MenuItem(
                          icon: LucideIcons.file_text,
                          title: 'Реквизиты и ИНН',
                          subtitle: 'Налоговые и банковские данные',
                          iconColor: const Color(0xFF475569),
                          onTap: () =>
                              _closeAndPush(context, AppRoutes.workerStep4),
                        ),
                      ],
                    ),
                  ],

                  if (isAuthenticated) ...[
                    const SizedBox(height: 16),
                    _MenuGroupCard(
                      children: [
                        _MenuItem(
                          icon: LucideIcons.log_out,
                          title: 'Выйти из аккаунта',
                          subtitle: 'Завершить текущий сеанс',
                          iconColor: const Color(0xFFDC2626),
                          isDestructive: true,
                          showChevron: false,
                          onTap: () => _confirmAndLogout(context, ref),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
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
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
      child: Text(
        title.toUpperCase(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
          color: Color(0xFF94A3B8),
        ),
      ),
    );
  }
}

class _MenuGroupCard extends StatelessWidget {
  final List<Widget> children;

  const _MenuGroupCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

class _MenuDivider extends StatelessWidget {
  const _MenuDivider();

  @override
  Widget build(BuildContext context) {
    return const Divider(
      height: 1,
      indent: 62,
      endIndent: 14,
      color: Color(0xFFF1F5F9),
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
    final effectiveColor = isDestructive ? const Color(0xFFDC2626) : iconColor;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: effectiveColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: effectiveColor, size: 19),
              ),
              const SizedBox(width: 12),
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
                        fontSize: 14,
                        color: isDestructive
                            ? const Color(0xFFDC2626)
                            : const Color(0xFF0F172A),
                      ),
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
              if (badgeCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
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
                  constraints: const BoxConstraints(maxWidth: 88),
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
                  size: 16,
                  color: Color(0xFFCBD5E1),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
