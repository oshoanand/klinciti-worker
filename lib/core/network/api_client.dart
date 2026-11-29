import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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

  static String get baseUrl {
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

  bool _isHandlingUnauthorized = false;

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
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final isOurBackend = _isBackendUri(options.uri);

          if (isOurBackend) {
            // Apply JSON Content-Type only to Fastify requests
            if (options.data == null || options.data is FormData) {
              options.contentType = null;
              options.headers.removeWhere(
                (k, _) => k.toLowerCase() == Headers.contentTypeHeader,
              );
            } else {
              options.contentType ??= Headers.jsonContentType;
            }

            options.headers['X-App-Context'] = kAppContext;
            final token = await getToken();
            if (token != null && token.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          } else {
            // External hosts (MinIO presigned PUTs): preserve caller's exact Content-Type
            options.headers.removeWhere(
              (k, _) =>
                  k.toLowerCase() == 'authorization' ||
                  k.toLowerCase() == 'x-app-context',
            );
          }

          return handler.next(options);
        },
        onError: (DioException error, handler) async {
          final isOurBackend = _isBackendUri(error.requestOptions.uri);
          final statusCode = error.response?.statusCode;
          final hadAuthHeader = error.requestOptions.headers.keys.any(
            (k) => k.toLowerCase() == 'authorization',
          );

          final responseData = error.response?.data;
          final errorCode = responseData is Map
              ? responseData['code']?.toString().trim()
              : null;

          // Do NOT force logout on 403 ROLE_NOT_ENABLED (handled by login UI)
          final shouldForceLogout =
              isOurBackend &&
              hadAuthHeader &&
              (statusCode == 401 ||
                  (statusCode == 403 &&
                      (errorCode == ApiException.appContextMismatchCode ||
                          errorCode == ApiException.accountDeletedCode)));

          if (shouldForceLogout && !_isHandlingUnauthorized) {
            _isHandlingUnauthorized = true;
            try {
              await clearSession();
              onUnauthorized?.call();
            } finally {
              Future.delayed(const Duration(seconds: 1), () {
                _isHandlingUnauthorized = false;
              });
            }
          }

          return handler.next(error);
        },
      ),
    );

    if (kDebugMode) {
      dio.interceptors.add(
        LogInterceptor(
          request: true,
          requestHeader: true,
          requestBody: true,
          responseHeader: false,
          responseBody: true,
          error: true,
        ),
      );
    }
  }

  bool _isBackendUri(Uri uri) {
    return uri.scheme == _baseUri.scheme &&
        uri.host == _baseUri.host &&
        uri.port == _baseUri.port;
  }

  Future<String?> getToken() async {
    try {
      return await storage.read(key: StorageKeys.jwtToken);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveToken(String token) async {
    await storage.write(key: StorageKeys.jwtToken, value: token);
  }

  Future<void> clearSession() async {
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
    dio.close();
  }
}
