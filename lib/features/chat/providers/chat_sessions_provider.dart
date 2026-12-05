import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/socket/socket_service.dart';
import '../../auth/providers/auth_provider.dart';
import '../data/chat_repository.dart';
import '../data/models/chat_session_model.dart';
import 'active_chat_provider.dart';

final chatSessionsProvider =
    AsyncNotifierProvider<ChatSessionsNotifier, List<ChatSessionModel>>(
      ChatSessionsNotifier.new,
    );

/// Total unread messages count across all chat sessions.
final totalUnreadChatCountProvider = Provider<int>((ref) {
  final isAuthenticated = ref.watch(isAuthenticatedProvider);
  if (!isAuthenticated) return 0;

  final sessions = ref.watch(chatSessionsProvider).valueOrNull ?? const [];
  return sessions.fold<int>(0, (sum, s) => sum + s.unreadCount);
});

class ChatSessionsNotifier extends AsyncNotifier<List<ChatSessionModel>> {
  static const Duration _msgDedupeWindow = Duration(seconds: 60);

  String? _activeUserId;
  int _buildGeneration = 0;
  final Map<String, DateTime> _processedMessageIds = {};

  @override
  Future<List<ChatSessionModel>> build() async {
    final generation = ++_buildGeneration;
    _processedMessageIds.clear();

    // Rebuilds automatically on logout, login, or account switch
    final isAuthenticated = ref.watch(isAuthenticatedProvider);
    final userId = ref.watch(
      currentUserProvider.select((u) => u?['id']?.toString().trim()),
    );
    ref.watch(authSessionEpochProvider);

    if (!isAuthenticated || userId == null || userId.isEmpty) {
      _activeUserId = null;
      return const [];
    }

    _activeUserId = userId;
    final socket = ref.watch(socketServiceProvider);

    socket.listen('receive_message', _onMessageReceived);
    socket.listen('messages_read_by_recipient', _onMessagesRead);
    socket.listen('read_status_synced', _onReadStatusSynced);
    socket.listen('user_status_changed', _onUserStatusChanged);
    socket.listen('user_presence', _onUserStatusChanged);
    socket.listen('user_typing', _onUserTyping);
    socket.listen('user_stopped_typing', _onUserStoppedTyping);

    ref.onDispose(() {
      _buildGeneration++;
      _processedMessageIds.clear();
      socket.stopListening('receive_message', _onMessageReceived);
      socket.stopListening('messages_read_by_recipient', _onMessagesRead);
      socket.stopListening('read_status_synced', _onReadStatusSynced);
      socket.stopListening('user_status_changed', _onUserStatusChanged);
      socket.stopListening('user_presence', _onUserStatusChanged);
      socket.stopListening('user_typing', _onUserTyping);
      socket.stopListening('user_stopped_typing', _onUserStoppedTyping);
    });

    final sessions = await _fetchInitialSessions();
    if (generation != _buildGeneration) {
      return const [];
    }
    return sessions;
  }

  Future<List<ChatSessionModel>> _fetchInitialSessions() async {
    final sessions = await ref.read(chatRepositoryProvider).fetchSessions();
    return _sortSessions(sessions);
  }

  List<ChatSessionModel> _sortSessions(List<ChatSessionModel> list) {
    final copy = List<ChatSessionModel>.from(list);
    copy.sort((a, b) {
      // 1. Always keep Administrators pinned at the top
      if (a.isAdmin && !b.isAdmin) return -1;
      if (!a.isAdmin && b.isAdmin) return 1;

      // 2. Among admins, keep active conversations above uninitiated placeholders
      final aIsVirtual = a.id.startsWith('new_');
      final bIsVirtual = b.id.startsWith('new_');
      if (aIsVirtual && !bIsVirtual) return 1;
      if (!aIsVirtual && bIsVirtual) return -1;

      // 3. Sort by most recent activity
      final aDate =
          DateTime.tryParse(a.updatedAt) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final bDate =
          DateTime.tryParse(b.updatedAt) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return bDate.compareTo(aDate);
    });
    return copy;
  }

  Future<void> refresh({bool showLoading = true}) async {
    if (_activeUserId == null || _activeUserId!.isEmpty) {
      state = const AsyncValue.data([]);
      return;
    }

    final generation = _buildGeneration;
    if (showLoading) {
      state = const AsyncValue.loading();
    }

    final nextState = await AsyncValue.guard(_fetchInitialSessions);
    if (generation != _buildGeneration) return;
    state = nextState;
  }

  /// Refreshes the inbox in the background without flashing errors or wiping cached sessions.
  Future<void> _silentRefresh() async {
    if (_activeUserId == null || _activeUserId!.isEmpty) return;
    final generation = _buildGeneration;
    try {
      final fresh = await _fetchInitialSessions();
      if (generation != _buildGeneration) return;
      state = AsyncValue.data(fresh);
    } catch (_) {
      // Keep existing inbox list on transient network errors
    }
  }

  /// Immediately clears unread count locally when the user opens a session.
  void clearUnreadLocally(String sessionId, String partnerId) {
    final currentSessions = state.valueOrNull;
    if (currentSessions == null) return;

    final cleanSessionId = sessionId.trim();
    final cleanPartnerId = partnerId.trim();
    if (cleanSessionId.isEmpty && cleanPartnerId.isEmpty) return;

    final index = currentSessions.indexWhere(
      (s) =>
          (cleanSessionId.isNotEmpty && s.id == cleanSessionId) ||
          (cleanPartnerId.isNotEmpty && s.partnerId == cleanPartnerId),
    );
    if (index != -1 && currentSessions[index].unreadCount > 0) {
      final newList = List<ChatSessionModel>.from(currentSessions);
      newList[index] = newList[index].copyWith(unreadCount: 0);
      state = AsyncValue.data(newList);
    }
  }

  /// Replaces a `new_<partnerId>` placeholder session ID with the newly created DB UUID.
  void upgradePlaceholderSession({
    required String partnerId,
    required String realSessionId,
    String? lastMessage,
  }) {
    final currentSessions = state.valueOrNull;
    if (currentSessions == null) return;

    final index = currentSessions.indexWhere((s) => s.partnerId == partnerId);
    if (index != -1) {
      final existing = currentSessions[index];
      final updated = existing.copyWith(
        id: realSessionId,
        lastMessage: lastMessage ?? existing.lastMessage,
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      );
      final newList = List<ChatSessionModel>.from(currentSessions);
      newList[index] = updated;
      state = AsyncValue.data(_sortSessions(newList));
    } else {
      unawaited(_silentRefresh());
    }
  }

  Future<ChatSessionModel> resolveOrInitiateSession({
    required String partnerId,
    String? fallbackName,
    String? fallbackAvatar,
  }) async {
    final generation = _buildGeneration;
    final currentSessions = state.valueOrNull;
    if (currentSessions != null && partnerId != 'admin') {
      final existingIndex = currentSessions.indexWhere(
        (s) => s.partnerId == partnerId && !s.id.startsWith('new_'),
      );
      if (existingIndex != -1) {
        final existing = currentSessions[existingIndex];
        return existing.copyWith(
          partnerName: existing.partnerName ?? fallbackName,
          partnerAvatar: existing.partnerAvatar ?? fallbackAvatar,
        );
      }
    }

    final session = await ref
        .read(chatRepositoryProvider)
        .initiateChat(partnerId);

    final enrichedSession = session.copyWith(
      partnerName: session.partnerName ?? fallbackName,
      partnerAvatar: session.partnerAvatar ?? fallbackAvatar,
    );

    if (generation != _buildGeneration) {
      return enrichedSession;
    }

    if (state.hasValue) {
      final list = List<ChatSessionModel>.from(state.value!);
      final idx = list.indexWhere(
        (s) =>
            s.id == enrichedSession.id ||
            s.partnerId == enrichedSession.partnerId,
      );
      if (idx != -1) {
        list[idx] = enrichedSession;
      } else {
        list.insert(0, enrichedSession);
      }
      state = AsyncValue.data(_sortSessions(list));
    } else {
      await _silentRefresh();
    }

    return enrichedSession;
  }

  // ==========================================
  // INCOMING MESSAGES (INBOX STATE ONLY — BANNERS HANDLED BY NotificationService)
  // ==========================================
  void _onMessageReceived(dynamic payload) {
    if (!state.hasValue || _activeUserId == null || payload is! Map) return;

    try {
      final data = Map<String, dynamic>.from(payload);
      final sessionId =
          data['chat_session_id']?.toString().trim() ??
          data['chatSessionId']?.toString().trim();
      if (sessionId == null || sessionId.isEmpty) return;

      // Deduplicate by messageId so socket reconnects never double-increment unreadCount
      final messageId = data['id']?.toString().trim();
      if (messageId != null && messageId.isNotEmpty) {
        final now = DateTime.now();
        _processedMessageIds.removeWhere(
          (_, ts) => now.difference(ts) > _msgDedupeWindow,
        );
        if (_processedMessageIds.containsKey(messageId)) return;
        _processedMessageIds[messageId] = now;
      }

      final rawText = data['text']?.toString().trim();
      final previewText = (rawText != null && rawText.isNotEmpty)
          ? rawText
          : '📷 Фото';
      final senderId =
          data['sender_id']?.toString().trim() ??
          data['senderId']?.toString().trim();

      final isMe = senderId != null && senderId == _activeUserId;

      final currentlyActiveSessionId = ref.read(activeChatSessionProvider);
      final isCurrentlyOpen =
          currentlyActiveSessionId != null &&
          (currentlyActiveSessionId == sessionId ||
              (senderId != null &&
                  senderId.isNotEmpty &&
                  currentlyActiveSessionId == 'new_$senderId'));

      final currentSessions = state.value!;
      int index = currentSessions.indexWhere((s) => s.id == sessionId);
      if (index == -1 && !isMe && senderId != null && senderId.isNotEmpty) {
        index = currentSessions.indexWhere((s) => s.partnerId == senderId);
      }

      if (index != -1) {
        final session = currentSessions[index];
        final updatedSession = session.copyWith(
          id: sessionId,
          lastMessage: previewText,
          updatedAt: DateTime.now().toUtc().toIso8601String(),
          unreadCount: (isMe || isCurrentlyOpen)
              ? session.unreadCount
              : session.unreadCount + 1,
          isTyping: false,
        );

        final newList = List<ChatSessionModel>.from(currentSessions);
        newList[index] = updatedSession;
        state = AsyncValue.data(_sortSessions(newList));
      } else {
        unawaited(_silentRefresh());
      }
    } catch (_) {}
  }

  void _onMessagesRead(dynamic payload) {}

  void _onReadStatusSynced(dynamic payload) {
    if (!state.hasValue || _activeUserId == null || payload is! Map) return;

    try {
      final data = Map<String, dynamic>.from(payload);
      final partnerId = data['partnerId']?.toString().trim();
      final sessionId =
          data['chatSessionId']?.toString().trim() ??
          data['chat_session_id']?.toString().trim();

      final currentSessions = state.value!;
      final index = currentSessions.indexWhere(
        (s) =>
            (partnerId != null &&
                partnerId.isNotEmpty &&
                s.partnerId == partnerId) ||
            (sessionId != null && sessionId.isNotEmpty && s.id == sessionId),
      );

      if (index != -1) {
        final session = currentSessions[index];
        if (session.unreadCount == 0) return;

        final newList = List<ChatSessionModel>.from(currentSessions);
        newList[index] = session.copyWith(unreadCount: 0);
        state = AsyncValue.data(newList);
      }
    } catch (_) {}
  }

  // ==========================================
  // REAL-TIME PRESENCE (Online / Offline / Last Seen)
  // ==========================================
  void _onUserStatusChanged(dynamic payload) {
    if (!state.hasValue || _activeUserId == null || payload is! Map) return;

    try {
      final data = Map<String, dynamic>.from(payload);
      final userId = data['userId']?.toString().trim();
      if (userId == null || userId.isEmpty) return;

      final isOnline = data['isOnline'] == true;
      final rawLastSeen = data['lastSeen']?.toString().trim();
      final lastSeen = (rawLastSeen != null && rawLastSeen.isNotEmpty)
          ? rawLastSeen
          : null;

      final currentSessions = state.value!;
      final index = currentSessions.indexWhere((s) => s.partnerId == userId);

      if (index != -1) {
        final session = currentSessions[index];
        final nextLastSeen = isOnline ? null : (lastSeen ?? session.lastSeen);

        if (session.isOnline == isOnline && session.lastSeen == nextLastSeen) {
          return;
        }

        final updatedSession = session.copyWith(
          isOnline: isOnline,
          clearLastSeen: isOnline,
          lastSeen: nextLastSeen,
        );

        final newList = List<ChatSessionModel>.from(currentSessions);
        newList[index] = updatedSession;
        state = AsyncValue.data(newList);
      }
    } catch (_) {}
  }

  // ==========================================
  // TYPING INDICATORS
  // ==========================================
  void _onUserTyping(dynamic payload) => _updateTypingState(payload, true);

  void _onUserStoppedTyping(dynamic payload) =>
      _updateTypingState(payload, false);

  void _updateTypingState(dynamic payload, bool isTyping) {
    if (!state.hasValue || _activeUserId == null || payload is! Map) return;

    try {
      final data = Map<String, dynamic>.from(payload);
      final userId = data['userId']?.toString().trim();
      if (userId == null || userId.isEmpty) return;

      final currentSessions = state.value!;
      final index = currentSessions.indexWhere((s) => s.partnerId == userId);

      if (index != -1) {
        final session = currentSessions[index];
        if (session.isTyping == isTyping) return;

        final newList = List<ChatSessionModel>.from(currentSessions);
        newList[index] = session.copyWith(isTyping: isTyping);
        state = AsyncValue.data(newList);
      }
    } catch (_) {}
  }
}
