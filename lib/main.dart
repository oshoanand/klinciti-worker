import 'dart:async';
import 'dart:developer';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:overlay_support/overlay_support.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Core Imports
import 'core/network/api_client.dart';
import 'core/notifications/notification_service.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/date_formatter.dart';
import 'core/utils/device_metadata.dart';
import 'shared/widgets/global_network_wrapper.dart';

// Feature Imports
import 'features/auth/providers/auth_provider.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'firebase_options.dart';

Future<void> main() async {
  // 1. Ensure Flutter bindings are initialized before calling native plugins
  WidgetsFlutterBinding.ensureInitialized();

  // Pre-warm device headers in parallel with Firebase & locale init (non-blocking)
  unawaited(DeviceMetadata.getHeaders());

  // Lock orientation to portrait for consistent mobile layout
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // 2. Initialize Firebase & single Background FCM Handler safely (bounded timeout)
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    ).timeout(const Duration(seconds: 8));
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  } catch (e) {
    log('⚠️ Firebase initialization error: $e');
  }

  // 3. Initialize Date Formatting for Russian Locale (Intl + DateFormatter)
  try {
    await initializeDateFormatting('ru_RU', null);
    await DateFormatter.initialize();
  } catch (e) {
    log('⚠️ DateFormatter initialization error: $e');
  }

  // 4. Create top-level Riverpod ProviderContainer & bind global 401 handler
  // before any startup HTTP calls run
  final container = ProviderContainer();
  container.read(onUnauthorizedProvider.notifier).state = () {
    unawaited(container.read(authControllerProvider).clearSession());
  };

  // 5. Pre-load first-launch onboarding flag synchronously into Riverpod
  // so GoRouter opens directly on OnboardingScreen with zero frame flash
  try {
    final prefs = await SharedPreferences.getInstance().timeout(
      const Duration(seconds: 3),
    );
    container.read(hasSeenOnboardingProvider.notifier).state =
        prefs.getBool(kHasSeenOnboardingKey) ?? false;
  } catch (e) {
    log('⚠️ SharedPreferences onboarding read error: $e');
    container.read(hasSeenOnboardingProvider.notifier).state = true;
  }

  // 6. Pre-load local Auth State safely (bounded so corrupt keystore never hangs splash)
  try {
    await container
        .read(authControllerProvider)
        .checkInitialAuth()
        .timeout(const Duration(seconds: 5));
  } catch (e) {
    log('⚠️ checkInitialAuth error: $e');
  }

  // 7. Render first frame immediately so OS notification permission dialogs never stall splash
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const OverlaySupport.global(child: KlincitiWorkerApp()),
    ),
  );

  // 8. Initialize notification channels, OS permission prompt, and cold-start tap routing
  // right after the first frame is painted
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(
      container.read(notificationServiceProvider).initialize().catchError((
        Object e,
      ) {
        log('⚠️ NotificationService initialization error: $e');
      }),
    );
  });
}

class KlincitiWorkerApp extends ConsumerWidget {
  const KlincitiWorkerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);

    return MaterialApp.router(
      title: 'Klinciti Партнёр',
      debugShowCheckedModeBanner: false,

      // Wraps the entire app to show "No Internet" banners globally
      builder: (context, child) {
        return GlobalNetworkWrapper(child: child ?? const SizedBox.shrink());
      },

      // ==========================================
      // THEMING (Forced Light Mode to match Slate/White UI cards)
      // ==========================================
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.light,

      // ==========================================
      // LOCALIZATION (ru_RU)
      // ==========================================
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ru', 'RU'), Locale('en', 'US')],
      locale: const Locale('ru', 'RU'),

      // ==========================================
      // ROUTING
      // ==========================================
      routerConfig: router,
    );
  }
}
