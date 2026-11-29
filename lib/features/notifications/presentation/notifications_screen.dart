import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../shared/widgets/global_error_widget.dart';
import '../providers/notification_provider.dart';

class NotifStyle {
  final IconData icon;
  final Color bgColor;
  final Color iconColor;

  const NotifStyle(this.icon, this.bgColor, this.iconColor);
}

bool _isWalletNotification(String type, String subType, String url) {
  return subType.startsWith('COMMISSION_') ||
      subType.startsWith('CASH_MANUAL_') ||
      subType.contains('WALLET') ||
      subType.contains('DEBT') ||
      type.contains('WALLET') ||
      url == '/wallet' ||
      url.startsWith('/wallet/');
}

NotifStyle _getStyle(String type, String subType, String url) {
  final upperType = type.toUpperCase();
  final upperSub = subType.toUpperCase();

  if (_isWalletNotification(upperType, upperSub, url)) {
    final isDanger =
        upperSub.contains('BLOCKED') ||
        upperSub.contains('BAN') ||
        upperSub.contains('WARNING');
    return NotifStyle(
      LucideIcons.wallet,
      isDanger ? Colors.red.shade50 : Colors.orange.shade50,
      isDanger ? Colors.red.shade600 : Colors.orange.shade700,
    );
  }
  if (upperType == 'PAYOUT' ||
      upperType == 'PAYOUT_CONTROL' ||
      upperType == 'PAYMENT' ||
      upperType == 'CARD_LINKED') {
    return NotifStyle(
      LucideIcons.banknote,
      Colors.amber.shade50,
      Colors.amber.shade700,
    );
  }
  if (upperType.contains('JOB') || upperType.contains('ORDER')) {
    return NotifStyle(
      LucideIcons.package,
      Colors.blue.shade50,
      Colors.blue.shade600,
    );
  }
  if (upperType.contains('CHAT') || upperType.contains('MESSAGE')) {
    return NotifStyle(
      LucideIcons.message_square,
      Colors.green.shade50,
      Colors.green.shade600,
    );
  }
  if (upperType.contains('ALERT') ||
      upperType.contains('REJECT') ||
      upperType.contains('DISPUTE') ||
      upperSub.contains('DISPUTE')) {
    return NotifStyle(
      LucideIcons.triangle_alert,
      Colors.red.shade50,
      Colors.red.shade600,
    );
  }
  return NotifStyle(
    LucideIcons.info,
    Colors.grey.shade100,
    Colors.grey.shade600,
  );
}

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  void _handleNotificationTap(
    BuildContext context,
    NotificationNotifier notifier,
    NotificationModel notif,
  ) {
    if (!notif.isRead) {
      notifier.markAsRead(notif.id);
    }

    final data = notif.data ?? const <String, dynamic>{};
    final String notifType = (data['type']?.toString() ?? notif.type)
        .toUpperCase();
    final String subType = (data['subType']?.toString() ?? '').toUpperCase();
    final String rawUrl = (notif.link ?? data['url']?.toString() ?? '').trim();
    final String? sessionId =
        data['sessionId']?.toString() ?? data['chatSessionId']?.toString();
    final String? partnerId =
        data['partnerId']?.toString() ?? data['senderId']?.toString();
    final String? jobId =
        data['jobId']?.toString() ?? data['orderId']?.toString();

    // 1. Wallet / Commission / Manual Cash Ban alerts
    if (_isWalletNotification(notifType, subType, rawUrl)) {
      context.push(AppRoutes.workerWallet);
      return;
    }

    // 2. Payouts & Linked Cards
    if (notifType == 'CARD_LINKED') {
      context.push(AppRoutes.paymentMethods);
      return;
    }
    if (notifType == 'PAYOUT' ||
        notifType == 'PAYOUT_CONTROL' ||
        notifType == 'PAYMENT') {
      context.push(AppRoutes.workerTransactions);
      return;
    }

    // 3. Direct Job Detail routing
    if (jobId != null && jobId.isNotEmpty) {
      context.push('${AppRoutes.jobDetail}/$jobId');
      return;
    }

    // 4. Direct Chat Room routing
    if (sessionId != null && sessionId.isNotEmpty) {
      final uri = Uri(
        path: '${AppRoutes.chatDetail}/$sessionId',
        queryParameters: {
          if (partnerId != null && partnerId.isNotEmpty) 'partnerId': partnerId,
        },
      );
      context.push(uri.toString());
      return;
    }

    // 5. Parse backend `url` safely
    if (rawUrl.isNotEmpty && rawUrl != '/' && !rawUrl.startsWith('//')) {
      if (rawUrl == '/support') {
        context.push(AppRoutes.support);
        return;
      }
      if (rawUrl.startsWith('/chat/')) {
        final parts = rawUrl.split('/').where((s) => s.isNotEmpty).toList();
        if (parts.length >= 2) {
          final parsedSessionId = parts[1];
          final parsedPartnerId = parts.length >= 3 ? parts[2] : '';
          final uri = Uri(
            path: '${AppRoutes.chatDetail}/$parsedSessionId',
            queryParameters: {
              if (parsedPartnerId.isNotEmpty) 'partnerId': parsedPartnerId,
            },
          );
          context.push(uri.toString());
          return;
        }
      }
      if (rawUrl.startsWith('/chat-detail/')) {
        final parsedSessionId = rawUrl.replaceFirst('/chat-detail/', '');
        if (parsedSessionId.isNotEmpty) {
          context.push('${AppRoutes.chatDetail}/$parsedSessionId');
          return;
        }
      }
      if (rawUrl.startsWith('/jobs/list')) {
        context.push(rawUrl);
        return;
      }
      if (rawUrl.startsWith('/jobs/detail/')) {
        final parsedJobId = rawUrl
            .replaceFirst('/jobs/detail/', '')
            .split('/')
            .first;
        if (parsedJobId.isNotEmpty) {
          context.push('${AppRoutes.jobDetail}/$parsedJobId');
          return;
        }
      }
      if (rawUrl.startsWith('/jobs/')) {
        final parsedJobId = rawUrl.replaceFirst('/jobs/', '').split('/').first;
        if (parsedJobId.isNotEmpty &&
            parsedJobId != 'detail' &&
            parsedJobId != 'list') {
          context.push('${AppRoutes.jobDetail}/$parsedJobId');
          return;
        }
      }

      // Shell tabs must use `go`, not `push`
      if (rawUrl == AppRoutes.home ||
          rawUrl == AppRoutes.jobDashboard ||
          rawUrl == AppRoutes.chatList) {
        context.go(rawUrl);
        return;
      }

      if (rawUrl.startsWith('/') && rawUrl != AppRoutes.notifications) {
        context.push(rawUrl);
        return;
      }
    }

    // 6. Fallback by notification type
    if (notifType.contains('JOB') || notifType.contains('ORDER')) {
      context.go(AppRoutes.jobDashboard);
    } else if (notifType.contains('CHAT')) {
      context.go(AppRoutes.chatList);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notificationsAsync = ref.watch(notificationsProvider);
    final unreadCount = ref.watch(unreadCountProvider);
    final notifier = ref.read(notificationsProvider.notifier);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        foregroundColor: const Color(0xFF0F172A),
        title: const Text(
          'Уведомления',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        actions: [
          if (unreadCount > 0)
            TextButton.icon(
              onPressed: () => notifier.markAllAsRead(),
              icon: const Icon(
                LucideIcons.check_check,
                size: 18,
                color: Color(0xFF0F172A),
              ),
              label: const Text(
                'Прочитать все',
                style: TextStyle(
                  color: Color(0xFF0F172A),
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
        ],
      ),
      body: notificationsAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: Color(0xFF0F172A)),
        ),
        error: (error, _) {
          final apiError = ApiException.fromDioException(error);
          return GlobalErrorWidget(
            message: apiError.message,
            onRetry: () => notifier.fetchInitial(),
          );
        },
        data: (notifications) {
          if (notifications.isEmpty) {
            return RefreshIndicator(
              color: const Color(0xFF0F172A),
              onRefresh: () => notifier.fetchInitial(),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 96,
                              height: 96,
                              decoration: BoxDecoration(
                                color: Colors.grey.shade100,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                LucideIcons.bell,
                                size: 40,
                                color: Colors.grey.shade400,
                              ),
                            ),
                            const SizedBox(height: 24),
                            const Text(
                              'У вас нет уведомлений',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Здесь будут появляться сообщения о статусе заказов, ответы поддержки и системные оповещения.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.grey,
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          return RefreshIndicator(
            color: const Color(0xFF0F172A),
            onRefresh: () => notifier.fetchInitial(),
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 24),
              itemCount: notifications.length,
              separatorBuilder: (context, index) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final notif = notifications[index];
                final String notifType =
                    notif.data?['type']?.toString() ?? notif.type;
                final String subType = notif.data?['subType']?.toString() ?? '';
                final String url =
                    (notif.link ?? notif.data?['url']?.toString() ?? '').trim();
                final style = _getStyle(notifType, subType, url);

                return Material(
                  color: !notif.isRead
                      ? const Color(0xFF0F172A).withValues(alpha: 0.04)
                      : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () =>
                        _handleNotificationTap(context, notifier, notif),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: !notif.isRead
                              ? const Color(0xFF0F172A).withValues(alpha: 0.22)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: style.bgColor,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              style.icon,
                              color: style.iconColor,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  notif.title,
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: !notif.isRead
                                        ? FontWeight.bold
                                        : FontWeight.w600,
                                    color: !notif.isRead
                                        ? const Color(0xFF0F172A)
                                        : Colors.grey.shade700,
                                  ),
                                ),
                                if (notif.message.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    notif.message,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: !notif.isRead
                                          ? Colors.black87
                                          : Colors.grey.shade500,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 8),
                                Text(
                                  DateFormatter.formatTimeAgo(
                                    (DateTime.tryParse(notif.createdAt) ??
                                            DateTime.now())
                                        .toLocal(),
                                  ),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.grey.shade400,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!notif.isRead)
                            const Padding(
                              padding: EdgeInsets.only(top: 6, left: 8),
                              child: Icon(
                                Icons.circle,
                                size: 10,
                                color: Color(0xFF3B82F6),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
