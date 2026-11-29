import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/route_names.dart';
import '../providers/worker_wallet_provider.dart';

/// Top-level background handler registered in main.dart via:
/// FirebaseMessaging.onBackgroundMessage(workerWalletFcmBackgroundHandler);
@pragma('vm:entry-point')
Future<void> workerWalletFcmBackgroundHandler(RemoteMessage message) async {
  // Keep lightweight and UI-free; OS renders notification messages in background
}

class WorkerWalletFcmHandler {
  static const Set<String> _walletSubTypes = {
    'WORKER_WALLET_DEBT_WARNING',
    'WORKER_CASH_BLOCKED',
    'WORKER_DEBT_SETTLED',
  };

  static const Set<String> _cashJobSubTypes = {
    'WORKER_CASH_COLLECTION_REQUIRED',
    'ADMIN_CASH_DISPUTE',
  };

  final WidgetRef _ref;
  final GoRouter _router;
  final GlobalKey<ScaffoldMessengerState> _messengerKey;
  final String Function() _getCurrentWorkerId;
  final VoidCallback? _onRefreshWorkerJobs;

  StreamSubscription<RemoteMessage>? _foregroundSub;
  StreamSubscription<RemoteMessage>? _openedAppSub;

  WorkerWalletFcmHandler({
    required WidgetRef ref,
    required GoRouter router,
    required GlobalKey<ScaffoldMessengerState> messengerKey,
    required String Function() getCurrentWorkerId,
    VoidCallback? onRefreshWorkerJobs,
  }) : _ref = ref,
       _router = router,
       _messengerKey = messengerKey,
       _getCurrentWorkerId = getCurrentWorkerId,
       _onRefreshWorkerJobs = onRefreshWorkerJobs;

  Future<void> init() async {
    // 1. Terminated state tap (cold start)
    final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
    if (initialMessage != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _handleTapNavigation(initialMessage);
      });
    }

    // 2. Background state tap
    _openedAppSub = FirebaseMessaging.onMessageOpenedApp.listen(
      _handleTapNavigation,
    );

    // 3. Foreground arrival -> refresh providers + show actionable in-app banner
    _foregroundSub = FirebaseMessaging.onMessage.listen(_handleForeground);
  }

  void dispose() {
    _foregroundSub?.cancel();
    _openedAppSub?.cancel();
  }

  String _extractSubType(Map<String, dynamic> data) {
    return (data['subType'] ?? data['type'] ?? '').toString().toUpperCase();
  }

  void _refreshRelevantProviders(String subType) {
    final workerId = _getCurrentWorkerId();
    if (workerId.isNotEmpty) {
      _ref.invalidate(workerWalletLedgerProvider(workerId));
    }
    if (_cashJobSubTypes.contains(subType)) {
      _onRefreshWorkerJobs?.call();
    }
  }

  void _handleForeground(RemoteMessage message) {
    final data = message.data;
    final subType = _extractSubType(data);
    final isWalletEvent = _walletSubTypes.contains(subType);
    final isCashJobEvent = _cashJobSubTypes.contains(subType);

    if (!isWalletEvent && !isCashJobEvent) return;

    _refreshRelevantProviders(subType);

    final title =
        message.notification?.title ??
        (isWalletEvent ? 'Кошелек Klinciti' : 'Оплата наличными');
    final body = message.notification?.body ?? '';
    final isCritical =
        subType == 'WORKER_CASH_BLOCKED' || subType == 'ADMIN_CASH_DISPUTE';

    _messengerKey.currentState?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
        backgroundColor: isCritical
            ? const Color(0xFFB91C1C)
            : const Color(0xFF0F172A),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            if (body.isNotEmpty)
              Text(
                body,
                style: const TextStyle(fontSize: 12.5, color: Colors.white70),
              ),
          ],
        ),
        action: SnackBarAction(
          label: 'Открыть',
          textColor: const Color(0xFF38BDF8),
          onPressed: () => _handleTapNavigation(message),
        ),
      ),
    );
  }

  void _handleTapNavigation(RemoteMessage message) {
    final data = message.data;
    final subType = _extractSubType(data);
    final jobId = (data['jobId'] ?? '').toString().trim();

    _refreshRelevantProviders(subType);

    if (_walletSubTypes.contains(subType)) {
      _router.push(AppRoutes.workerWallet);
      return;
    }

    if (_cashJobSubTypes.contains(subType) && jobId.isNotEmpty) {
      _router.push('${AppRoutes.jobDetail}/$jobId');
    }
  }
}
