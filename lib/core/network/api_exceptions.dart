import 'package:dio/dio.dart';

class ApiException implements Exception {
  static const String roleNotEnabledCode = 'ROLE_NOT_ENABLED';
  static const String appContextMismatchCode = 'APP_CONTEXT_MISMATCH';
  static const String existingAccountPasswordMismatchCode =
      'EXISTING_ACCOUNT_PASSWORD_MISMATCH';
  static const String userAlreadyExistsCode = 'USER_ALREADY_EXISTS';
  static const String accountBlockedCode = 'ACCOUNT_BLOCKED';
  static const String accountDeletedCode = 'ACCOUNT_DELETED';

  final String message;
  final int? statusCode;
  final String? code;
  final int? retryAfter;
  final Map<String, dynamic>? rawData;

  ApiException(
    this.message, {
    this.statusCode,
    this.code,
    this.retryAfter,
    this.rawData,
  });

  bool get isRoleNotEnabled => statusCode == 403 && code == roleNotEnabledCode;

  bool get isAppContextMismatch =>
      statusCode == 403 && code == appContextMismatchCode;

  bool get isExistingAccountPasswordMismatch =>
      statusCode == 409 && code == existingAccountPasswordMismatchCode;

  bool get isUserAlreadyExists =>
      statusCode == 409 && code == userAlreadyExistsCode;

  bool get isAccountBlocked => statusCode == 403 && code == accountBlockedCode;

  bool get isAccountDeleted => statusCode == 403 && code == accountDeletedCode;

  String? get targetRole => rawData?['targetRole']?.toString().trim();

  factory ApiException.fromDioException(dynamic error) {
    if (error is ApiException) return error;

    if (error is DioException) {
      final statusCode = error.response?.statusCode;
      final rawData = error.response?.data;

      if (rawData is Map) {
        final data = Map<String, dynamic>.from(rawData);
        final rawCode = data['code']?.toString().trim();
        final code = (rawCode != null && rawCode.isNotEmpty) ? rawCode : null;
        final retryAfter = data['retryAfter'] is num
            ? (data['retryAfter'] as num).toInt()
            : int.tryParse(data['retryAfter']?.toString() ?? '');

        final extractedMessage = _extractServerMessage(data);
        if (extractedMessage != null || code != null) {
          return ApiException(
            extractedMessage ??
                'Упс! Что-то пошло не так. Повторите попытку позже.',
            statusCode: statusCode,
            code: code,
            retryAfter: retryAfter,
            rawData: data,
          );
        }
      }

      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.connectionError:
          return ApiException(
            'Нет подключения к серверу. Проверьте интернет.',
            statusCode: statusCode,
          );
        case DioExceptionType.cancel:
          return ApiException('Запрос был отменен.', statusCode: statusCode);
        case DioExceptionType.badCertificate:
          return ApiException(
            'Ошибка защищенного соединения с сервером.',
            statusCode: statusCode,
          );
        default:
          return ApiException(
            'Упс! Что-то пошло не так. Повторите попытку позже.',
            statusCode: statusCode,
          );
      }
    }

    return ApiException('Упс! Что-то пошло не так. Повторите попытку позже.');
  }

  static String? _extractServerMessage(Map<String, dynamic> data) {
    final errStr = data['error']?.toString().trim();
    final msgStr = data['message']?.toString().trim();

    const genericHttpErrors = {
      'Bad Request',
      'Unauthorized',
      'Forbidden',
      'Not Found',
      'Conflict',
      'Too Many Requests',
      'Internal Server Error',
    };

    if (errStr != null &&
        errStr.isNotEmpty &&
        !genericHttpErrors.contains(errStr)) {
      return errStr;
    }
    if (msgStr != null && msgStr.isNotEmpty) {
      return msgStr;
    }
    if (errStr != null && errStr.isNotEmpty) {
      return errStr;
    }
    return null;
  }

  @override
  String toString() => message;
}
