import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/providers/auth_provider.dart';
import '../../features/chat/providers/active_chat_provider.dart';
import '../../features/jobs/providers/job_provider.dart';
import '../../features/profile/providers/profile_provider.dart';
import '../../features/reviews/providers/review_provider.dart';
import '../../features/wallet/providers/worker_wallet_provider.dart';
import '../network/api_client.dart';
import '../router/app_router.dart';
import '../router/route_names.dart';
import '../socket/socket_service.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  log('Background Worker FCM received: ${message.messageId}');
}

final notificationServiceProvider = Provider<NotificationService>((ref) {
  final service = NotificationService(
    ref.watch(apiClientProvider),
    rootNavigatorKey,
    ref.watch(socketServiceProvider),
    ref,
  );
  ref.onDispose(service.dispose);
  return service;
});

class NotificationService with WidgetsBindingObserver {
  static const String _urgentChannelId = 'klinciti_high_priority';
  static const String _generalChannelId = 'klinciti_general';
  static const String _androidNotificationIcon = '@drawable/ic_stat_klinciti';
  // Keep in sync with android/app/src/main/res/values/colors.xml
  static const Color _androidNotificationColor = Color(0xFF0F172A);
  static const Duration _dedupeWindow = Duration(seconds: 60);

  static const Set<String> _walletSubTypes = {
    'COMMISSION_WARNING',
    'COMMISSION_BLOCKED',
    'COMMISSION_UNBLOCKED',
    'COMMISSION_REMINDER',
    'COMMISSION_SETTLED',
    'CASH_MANUAL_BAN',
    'CASH_MANUAL_UNBAN',
    'WALLET_ADJUSTED',
    'ACCOUNT_UNSUSPENDED',
    'WORKER_WALLET_DEBT_WARNING',
    'WORKER_CASH_BLOCKED',
    'WORKER_CASH_UNBLOCKED',
    'WORKER_CASH_WARNING',
    'WORKER_DEBT_SETTLED',
    'WALLET_DEBT_WARNING',
    'WALLET_BLOCKED',
    'WALLET',
  };

  static const Set<String> _cashJobSubTypes = {
    'WORKER_CASH_COLLECTION_REQUIRED',
    'ADMIN_CASH_DISPUTE',
    'CASH_CONFIRMED',
  };

  static const Set<String> _reviewSubTypes = {
    'REVIEW_PROMPT',
    'NEW_REVIEW_RECEIVED',
    'REVIEW_ADMIN_REPLY_RECEIVED',
    'REVIEW_APPEAL_RESOLVED',
  };

  static const Set<String> _moderationSubTypes = {
    'WORKER_APPROVED',
    'WORKER_REJECTED',
    'MODERATION_APPROVED',
    'MODERATION_REJECTED',
    'KYC_APPROVED',
    'KYC_REJECTED',
  };

  final FirebaseMessaging _fcm = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localPlugin =
      FlutterLocalNotificationsPlugin();

  final ApiClient _apiClient;
  final GlobalKey<NavigatorState> _navigatorKey;
  final SocketService _socketService;
  final Ref _ref;

  final Map<String, DateTime> _recentNotificationIds = {};

  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<RemoteMessage>? _onMessageSub;
  StreamSubscription<RemoteMessage>? _onMessageOpenedSub;

  bool _isInitialized = false;
  bool _isLocalPluginReady = false;
  bool _isDisposed = false;
  bool _isAppInForeground = true;
  String? _lastRegisteredToken;
  String? _lastRegisteredUserId;

  NotificationService(
    this._apiClient,
    this._navigatorKey,
    this._socketService,
    this._ref,
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isAppInForeground = state == AppLifecycleState.resumed;
  }

  void dispose() {
    _isDisposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _socketService.stopListening('notification', _handleSocketMessage);
    _tokenRefreshSub?.cancel();
    _onMessageSub?.cancel();
    _onMessageOpenedSub?.cancel();
  }

  Future<void> initialize() async {
    if (_isInitialized || _isDisposed) return;
    _isInitialized = true;

    WidgetsBinding.instance.addObserver(this);
    final currentLifecycle = WidgetsBinding.instance.lifecycleState;
    _isAppInForeground =
        currentLifecycle == null ||
        currentLifecycle == AppLifecycleState.resumed;

    await _initLocalNotifications();
    _socketService.listen('notification', _handleSocketMessage);

    // 1. Background -> Foreground FCM tap
    _onMessageOpenedSub = FirebaseMessaging.onMessageOpenedApp.listen((msg) {
      if (_isDisposed) return;
      final data = Map<String, dynamic>.from(msg.data);
      if (!_matchesWorkerContext(data)) return;
      _refreshStateForEvent(data);
      _routeFromData(data);
    });

    // 2. Terminated -> Launched via FCM or local notification tap
    RemoteMessage? initialMessage;
    try {
      initialMessage = await _fcm.getInitialMessage();
    } catch (e) {
      log('⚠️ Failed to read initial Worker FCM message: $e');
    }

    if (initialMessage != null) {
      final data = Map<String, dynamic>.from(initialMessage.data);
      if (_matchesWorkerContext(data)) {
        _scheduleTerminatedRoute(data);
      }
    } else {
      try {
        final launchDetails = await _localPlugin
            .getNotificationAppLaunchDetails();
        final launchPayload = launchDetails?.notificationResponse?.payload;
        if (launchDetails?.didNotificationLaunchApp == true &&
            launchPayload != null &&
            launchPayload.isNotEmpty) {
          final decoded = _decodeJsonMap(launchPayload);
          if (decoded != null && _matchesWorkerContext(decoded)) {
            _scheduleTerminatedRoute(decoded);
          }
        }
      } catch (e) {
        log('⚠️ Failed to read Worker local launch details: $e');
      }
    }

    // 3. Subscribe unconditionally so live refreshes and late OS permission toggles work
    _tokenRefreshSub = _fcm.onTokenRefresh.listen((newToken) {
      if (_isDisposed || !_ref.read(isAuthenticatedProvider)) return;
      unawaited(_registerDeviceToken(newToken, forceRegister: true));
    });

    _onMessageSub = FirebaseMessaging.onMessage.listen(
      _handleFcmForegroundMessage,
    );

    // 4. Request real alert permission (provisional: false ensures iOS shows the prompt)
    try {
      final settings = await _fcm.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );

      if (_isDisposed) return;

      if (settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional) {
        if (!kIsWeb && Platform.isIOS) {
          await _fcm.setForegroundNotificationPresentationOptions(
            alert: false,
            badge: true,
            sound: false,
          );
        }
      }
    } catch (e) {
      log('⚠️ Worker FCM permission setup failed (non-GMS device?): $e');
    }
  }

  /// Waits for both `rootNavigatorKey` and `checkInitialAuth()` to finish
  /// before routing a cold-start notification tap.
  void _scheduleTerminatedRoute(Map<String, dynamic> data, {int attempt = 0}) {
    if (_isDisposed || attempt > 12) return;

    Future.delayed(Duration(milliseconds: attempt == 0 ? 350 : 250), () {
      if (_isDisposed) return;
      final navContext = _navigatorKey.currentContext;
      final isAuth = _ref.read(isAuthenticatedProvider);

      if (navContext == null || !navContext.mounted || !isAuth) {
        _scheduleTerminatedRoute(data, attempt: attempt + 1);
        return;
      }

      _refreshStateForEvent(data);
      _routeFromData(data);
    });
  }

  Future<void> _initLocalNotifications() async {
    if (_isLocalPluginReady) return;

    final androidPlugin = _localPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();

    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        _urgentChannelId,
        'Важные уведомления',
        description: 'Уведомления о новых заказах, выплатах и сообщениях',
        importance: Importance.max,
        enableVibration: true,
        playSound: true,
      ),
    );

    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        _generalChannelId,
        'Новости и обновления',
        description: 'Акции, поздравления и общие новости Klinciti',
        importance: Importance.defaultImportance,
        enableVibration: false,
        playSound: true,
      ),
    );

    const androidInit = AndroidInitializationSettings(_androidNotificationIcon);
    const iosInit = DarwinInitializationSettings();

    await _localPlugin.initialize(
      const InitializationSettings(android: androidInit, iOS: iosInit),
      onDidReceiveNotificationResponse: _onSelectNotification,
    );

    _isLocalPluginReady = true;
  }

  String? _firstNonEmpty(List<dynamic> candidates) {
    for (final item in candidates) {
      final value = item?.toString().trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  Map<String, dynamic>? _decodeJsonMap(dynamic raw) {
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    return null;
  }

  /// Accepts notifications targeted to WORKER or unscoped broadcasts (null/empty).
  bool _matchesWorkerContext(Map<String, dynamic> data) {
    final nested = _decodeJsonMap(data['data']);
    final raw = _firstNonEmpty([
      data['appContext'],
      data['app_context'],
      nested?['appContext'],
      nested?['app_context'],
    ])?.toUpperCase();
    if (raw == null) return true;
    return raw == kAppContext;
  }

  // ==============================================================
  // AUTH BRIDGES
  // ==============================================================

  Future<void> registerTokenAfterLogin() async {
    if (_isDisposed) return;
    try {
      final fcmToken = await _fcm.getToken().timeout(
        const Duration(seconds: 8),
      );
      if (fcmToken != null && fcmToken.trim().isNotEmpty) {
        await _registerDeviceToken(fcmToken, forceRegister: true);
      }
    } catch (e) {
      log('❌ Failed to register worker FCM token after login: $e');
    }
  }

  Future<void> unregisterTokenOnLogout() async {
    try {
      String? fcmToken;
      try {
        fcmToken = await _fcm.getToken().timeout(const Duration(seconds: 3));
      } catch (_) {
        fcmToken = _lastRegisteredToken;
      }

      await _apiClient.dio.post(
        '/fcm/remove-fcm',
        data: {
          if (fcmToken != null && fcmToken.trim().isNotEmpty)
            'fcmToken': fcmToken.trim(),
          'appContext': kAppContext,
        },
      );
      log('✅ Worker FCM token unregistered on logout');
    } catch (e) {
      log('⚠️ Failed to unregister worker FCM token on logout: $e');
    } finally {
      _lastRegisteredToken = null;
      _lastRegisteredUserId = null;
      _recentNotificationIds.clear();
      if (_isLocalPluginReady) {
        try {
          await _localPlugin.cancelAll();
        } catch (_) {}
      }
    }
  }

  Future<void> unsubscribeFromTopics(String? mobile) async {
    if (kIsWeb) return;
    try {
      final topics = <String>[
        'kilinciti_workers_topic',
        'klinciti_workers_topic',
        'kilinciti_customers_topic',
        'klinciti_customers_topic',
      ];

      final legacyTopic = _buildMobileTopic(mobile);
      if (legacyTopic.isNotEmpty) {
        topics.add(legacyTopic);
        topics.add('${legacyTopic}_${kAppContext.toLowerCase()}');
      }

      await Future.wait(
        topics.map((t) => _fcm.unsubscribeFromTopic(t).catchError((_) {})),
      );
    } catch (_) {}
  }

  String _buildMobileTopic(String? mobile) {
    if (mobile == null || mobile.trim().isEmpty) return '';
    final String digits = mobile.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 11 &&
        (digits.startsWith('7') || digits.startsWith('8'))) {
      return 'user_${digits.substring(1)}';
    }
    return digits.isNotEmpty ? 'user_$digits' : '';
  }

  // ==============================================================
  // LIVE RIVERPOD STATE INVALIDATION FOR WALLET, JOBS, REVIEWS & MODERATION
  // ==============================================================

  bool _isWalletEvent(String type, String subType, String rawUrl) {
    final path = Uri.tryParse(rawUrl)?.path ?? rawUrl;
    return _walletSubTypes.contains(subType) ||
        _walletSubTypes.contains(type) ||
        subType.startsWith('COMMISSION_') ||
        subType.startsWith('CASH_MANUAL_') ||
        subType.contains('WALLET') ||
        subType.contains('DEBT') ||
        path == '/wallet' ||
        path.startsWith('/wallet/');
  }

  bool _isModerationEvent(String type, String subType) {
    return _moderationSubTypes.contains(subType) ||
        type == 'MODERATION' ||
        type == 'KYC' ||
        subType.startsWith('MODERATION_') ||
        subType.startsWith('KYC_');
  }

  String _currentWorkerId() {
    try {
      final user = _ref.read(currentUserProvider);
      return _firstNonEmpty([user?['id'], user?['user_id'], user?['userId']]) ??
          '';
    } catch (_) {
      return '';
    }
  }

  void _refreshStateForEvent(Map<String, dynamic> data) {
    if (_isDisposed || !_ref.read(isAuthenticatedProvider)) return;

    final type = data['type']?.toString().trim().toUpperCase() ?? '';
    final subType = data['subType']?.toString().trim().toUpperCase() ?? '';
    final rawUrl = data['url']?.toString().trim() ?? '';
    final jobId = _firstNonEmpty([data['jobId'], data['orderId']]) ?? '';

    final isWalletEvent = _isWalletEvent(type, subType, rawUrl);
    final isReviewEvent = _reviewSubTypes.contains(subType);
    final isCashOrJobEvent =
        _cashJobSubTypes.contains(subType) ||
        isReviewEvent ||
        type.contains('JOB') ||
        type == 'PAYMENT' ||
        jobId.isNotEmpty;

    if (isWalletEvent || _cashJobSubTypes.contains(subType)) {
      final workerId = _currentWorkerId();
      if (workerId.isNotEmpty) {
        _ref.invalidate(workerWalletLedgerProvider(workerId));
      }
    }

    if (isCashOrJobEvent) {
      _ref.invalidate(jobStatsProvider);
      _ref.invalidate(jobsByStatusProvider);
      if (jobId.isNotEmpty) {
        _ref.invalidate(jobDetailProvider(jobId));
        _ref.invalidate(jobReviewStatusProvider(jobId));
      }
    }

    if (_isModerationEvent(type, subType) ||
        subType == 'NEW_REVIEW_RECEIVED' ||
        subType == 'REVIEW_APPEAL_RESOLVED') {
      _ref.invalidate(workerProfileProvider);
    }
  }

  // ==============================================================
  // INCOMING EVENT PROCESSING & DEDUPLICATION
  // ==============================================================

  void _processIncomingNotification({
    required String id,
    required String title,
    required String body,
    required Map<String, dynamic> payloadData,
    bool fromSocket = false,
  }) {
    if (_isDisposed || !_isLocalPluginReady) return;
    if (!_ref.read(isAuthenticatedProvider)) return;
    if (!_matchesWorkerContext(payloadData)) return;

    // Keep Riverpod providers synced even when native OS FCM displays the background alert
    _refreshStateForEvent(payloadData);

    // Prevent local banner from racing Android/iOS native FCM while backgrounded/locked
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final isForeground =
        _isAppInForeground &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    if (fromSocket && !isForeground) return;

    final cleanId = id.trim().isNotEmpty
        ? id.trim()
        : DateTime.now().microsecondsSinceEpoch.toString();

    final now = DateTime.now();
    _recentNotificationIds.removeWhere(
      (_, timestamp) => now.difference(timestamp) > _dedupeWindow,
    );

    if (_recentNotificationIds.containsKey(cleanId)) return;
    _recentNotificationIds[cleanId] = now;

    final type = payloadData['type']?.toString().trim().toUpperCase() ?? '';
    final sessionId = _firstNonEmpty([
      payloadData['sessionId'],
      payloadData['chatSessionId'],
      payloadData['chat_session_id'],
      payloadData['chatId'],
    ]);
    final partnerId = _firstNonEmpty([
      payloadData['partnerId'],
      payloadData['senderId'],
      payloadData['sender_id'],
    ]);

    final activeSessionId = _ref.read(activeChatSessionProvider);
    if (activeSessionId != null && activeSessionId.isNotEmpty) {
      final matchesActiveRoom =
          (sessionId != null && activeSessionId == sessionId) ||
          (partnerId != null && activeSessionId == 'new_$partnerId');
      if (matchesActiveRoom) {
        return;
      }
    }

    final context = _navigatorKey.currentContext;
    if (context != null && context.mounted) {
      try {
        final router = GoRouter.of(context);
        final currentRoute = router.routerDelegate.currentConfiguration.uri
            .toString();

        if (type.contains('CHAT') &&
            sessionId != null &&
            currentRoute.contains('${AppRoutes.chatDetail}/$sessionId')) {
          return;
        }
      } catch (e) {
        log('⚠️ Route check failed, proceeding to show notification: $e');
      }
    }

    String stringifiedPayload = '{}';
    try {
      stringifiedPayload = jsonEncode(payloadData);
    } catch (_) {}

    final isUrgent =
        (payloadData['urgency']?.toString().trim().toUpperCase() ?? 'URGENT') !=
        'NORMAL';

    // Matches Android FCM native notify(gcm.n.tag, 0) so identical IDs replace in place
    final int notificationIntId = (!kIsWeb && Platform.isAndroid)
        ? 0
        : (cleanId.hashCode & 0x7FFFFFFF);

    unawaited(
      _localPlugin
          .show(
            notificationIntId,
            title,
            body,
            NotificationDetails(
              android: AndroidNotificationDetails(
                isUrgent ? _urgentChannelId : _generalChannelId,
                isUrgent ? 'Важные уведомления' : 'Новости и обновления',
                channelDescription: isUrgent
                    ? 'Уведомления о новых заказах, выплатах и сообщениях'
                    : 'Акции, поздравления и общие новости Klinciti',
                icon: _androidNotificationIcon,
                tag: cleanId,
                color: _androidNotificationColor,
                importance: isUrgent
                    ? Importance.max
                    : Importance.defaultImportance,
                priority: isUrgent ? Priority.high : Priority.defaultPriority,
                enableVibration: isUrgent,
                playSound: true,
              ),
              iOS: DarwinNotificationDetails(
                presentAlert: true,
                presentBadge: true,
                presentSound: isUrgent,
                interruptionLevel: isUrgent
                    ? InterruptionLevel.timeSensitive
                    : InterruptionLevel.active,
              ),
            ),
            payload: stringifiedPayload,
          )
          .catchError((Object e) {
            log('⚠️ Failed to display local worker notification: $e');
          }),
    );
  }

  Future<void> _registerDeviceToken(
    String fcmToken, {
    bool forceRegister = false,
  }) async {
    if (_isDisposed) return;

    final cleanFcmToken = fcmToken.trim();
    if (cleanFcmToken.isEmpty) return;

    final currentUserId = _currentWorkerId();
    if (!forceRegister &&
        _lastRegisteredToken == cleanFcmToken &&
        _lastRegisteredUserId == currentUserId &&
        currentUserId.isNotEmpty) {
      return;
    }

    try {
      final token = await _apiClient.getToken();
      if (token == null || token.trim().isEmpty) return;

      final String deviceType = kIsWeb
          ? 'WEB'
          : (Platform.isIOS ? 'IOS' : 'ANDROID');

      await _apiClient.dio.post(
        '/fcm/save-fcm',
        data: {
          'fcmToken': cleanFcmToken,
          'deviceType': deviceType,
          'appContext': kAppContext,
        },
      );

      _lastRegisteredToken = cleanFcmToken;
      _lastRegisteredUserId = currentUserId;
      log('✅ Worker FCM Token registered ($deviceType)');
    } catch (e) {
      log('❌ Worker FCM Token registration failed: $e');
    }
  }

  void _handleFcmForegroundMessage(RemoteMessage message) {
    if (_isDisposed) return;
    final data = Map<String, dynamic>.from(message.data);
    if (!_matchesWorkerContext(data)) return;

    final title = _firstNonEmpty([message.notification?.title, data['title']]);
    final body = _firstNonEmpty([message.notification?.body, data['body']]);

    // Still refresh wallet / jobs / moderation state on silent data-only pushes
    if (title == null && body == null) {
      _refreshStateForEvent(data);
      return;
    }

    final sharedId =
        _firstNonEmpty([
          data['notificationId'],
          data['id'],
          message.messageId,
        ]) ??
        DateTime.now().microsecondsSinceEpoch.toString();

    _processIncomingNotification(
      id: sharedId,
      title: title ?? 'Уведомление',
      body: body ?? '',
      payloadData: data,
    );
  }

  void _handleSocketMessage(dynamic payload) {
    if (_isDisposed) return;
    try {
      final data = _decodeJsonMap(payload);
      if (data == null) return;

      final nestedData = _decodeJsonMap(data['data']) ?? const {};

      final Map<String, dynamic> mergedPayload = {
        for (final key in const [
          'notificationId',
          'appContext',
          'app_context',
          'urgency',
          'type',
          'subType',
          'sessionId',
          'chatSessionId',
          'chat_session_id',
          'chatId',
          'partnerId',
          'senderId',
          'sender_id',
          'jobId',
          'orderId',
          'url',
        ])
          if (data[key] != null) key: data[key],
      };

      nestedData.forEach((key, value) {
        if (value != null) {
          mergedPayload[key] = value;
        }
      });

      if (!_matchesWorkerContext(mergedPayload)) return;

      final uniqueId =
          _firstNonEmpty([
            mergedPayload['notificationId'],
            data['notificationId'],
            data['id'],
          ]) ??
          DateTime.now().microsecondsSinceEpoch.toString();

      final title =
          _firstNonEmpty([data['title'], mergedPayload['title']]) ??
          'Уведомление';
      final body =
          _firstNonEmpty([
            data['body'],
            data['message'],
            mergedPayload['body'],
          ]) ??
          '';

      _processIncomingNotification(
        id: uniqueId,
        title: title,
        body: body,
        payloadData: mergedPayload,
        fromSocket: true,
      );
    } catch (e) {
      log('❌ Worker Socket Payload Parse Error: $e');
    }
  }

  void _onSelectNotification(NotificationResponse response) {
    final rawPayload = response.payload;
    if (rawPayload == null || rawPayload.isEmpty) return;

    final map = _decodeJsonMap(rawPayload);
    if (map == null || !_matchesWorkerContext(map)) return;

    _refreshStateForEvent(map);
    _routeFromData(map);
  }

  // ==============================================================
  // DEEP LINK & NOTIFICATION TAP ROUTER (WORKER APP)
  // ==============================================================
  void _routeFromData(Map<String, dynamic> data) {
    final context = _navigatorKey.currentContext;
    if (context == null || !context.mounted) return;

    final type = data['type']?.toString().trim().toUpperCase() ?? '';
    final subType = data['subType']?.toString().trim().toUpperCase() ?? '';
    final sessionId = _firstNonEmpty([
      data['sessionId'],
      data['chatSessionId'],
      data['chat_session_id'],
      data['chatId'],
    ]);
    final partnerId = _firstNonEmpty([
      data['partnerId'],
      data['senderId'],
      data['sender_id'],
    ]);
    final jobId = _firstNonEmpty([data['jobId'], data['orderId']]);
    final rawUrl = data['url']?.toString().trim() ?? '';

    // 1. Review Events -> Jump straight into JobDetailScreen review section
    if (_reviewSubTypes.contains(subType) && jobId != null) {
      context.push('${AppRoutes.jobDetail}/$jobId');
      return;
    }

    // 2. Moderation / KYC Approval or Rejection -> resolve live status cleanly
    if (_isModerationEvent(type, subType)) {
      context.go(AppRoutes.workerResolve);
      return;
    }

    // 3. Wallet Due / Cash Blocked / Debt Settled / Manual Cash Ban
    if (_isWalletEvent(type, subType, rawUrl)) {
      context.push(AppRoutes.workerWallet);
      return;
    }

    // 4. Payout & Card Linking Notifications
    if (type == 'CARD_LINKED') {
      context.push(AppRoutes.paymentMethods);
      return;
    }
    if (type == 'PAYOUT' || type == 'PAYOUT_CONTROL' || type == 'PAYMENT') {
      context.push(AppRoutes.workerTransactions);
      return;
    }

    // 5. Direct Chat Room Navigation
    if (sessionId != null) {
      final uri = Uri(
        path: '${AppRoutes.chatDetail}/$sessionId',
        queryParameters: {if (partnerId != null) 'partnerId': partnerId},
      );
      context.push(uri.toString());
      return;
    }

    // 6. Direct Job Detail Navigation
    if (jobId != null) {
      context.push('${AppRoutes.jobDetail}/$jobId');
      return;
    }

    // 7. Parse backend `url` field safely via Uri (never push shell-branch routes or full http URLs)
    if (rawUrl.isNotEmpty) {
      final parsedUri = Uri.tryParse(rawUrl);
      final path = (parsedUri != null && parsedUri.path.isNotEmpty)
          ? parsedUri.path
          : rawUrl;
      final querySuffix = (parsedUri != null && parsedUri.hasQuery)
          ? '?${parsedUri.query}'
          : '';
      final safeTarget = '$path$querySuffix';
      final segments = parsedUri?.pathSegments ?? const <String>[];

      if (path == AppRoutes.support || path == '/support') {
        context.push(AppRoutes.support);
        return;
      }
      if (path == AppRoutes.home) {
        context.go(AppRoutes.home);
        return;
      }
      if (path == AppRoutes.jobDashboard || path == '/jobs') {
        context.go(AppRoutes.jobDashboard);
        return;
      }
      if (path == AppRoutes.chatList || path == '/chats') {
        context.go(AppRoutes.chatList);
        return;
      }
      if (path.startsWith(AppRoutes.jobList)) {
        context.push(safeTarget);
        return;
      }
      if (path.startsWith('${AppRoutes.jobDetail}/') && segments.length >= 3) {
        context.push('${AppRoutes.jobDetail}/${segments[2]}');
        return;
      }
      if (segments.length >= 2 &&
          segments[0] == 'jobs' &&
          segments[1] != 'detail' &&
          segments[1] != 'list' &&
          segments[1] != 'dashboard') {
        context.push('${AppRoutes.jobDetail}/${segments[1]}');
        return;
      }
      if (path.startsWith('${AppRoutes.chatDetail}/') && segments.length >= 3) {
        context.push(safeTarget);
        return;
      }
      if (segments.length >= 2 && segments[0] == 'chat') {
        final parsedSessionId = segments[1];
        final parsedPartnerId = segments.length >= 3
            ? segments[2]
            : (parsedUri?.queryParameters['partnerId'] ?? '');
        final uri = Uri(
          path: '${AppRoutes.chatDetail}/$parsedSessionId',
          queryParameters: {
            if (parsedPartnerId.isNotEmpty) 'partnerId': parsedPartnerId,
          },
        );
        context.push(uri.toString());
        return;
      }
      if (segments.length >= 2 && segments[0] == 'chat-detail') {
        context.push('${AppRoutes.chatDetail}/${segments[1]}');
        return;
      }
    }

    // 8. Fallback by Notification Type (use context.go for shell routes)
    if (type.contains('CHAT')) {
      context.go(AppRoutes.chatList);
    } else if (type.contains('JOB')) {
      context.go(AppRoutes.jobDashboard);
    } else {
      context.push(AppRoutes.notifications);
    }
  }
}
