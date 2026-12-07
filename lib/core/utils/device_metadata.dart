import 'dart:async';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

typedef DeviceHeaderMap = Map<String, String>;

class DeviceMetadata {
  DeviceMetadata._();

  static const Duration _lookupTimeout = Duration(seconds: 3);
  static Future<DeviceHeaderMap>? _cachedFuture;

  /// Returns immutable, ASCII-safe HTTP headers describing the client device and OS.
  static Future<DeviceHeaderMap> getHeaders() {
    return _cachedFuture ??= _resolveHeaders();
  }

  /// Clears cached metadata (useful in tests or after runtime failures).
  @visibleForTesting
  static void resetCache() {
    _cachedFuture = null;
  }

  static String _cleanHeader(
    String raw, {
    int maxLength = 80,
    String fallback = 'unknown',
  }) {
    final asciiOnly = raw
        .replaceAll(RegExp(r'[^\x20-\x7E]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (asciiOnly.isEmpty) return fallback;
    if (asciiOnly.length <= maxLength) return asciiOnly;
    return asciiOnly.substring(0, maxLength);
  }

  static Future<DeviceHeaderMap> _resolveHeaders() async {
    String platform = 'unknown';
    String osVersion = 'unknown';
    String deviceModel = 'unknown';
    String appVersion = 'unknown';
    bool resolvedAny = false;

    try {
      final pkg = await PackageInfo.fromPlatform().timeout(_lookupTimeout);
      final ver = pkg.version.trim();
      final build = pkg.buildNumber.trim();
      if (ver.isNotEmpty) {
        appVersion = build.isNotEmpty ? '$ver+$build' : ver;
        resolvedAny = true;
      }
    } catch (_) {}

    try {
      final deviceInfo = DeviceInfoPlugin();

      if (kIsWeb) {
        final web = await deviceInfo.webBrowserInfo.timeout(_lookupTimeout);
        platform = 'web';
        osVersion = web.platform?.trim().isNotEmpty == true
            ? web.platform!
            : 'web';
        deviceModel = web.browserName.name;
        resolvedAny = true;
      } else {
        switch (defaultTargetPlatform) {
          case TargetPlatform.android:
            final android = await deviceInfo.androidInfo.timeout(
              _lookupTimeout,
            );
            final brand = android.manufacturer.trim();
            final model = android.model.trim();
            final fullModel =
                brand.isNotEmpty &&
                    !model.toLowerCase().startsWith(brand.toLowerCase())
                ? '$brand$model'.trim()
                : model;

            platform = 'android';
            osVersion =
                'Android ${android.version.release} (API${android.version.sdkInt})';
            deviceModel = fullModel.isNotEmpty ? fullModel : 'Android Device';
            resolvedAny = true;
            break;

          case TargetPlatform.iOS:
            final ios = await deviceInfo.iosInfo.timeout(_lookupTimeout);
            final machine = ios.utsname.machine.trim();

            platform = 'ios';
            osVersion = '${ios.systemName}${ios.systemVersion}';
            deviceModel = machine.isNotEmpty ? machine : ios.model;
            resolvedAny = true;
            break;

          case TargetPlatform.macOS:
          case TargetPlatform.windows:
          case TargetPlatform.linux:
          case TargetPlatform.fuchsia:
            platform = defaultTargetPlatform.name.toLowerCase();
            osVersion = defaultTargetPlatform.name;
            deviceModel = 'Desktop';
            resolvedAny = true;
            break;
        }
      }
    } catch (_) {}

    // Avoid permanently caching all-'unknown' if channels failed during cold start
    if (!resolvedAny) {
      _cachedFuture = null;
    }

    return Map<String, String>.unmodifiable(<String, String>{
      'X-App-Platform': _cleanHeader(platform, maxLength: 20),
      'X-Device-OS': _cleanHeader(osVersion, maxLength: 60),
      'X-Device-Model': _cleanHeader(deviceModel, maxLength: 80),
      'X-App-Version': _cleanHeader(appVersion, maxLength: 32),
    });
  }
}
