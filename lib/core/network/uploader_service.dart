import 'dart:developer';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'api_client.dart';
import 'api_exceptions.dart';

/// Provider for the UploaderService
final uploaderServiceProvider = Provider<UploaderService>((ref) {
  final apiClient = ref.watch(apiClientProvider);
  final service = UploaderService(apiClient);
  ref.onDispose(service.dispose);
  return service;
});

class UploaderService {
  static const int _maxUploadBytes = 25 * 1024 * 1024; // 25 MB safety cap

  final ApiClient _apiClient;

  /// Dedicated unauthenticated Dio client for direct MinIO/S3 PUT uploads
  /// (never attaches Klinciti JWT headers; reuses TLS connections).
  final Dio _uploadDio;
  bool _isDisposed = false;

  UploaderService(this._apiClient)
    : _uploadDio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          sendTimeout: const Duration(seconds: 120),
          receiveTimeout: const Duration(seconds: 60),
          responseType: ResponseType.plain,
        ),
      );

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _uploadDio.close(force: true);
  }

  /// Uploads a file directly to cloud storage (MinIO/S3) via a backend Presigned URL.
  /// Compresses images (including HEIC/HEIF/JFIF -> JPEG) and strips EXIF GPS metadata.
  Future<String> uploadFileDirectly({
    required File file,
    required String endpoint,
    Map<String, dynamic>? payloadData,
    bool compress = true,
    String imageContext =
        'profile', // 'profile', 'avatar', 'kyc', 'jobs', 'banner', 'chats'
    bool isGetRequest = false,
    ProgressCallback? onSendProgress,
    CancelToken? cancelToken,
  }) async {
    if (_isDisposed) {
      throw ApiException('Сервис загрузки недоступен');
    }

    File fileToUpload = file;
    File? tempCompressedFile;

    try {
      if (!await file.exists()) {
        throw ApiException('Выбранный файл не найден');
      }

      final originalLength = await file.length();
      if (originalLength <= 0) {
        throw ApiException('Файл пуст и не может быть загружен');
      }

      final originalName = _sanitizeFileName(p.basename(file.path));
      String finalFileName = originalName;

      // 1. Client-Side Image Compression & EXIF GPS Stripping (skip GIFs)
      final ext = p.extension(originalName).toLowerCase();
      final isCompressibleImage = _isCompressibleImageExtension(ext);

      if (compress && isCompressibleImage) {
        final ctx = imageContext.trim().toLowerCase();
        final isAvatar = ctx == 'profile' || ctx == 'avatar';
        final isBanner = ctx == 'banner';
        final isKyc = ctx == 'kyc';

        final int targetDimension = isAvatar ? 600 : 1920;
        final int quality = isAvatar ? 70 : (isBanner ? 90 : (isKyc ? 85 : 80));

        try {
          final baseName = _sanitizeBaseName(
            p.basenameWithoutExtension(originalName),
          );
          final compressedName = '$baseName.jpg';

          final tempDir = await getTemporaryDirectory();
          final targetPath = p.join(
            tempDir.path,
            'upload_${DateTime.now().microsecondsSinceEpoch}_$compressedName',
          );

          final XFile? compressed =
              await FlutterImageCompress.compressAndGetFile(
                file.absolute.path,
                targetPath,
                quality: quality,
                minWidth: targetDimension,
                minHeight: targetDimension,
                format: CompressFormat.jpeg,
                keepExif: false, // Strip GPS & device EXIF for user privacy
                autoCorrectionAngle: true,
              );

          if (compressed != null) {
            final candidate = File(compressed.path);
            if (await candidate.exists() && await candidate.length() > 0) {
              tempCompressedFile = candidate;
              fileToUpload = candidate;
              finalFileName = compressedName;
            }
          }
        } catch (error) {
          if (kDebugMode) {
            log(
              'Client-side compression failed, falling back to original file: $error',
              name: 'UploaderService',
            );
          }
          finalFileName = originalName;
          fileToUpload = file;
        }
      }

      // 2. Validate final file size before requesting a presigned URL
      final fileLength = await fileToUpload.length();
      if (fileLength <= 0) {
        throw ApiException('Файл пуст и не может быть загружен');
      }
      if (fileLength > _maxUploadBytes) {
        throw ApiException('Размер файла превышает допустимый предел (25 МБ)');
      }

      // 3. Request Presigned URL from the Fastify backend
      final requestBody = <String, dynamic>{
        ...?payloadData,
        'fileName': finalFileName,
      };

      final Response<dynamic> presignedResponse = isGetRequest
          ? await _apiClient.dio.get(
              endpoint,
              queryParameters: requestBody,
              cancelToken: cancelToken,
            )
          : await _apiClient.dio.post(
              endpoint,
              data: requestBody,
              cancelToken: cancelToken,
            );

      final rawBody = presignedResponse.data is Map
          ? Map<String, dynamic>.from(presignedResponse.data as Map)
          : <String, dynamic>{};
      final data = rawBody['data'] is Map
          ? Map<String, dynamic>.from(rawBody['data'] as Map)
          : rawBody;

      final String uploadUrl =
          (data['url'] ?? data['uploadUrl'] ?? data['presignedUrl'] ?? '')
              .toString()
              .trim();
      final String publicUrl = (data['publicUrl'] ?? '').toString().trim();
      final String mimeType =
          (data['mimeType'] ?? '').toString().trim().isNotEmpty
          ? data['mimeType'].toString().trim()
          : _inferMimeType(finalFileName);

      if (uploadUrl.isEmpty || publicUrl.isEmpty) {
        throw ApiException('Сервер не вернул ссылку для загрузки файла');
      }

      final parsedUploadUri = Uri.tryParse(uploadUrl);
      if (parsedUploadUri == null || !parsedUploadUri.hasScheme) {
        throw ApiException('Некорректный адрес хранилища для загрузки');
      }

      if (kReleaseMode && parsedUploadUri.scheme.toLowerCase() != 'https') {
        throw ApiException('Небезопасный URL хранилища в production-сборке');
      }

      if (_isDisposed) {
        throw ApiException('Загрузка отменена');
      }

      // 4. Stream file directly to Cloud Storage via unauthenticated PUT
      try {
        final uploadResult = await _uploadDio.put<String>(
          uploadUrl,
          data: fileToUpload.openRead(),
          cancelToken: cancelToken,
          onSendProgress: onSendProgress,
          options: Options(
            contentType: mimeType,
            responseType: ResponseType.plain,
            headers: {Headers.contentLengthHeader: fileLength},
          ),
        );

        final statusCode = uploadResult.statusCode ?? 0;
        if (statusCode < 200 || statusCode >= 300) {
          throw ApiException(
            'Ошибка хранилища при загрузке файла ($statusCode)',
            statusCode: statusCode,
          );
        }
      } on DioException catch (e) {
        if (kDebugMode) {
          log(
            'MinIO/S3 PUT failed (${e.response?.statusCode}): ${e.response?.data ?? e.message}',
            name: 'UploaderService',
          );
        }
        if (e.type == DioExceptionType.cancel) {
          throw ApiException('Загрузка файла отменена');
        }
        if (e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.sendTimeout ||
            e.type == DioExceptionType.receiveTimeout) {
          throw ApiException(
            'Превышено время ожидания загрузки. Проверьте интернет и попробуйте снова.',
          );
        }
        if (e.type == DioExceptionType.connectionError) {
          throw ApiException(
            'Нет соединения с сервером хранения. Проверьте интернет.',
          );
        }
        final code = e.response?.statusCode;
        throw ApiException(
          code == 403
              ? 'Срок действия ссылки загрузки истёк. Попробуйте ещё раз.'
              : 'Не удалось загрузить файл в облачное хранилище. Попробуйте ещё раз.',
          statusCode: code,
        );
      }

      return publicUrl;
    } on ApiException {
      rethrow;
    } on DioException catch (e) {
      if (kDebugMode) {
        log(
          'Presign API DioException (${e.response?.statusCode}): ${e.response?.data ?? e.message}',
          name: 'UploaderService',
        );
      }
      throw ApiException.fromDioException(e);
    } catch (e) {
      if (kDebugMode) {
        log('Upload failed: $e', name: 'UploaderService');
      }
      throw ApiException('Не удалось загрузить файл. Попробуйте ещё раз.');
    } finally {
      // Always clean up temporary compressed files, even when uploads fail
      if (tempCompressedFile != null && tempCompressedFile.path != file.path) {
        try {
          if (await tempCompressedFile.exists()) {
            await tempCompressedFile.delete();
          }
        } catch (_) {
          // Best-effort temp cache cleanup
        }
      }
    }
  }

  bool _isCompressibleImageExtension(String ext) {
    return ext == '.png' ||
        ext == '.jpg' ||
        ext == '.jpeg' ||
        ext == '.jfif' ||
        ext == '.webp' ||
        ext == '.heic' ||
        ext == '.heif';
  }

  String _sanitizeBaseName(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    if (cleaned.isEmpty) return 'file';
    return cleaned.length > 60 ? cleaned.substring(0, 60) : cleaned;
  }

  String _sanitizeFileName(String rawName) {
    final ext = p.extension(rawName).toLowerCase();
    final base = _sanitizeBaseName(p.basenameWithoutExtension(rawName));
    return '$base$ext';
  }

  String _inferMimeType(String name) {
    switch (p.extension(name).toLowerCase()) {
      case '.png':
        return 'image/png';
      case '.webp':
        return 'image/webp';
      case '.gif':
        return 'image/gif';
      case '.heic':
        return 'image/heic';
      case '.heif':
        return 'image/heif';
      case '.pdf':
        return 'application/pdf';
      case '.jfif':
      default:
        return 'image/jpeg';
    }
  }
}
