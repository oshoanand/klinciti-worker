import 'dart:async';
import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import '../network/api_client.dart';
import '../utils/device_metadata.dart';

typedef SocketEventCallback = void Function(dynamic data);

final socketServiceProvider = Provider<SocketService>((ref) {
  final apiClient = ref.watch(apiClientProvider);
  final service = SocketService(apiClient);
  ref.onDispose(service.dispose);
  return service;
});

class SocketService {
  static const String _envSocketUrl = String.fromEnvironment('SOCKET_URL');
  static const Set<String> _ephemeralEvents = {'typing', 'stop_typing'};
  static final RegExp _authStatusRegex = RegExp(r'\b(401|403)\b');

  io.Socket? _socket;
  final ApiClient _apiClient;

  SocketService(this._apiClient);

  // Persistent listener registry so long-lived services (e.g. NotificationService)
  // automatically reattach after disconnect/reconnect or account switches.
  final Map<String, Set<SocketEventCallback>> _listeners = {};

  final StreamController<bool> _connectionController =
      StreamController<bool>.broadcast();

  String? _currentUserId;
  String? _activeToken;
  bool _isConnecting = false;
  bool _isDisposed = false;
  bool? _lastEmittedConnected;
  int _connectionEpoch = 0;

  bool get isConnected => _socket?.connected ?? false;
  String? get currentUserId => _currentUserId;
  Stream<bool> get connectionStream => _connectionController.stream;

  void _debugLog(String message) {
    if (kDebugMode) {
      log(message, name: 'SocketService[$kAppContext]');
    }
  }

  Map<String, dynamic> _buildAuthPayload(String token, String userId) {
    return {
      'token': token,
      'userId': userId,
      'role': kAppContext,
      'appContext': kAppContext,
    };
  }

  /// Resolves Socket.io origin from `--dart-define-from-file` (`SOCKET_URL`)
  /// with fallback to `ApiClient.baseUrl`'s origin. Enforces TLS in release mode.
  String? _resolveSocketUrl() {
    final raw = _envSocketUrl.trim().isNotEmpty
        ? _envSocketUrl.trim()
        : ApiClient.baseUrl;

    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) {
      _debugLog('❌ Invalid socket URL: $raw');
      return null;
    }

    final scheme = uri.scheme.toLowerCase();
    if (kReleaseMode && scheme != 'https' && scheme != 'wss') {
      throw StateError(
        'Production builds require an HTTPS/WSS SOCKET_URL (got: $raw)',
      );
    }

    return '${uri.scheme}://${uri.authority}';
  }

  Future<String?> _readToken() async {
    try {
      return await _apiClient.getToken();
    } catch (e) {
      _debugLog('⚠️ Failed to read JWT from ApiClient: $e');
      return null;
    }
  }

  bool _isAuthRejection(dynamic err) {
    final msg = err?.toString().toLowerCase() ?? '';
    return _authStatusRegex.hasMatch(msg) ||
        msg.contains('unauthorized') ||
        msg.contains('forbidden') ||
        msg.contains('appcontext') ||
        msg.contains('activerole') ||
        msg.contains('invalid token') ||
        msg.contains('jwt expired') ||
        msg.contains('token expired');
  }

  Future<void> connect(String userId) async {
    final trimmedUserId = userId.trim();
    if (_isDisposed || trimmedUserId.isEmpty) return;

    final token = (await _readToken())?.trim();
    if (_isDisposed) return;

    if (token == null || token.isEmpty) {
      _debugLog('⚠️ Skipping socket connect: missing JWT token');
      disconnect();
      return;
    }

    // Already connected or mid-handshake for this exact user AND exact JWT
    if (_currentUserId == trimmedUserId &&
        _activeToken == token &&
        (_socket?.connected == true || _isConnecting)) {
      return;
    }

    final int epoch = ++_connectionEpoch;
    _isConnecting = true;

    try {
      // Tear down any existing socket (stale, rotated JWT, or different user)
      if (_socket != null) {
        _teardownSocket();
      }

      _currentUserId = trimmedUserId;
      _activeToken = token;

      final socketUrl = _resolveSocketUrl();
      if (socketUrl == null || _isDisposed || epoch != _connectionEpoch) {
        if (epoch == _connectionEpoch) {
          _isConnecting = false;
          _currentUserId = null;
          _activeToken = null;
          _emitConnectionState(false);
        }
        return;
      }

      final extraHeaders = <String, dynamic>{'X-App-Context': kAppContext};
      if (!kIsWeb) {
        try {
          extraHeaders.addAll(await DeviceMetadata.getHeaders());
        } catch (_) {}
      }

      if (_isDisposed || epoch != _connectionEpoch) {
        if (epoch == _connectionEpoch) {
          _isConnecting = false;
        }
        return;
      }

      final optionBuilder = io.OptionBuilder()
          .setPath('/socket.io')
          .setTransports(['websocket'])
          .setTimeout(15000)
          .enableReconnection()
          .setReconnectionAttempts(99999)
          .setReconnectionDelay(1000)
          .setReconnectionDelayMax(30000)
          .setAuth(_buildAuthPayload(token, trimmedUserId))
          .disableAutoConnect();

      if (!kIsWeb) {
        optionBuilder.setExtraHeaders(extraHeaders);
      }

      final options = optionBuilder.build();

      // Force a fresh Manager per login & add reconnect jitter to avoid VPS storms
      options['forceNew'] = true;
      options['randomizationFactor'] = 0.5;

      final socket = io.io(socketUrl, options);
      _socket = socket;

      // Re-attach all registered listeners onto the fresh socket instance
      _listeners.forEach((event, callbacks) {
        for (final callback in callbacks) {
          socket.on(event, callback);
        }
      });

      socket.onConnect((_) {
        if (epoch != _connectionEpoch) return;
        _isConnecting = false;
        _debugLog('✅ Socket Connected to $socketUrl (ID: ${socket.id})');
        _emitConnectionState(true);
      });

      socket.onDisconnect((_) {
        if (epoch != _connectionEpoch) return;
        _isConnecting = false;
        _debugLog('⚠️ Socket Disconnected');
        _emitConnectionState(false);
      });

      socket.onReconnect((attempt) {
        if (epoch != _connectionEpoch) return;
        _isConnecting = false;
        _debugLog('🔄 Socket Reconnected after $attempt attempts');
        _emitConnectionState(true);
      });

      socket.onReconnectAttempt((_) async {
        if (_isDisposed || epoch != _connectionEpoch) return;

        final freshToken = (await _readToken())?.trim();
        if (_isDisposed || epoch != _connectionEpoch || _socket == null) return;

        // Stop draining battery if session was cleared while offline
        if (freshToken == null ||
            freshToken.isEmpty ||
            _currentUserId == null) {
          disconnect();
          return;
        }

        _activeToken = freshToken;
        _socket!.auth = _buildAuthPayload(freshToken, _currentUserId!);
      });

      socket.onConnectError((err) {
        if (epoch != _connectionEpoch) return;
        _isConnecting = false;
        _debugLog('❌ Socket Connection Error: $err');
        _emitConnectionState(false);

        // Do not infinite-loop on rejected/expired/mismatched JWT handshakes
        if (_isAuthRejection(err)) {
          _debugLog('🛑 Stopping socket reconnect after auth rejection');
          disconnect();
        }
      });

      socket.onError((err) {
        if (epoch != _connectionEpoch) return;
        _debugLog('❌ Socket Error: $err');
      });

      socket.on('error', (data) {
        if (epoch != _connectionEpoch) return;
        _debugLog('⚠️ Backend Socket Error Event: $data');
      });

      socket.connect();
    } catch (e) {
      if (epoch == _connectionEpoch) {
        _isConnecting = false;
        _emitConnectionState(false);
      }
      _debugLog('❌ Unexpected Socket init error: $e');
    }
  }

  /// Updates the JWT on the active socket without dropping registered listeners.
  void updateAuthToken(String token) {
    final trimmed = token.trim();
    if (trimmed.isEmpty) return;
    _activeToken = trimmed;
    if (_socket != null && _currentUserId != null) {
      _socket!.auth = _buildAuthPayload(trimmed, _currentUserId!);
    }
  }

  void listen(String event, SocketEventCallback callback) {
    final callbacks = _listeners.putIfAbsent(
      event,
      () => <SocketEventCallback>{},
    );
    final wasAdded = callbacks.add(callback);

    // Attach immediately if a socket exists and this callback wasn't already bound
    if (wasAdded && _socket != null) {
      _socket!.on(event, callback);
    }
  }

  /// Removes a specific callback if provided, or all listeners for [event] if omitted.
  void stopListening(String event, [SocketEventCallback? callback]) {
    if (callback != null) {
      _listeners[event]?.remove(callback);
      if (_listeners[event]?.isEmpty ?? false) {
        _listeners.remove(event);
      }
      _socket?.off(event, callback);
    } else {
      _listeners.remove(event);
      _socket?.off(event);
    }
  }

  void emit(String event, dynamic data) {
    if (_socket != null && _socket!.connected) {
      _socket!.emit(event, data);
    } else if (_socket != null) {
      if (_ephemeralEvents.contains(event)) {
        return; // Avoid replaying stale typing indicators after reconnect
      }
      _debugLog('⏳ Queuing "$event" while socket reconnects');
      _socket!.emit(event, data);
    } else {
      _debugLog('⚠️ Tried to emit "$event" before socket was initialized.');
    }
  }

  /// Disconnects the active socket on logout while preserving persistent service listeners.
  void disconnect() {
    _connectionEpoch++;
    _isConnecting = false;
    _teardownSocket();
    _currentUserId = null;
    _activeToken = null;
    _emitConnectionState(false);
    _debugLog('🛑 Socket disconnected.');
  }

  void _teardownSocket() {
    if (_socket != null) {
      _socket!.clearListeners();
      _socket!.disconnect();
      _socket!.dispose();
      _socket = null;
    }
  }

  void _emitConnectionState(bool connected) {
    if (_isDisposed || _connectionController.isClosed) return;
    if (_lastEmittedConnected == connected) return;
    _lastEmittedConnected = connected;
    _connectionController.add(connected);
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _connectionEpoch++;
    _isConnecting = false;
    _teardownSocket();
    _listeners.clear();
    _currentUserId = null;
    _activeToken = null;
    _connectionController.close();
  }
}
