import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../utils/device_metadata.dart';
import 'api_exceptions.dart';

/// App identity sent on every backend request (`X-App-Context` & auth payloads)
const String kAppContext = 'WORKER';

abstract final class StorageKeys {
  static const String jwtToken = 'jwt_token';
  static const String userId = 'user_id';
  static const String userData = 'user_data';
}

final secureStorageProvider = Provider<FlutterSecureStorage>((ref) {
  return const FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
});

final onUnauthorizedProvider = StateProvider<VoidCallback?>((ref) => null);

final apiClientProvider = Provider<ApiClient>((ref) {
  final storage = ref.watch(secureStorageProvider);
  final client = ApiClient(
    storage,
    onUnauthorized: () => ref.read(onUnauthorizedProvider)?.call(),
  );
  ref.onDispose(client.dispose);
  return client;
});

class ApiClient {
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  static const Set<String> _backendOnlyHeaders = {
    'authorization',
    'x-app-context',
    'x-app-platform',
    'x-device-os',
    'x-device-model',
    'x-app-version',
  };

  static String get baseUrl {
    // Update the release fallback if Klinciti uses a dedicated production API domain
    final resolved = _envBaseUrl.trim().isNotEmpty
        ? _envBaseUrl.trim()
        : (kReleaseMode
              ? 'https://api.eventomir.ru/api'
              : 'http://192.168.0.237:8800/api');

    if (kReleaseMode && !resolved.startsWith('https://')) {
      throw StateError(
        'Production builds require an HTTPS API_BASE_URL (got: $resolved)',
      );
    }

    return resolved;
  }

  final Dio dio;
  final FlutterSecureStorage storage;
  final VoidCallback? onUnauthorized;
  final Uri _baseUri;

  String? _cachedToken;
  bool _hasLoadedToken = false;
  Future<String?>? _inFlightTokenRead;

  bool _isHandlingUnauthorized = false;
  bool _isDisposed = false;
  Timer? _unauthorizedResetTimer;

  ApiClient(this.storage, {this.onUnauthorized})
    : _baseUri = Uri.parse(baseUrl),
      dio = Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 15),
          sendTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 20),
          headers: const {'Accept': 'application/json'},
        ),
      ) {
    if (kDebugMode) {
      debugPrint(
        '🌐 ApiClient [$kAppContext] baseUrl:$baseUrl '
        '(from env: ${_envBaseUrl.trim().isNotEmpty})',
      );
    }

    dio.interceptors.add(
      InterceptorsWrapper(onRequest: _onRequest, onError: _onError),
    );

    if (kDebugMode) {
      dio.interceptors.add(
        LogInterceptor(
          request: true,
          requestHeader: false,
          requestBody: true,
          responseHeader: false,
          responseBody: true,
          error: true,
          logPrint: (obj) => debugPrint(obj.toString()),
        ),
      );
    }
  }

  Future<void> _onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final isOurBackend = _isBackendUri(options.uri);

    if (!isOurBackend) {
      // External hosts (e.g., MinIO presigned PUTs): strip backend headers
      // and preserve caller's exact Content-Type / signature headers.
      options.headers.removeWhere(
        (k, _) => _backendOnlyHeaders.contains(k.toLowerCase()),
      );
      return handler.next(options);
    }

    // Fastify rejects empty JSON bodies and needs Dio to generate multipart boundaries
    if (options.data == null || options.data is FormData) {
      options.contentType = null;
      options.headers.removeWhere(
        (k, _) => k.toLowerCase() == Headers.contentTypeHeader,
      );
    } else {
      options.contentType ??= Headers.jsonContentType;
    }

    options.headers['X-App-Context'] = kAppContext;

    try {
      final deviceHeaders = await DeviceMetadata.getHeaders();
      options.headers.addAll(deviceHeaders);
    } catch (_) {
      // Never block network requests if device metadata lookup fails
    }

    final skipAuth = options.extra['skipAuth'] == true;
    if (skipAuth) {
      options.headers.removeWhere((k, _) => k.toLowerCase() == 'authorization');
    } else {
      final token = await getToken();
      if (token != null && token.isNotEmpty) {
        options.headers['Authorization'] = 'Bearer $token';
      }
    }

    return handler.next(options);
  }

  Future<void> _onError(
    DioException error,
    ErrorInterceptorHandler handler,
  ) async {
    final isOurBackend = _isBackendUri(error.requestOptions.uri);
    final skipAuth = error.requestOptions.extra['skipAuth'] == true;
    final statusCode = error.response?.statusCode;
    final sentAuthHeader = _findHeader(
      error.requestOptions.headers,
      'authorization',
    );

    final responseData = error.response?.data;
    final errorCode = responseData is Map
        ? responseData['code']?.toString().trim()
        : null;

    // Never force-logout on public auth routes or 403 ROLE_NOT_ENABLED (login UI flow)
    final shouldForceLogout =
        isOurBackend &&
        !skipAuth &&
        sentAuthHeader != null &&
        (statusCode == 401 ||
            (statusCode == 403 &&
                (errorCode == ApiException.appContextMismatchCode ||
                    errorCode == ApiException.accountDeletedCode)));

    if (shouldForceLogout && !_isHandlingUnauthorized && !_isDisposed) {
      // Ignore stale 401s from a previous session if a newer token is already active
      final activeToken = await getToken();
      final isStaleSessionResponse =
          activeToken != null &&
          activeToken.isNotEmpty &&
          sentAuthHeader != 'Bearer $activeToken';

      if (!isStaleSessionResponse) {
        _isHandlingUnauthorized = true;
        try {
          await clearSession();
          if (!_isDisposed) {
            onUnauthorized?.call();
          }
        } finally {
          _unauthorizedResetTimer?.cancel();
          _unauthorizedResetTimer = Timer(const Duration(seconds: 1), () {
            _isHandlingUnauthorized = false;
          });
        }
      }
    }

    return handler.next(error);
  }

  bool _isBackendUri(Uri uri) {
    if (!uri.hasScheme || uri.host.isEmpty) return true;
    return uri.scheme.toLowerCase() == _baseUri.scheme.toLowerCase() &&
        uri.host.toLowerCase() == _baseUri.host.toLowerCase() &&
        uri.port == _baseUri.port;
  }

  String? _findHeader(Map<String, dynamic> headers, String lowerCaseName) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lowerCaseName) {
        final value = entry.value?.toString().trim();
        if (value != null && value.isNotEmpty) return value;
      }
    }
    return null;
  }

  /// Coalesced, in-memory cached JWT read to avoid concurrent Keystore contention.
  Future<String?> getToken() async {
    if (_hasLoadedToken) return _cachedToken;
    return _inFlightTokenRead ??= _loadTokenFromStorage();
  }

  Future<String?> _loadTokenFromStorage() async {
    try {
      final raw = await storage.read(key: StorageKeys.jwtToken);
      final clean = raw?.trim();
      _cachedToken = (clean != null && clean.isNotEmpty) ? clean : null;
      _hasLoadedToken = true;
      return _cachedToken;
    } catch (_) {
      return null;
    } finally {
      _inFlightTokenRead = null;
    }
  }

  Future<void> saveToken(String token) async {
    final clean = token.trim();
    _cachedToken = clean.isNotEmpty ? clean : null;
    _hasLoadedToken = true;
    _inFlightTokenRead = null;

    if (_cachedToken == null) {
      await storage.delete(key: StorageKeys.jwtToken);
    } else {
      await storage.write(key: StorageKeys.jwtToken, value: _cachedToken);
    }
  }

  Future<void> clearSession() async {
    // Wipe in-memory token synchronously before storage deletes finish
    _cachedToken = null;
    _hasLoadedToken = true;
    _inFlightTokenRead = null;

    try {
      await Future.wait([
        storage.delete(key: StorageKeys.jwtToken),
        storage.delete(key: StorageKeys.userId),
        storage.delete(key: StorageKeys.userData),
      ]);
    } catch (_) {
      // Ignore corrupted keystore cleanup errors
    }
  }

  void dispose() {
    _isDisposed = true;
    _unauthorizedResetTimer?.cancel();
    dio.close();
  }
}
