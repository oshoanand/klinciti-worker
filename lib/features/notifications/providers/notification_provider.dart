import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/socket/socket_service.dart';
import '../../auth/providers/auth_provider.dart';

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

class NotificationModel {
  final String id;
  final String title;
  final String message;
  final String type;
  final String? link;
  final bool isRead;
  final String createdAt;
  final Map<String, dynamic>? data;

  const NotificationModel({
    required this.id,
    required this.title,
    required this.message,
    this.type = 'INFO',
    this.link,
    required this.isRead,
    required this.createdAt,
    this.data,
  });

  factory NotificationModel.fromJson(Map<String, dynamic> json) {
    final parsedData = _decodeJsonMap(json['data']);

    final resolvedType =
        json['type']?.toString() ?? parsedData?['type']?.toString() ?? 'INFO';
    final resolvedLink =
        json['link']?.toString() ?? parsedData?['url']?.toString();

    return NotificationModel(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      message: json['message']?.toString() ?? json['body']?.toString() ?? '',
      type: resolvedType,
      link: resolvedLink,
      isRead: _parseBool(json['is_read'] ?? json['isRead']),
      createdAt:
          json['created_at']?.toString() ??
          json['createdAt']?.toString() ??
          DateTime.now().toUtc().toIso8601String(),
      data: parsedData,
    );
  }

  NotificationModel copyWith({
    String? id,
    String? title,
    String? message,
    String? type,
    String? link,
    bool? isRead,
    String? createdAt,
    Map<String, dynamic>? data,
  }) {
    return NotificationModel(
      id: id ?? this.id,
      title: title ?? this.title,
      message: message ?? this.message,
      type: type ?? this.type,
      link: link ?? this.link,
      isRead: isRead ?? this.isRead,
      createdAt: createdAt ?? this.createdAt,
      data: data ?? this.data,
    );
  }

  static bool _parseBool(dynamic value) {
    if (value is bool) return value;
    if (value is int) return value == 1;
    if (value is String) {
      final lower = value.toLowerCase();
      return lower == 'true' || lower == '1';
    }
    return false;
  }
}

class NotificationRepository {
  final ApiClient _api;
  NotificationRepository(this._api);

  Future<List<NotificationModel>> fetchNotifications() async {
    final res = await _api.dio.get('/notifications');
    final raw = res.data;

    final List<dynamic> rawList = raw is List
        ? raw
        : (raw is Map && raw['notifications'] is List
              ? raw['notifications'] as List<dynamic>
              : (raw is Map && raw['data'] is List
                    ? raw['data'] as List<dynamic>
                    : const []));

    return rawList
        .whereType()
        .map((e) => NotificationModel.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<void> markAsRead(String id) async {
    await _api.dio.patch('/notifications/$id/read', data: {});
  }

  Future<void> markAllAsRead() async {
    await _api.dio.patch('/notifications/mark-all-read', data: {});
  }
}

final notificationRepositoryProvider = Provider<NotificationRepository>((ref) {
  return NotificationRepository(ref.watch(apiClientProvider));
});

final notificationsProvider =
    StateNotifierProvider<
      NotificationNotifier,
      AsyncValue<List<NotificationModel>>
    >((ref) {
      final isAuthenticated = ref.watch(isAuthenticatedProvider);
      final userId = ref.watch(
        currentUserProvider.select((u) => u?['id']?.toString().trim()),
      );
      ref.watch(authSessionEpochProvider);

      final repo = ref.watch(notificationRepositoryProvider);
      final socket = ref.watch(socketServiceProvider);

      return NotificationNotifier(
        repo,
        socket,
        activeUserId: (isAuthenticated && userId != null && userId.isNotEmpty)
            ? userId
            : null,
      );
    });

class NotificationNotifier
    extends StateNotifier<AsyncValue<List<NotificationModel>>> {
  final NotificationRepository _repository;
  final SocketService _socket;
  final String? _activeUserId;

  int _requestSeq = 0;
  Timer? _socketRefreshDebounce;

  NotificationNotifier(
    this._repository,
    this._socket, {
    required String? activeUserId,
  }) : _activeUserId = activeUserId,
       super(
         activeUserId != null
             ? const AsyncValue.loading()
             : const AsyncValue.data([]),
       ) {
    if (_activeUserId != null) {
      unawaited(fetchInitial());
      _socket.listen('notification', _onSocketNotification);
    }
  }

  bool _matchesAppContext(dynamic payload) {
    final map = _decodeJsonMap(payload);
    if (map == null) return true;

    final nested = _decodeJsonMap(map['data']);
    final rawCtx =
        map['appContext'] ??
        map['app_context'] ??
        nested?['appContext'] ??
        nested?['app_context'];

    final normalized = rawCtx?.toString().trim().toUpperCase();
    if (normalized == null || normalized.isEmpty) return true;
    return normalized == kAppContext;
  }

  void _onSocketNotification(dynamic payload) {
    if (!mounted || _activeUserId == null) return;
    if (!_matchesAppContext(payload)) return;

    // Coalesce burst socket notifications into a single silent refresh
    _socketRefreshDebounce?.cancel();
    _socketRefreshDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted && _activeUserId != null) {
        unawaited(fetchInitial(silent: true));
      }
    });
  }

  @override
  void dispose() {
    _requestSeq++;
    _socketRefreshDebounce?.cancel();
    _socket.stopListening('notification', _onSocketNotification);
    super.dispose();
  }

  Future<void> fetchInitial({bool silent = false}) async {
    if (_activeUserId == null || !mounted) return;
    final seq = ++_requestSeq;

    if (!silent && !state.hasValue) {
      state = const AsyncValue.loading();
    }
    try {
      final data = await _repository.fetchNotifications();
      if (!mounted || seq != _requestSeq) return;
      state = AsyncValue.data(data);
    } catch (e, st) {
      if (!mounted || seq != _requestSeq) return;
      if (!silent || !state.hasValue) {
        state = AsyncValue.error(e, st);
      }
    }
  }

  Future<void> markAsRead(String id) async {
    if (_activeUserId == null || id.isEmpty) return;

    final current = state.valueOrNull;
    if (current != null) {
      final targetIndex = current.indexWhere((n) => n.id == id);
      if (targetIndex == -1 || current[targetIndex].isRead) return;

      _requestSeq++; // Prevent an in-flight silent fetch from reverting read state
      if (mounted) {
        state = AsyncValue.data(
          current
              .map((n) => n.id == id ? n.copyWith(isRead: true) : n)
              .toList(),
        );
      }
    }

    try {
      await _repository.markAsRead(id);
    } catch (e) {
      log('Failed to mark notification $id as read: $e');
      final latest = state.valueOrNull;
      if (latest != null && mounted) {
        state = AsyncValue.data(
          latest
              .map((n) => n.id == id ? n.copyWith(isRead: false) : n)
              .toList(),
        );
      }
    }
  }

  Future<void> markAllAsRead() async {
    if (_activeUserId == null) return;

    final current = state.valueOrNull;
    final unreadIds = <String>{};
    if (current != null) {
      for (final n in current) {
        if (!n.isRead) unreadIds.add(n.id);
      }
      if (unreadIds.isEmpty) return;

      _requestSeq++;
      if (mounted) {
        state = AsyncValue.data(
          current.map((n) => n.copyWith(isRead: true)).toList(),
        );
      }
    }

    try {
      await _repository.markAllAsRead();
    } catch (e) {
      log('Failed to mark all notifications as read: $e');
      final latest = state.valueOrNull;
      if (latest != null && unreadIds.isNotEmpty && mounted) {
        state = AsyncValue.data(
          latest
              .map(
                (n) => unreadIds.contains(n.id) ? n.copyWith(isRead: false) : n,
              )
              .toList(),
        );
      }
    }
  }
}

final unreadCountProvider = Provider<int>((ref) {
  final isAuthenticated = ref.watch(isAuthenticatedProvider);
  if (!isAuthenticated) return 0;

  final asyncNotifications = ref.watch(notificationsProvider);
  return asyncNotifications.maybeWhen(
    data: (notifications) => notifications.where((n) => !n.isRead).length,
    orElse: () => 0,
  );
});
