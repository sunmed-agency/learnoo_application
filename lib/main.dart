import 'dart:async';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'core/services/screen_protection_service.dart';
import 'core/services/notification_service.dart';
import 'core/services/push_service.dart';
import 'core/services/share_link_service.dart';
import 'features/home/presentation/share_link_opener.dart';
import 'core/network/api_client.dart';
import 'core/services/websocket_service.dart';
import 'core/services/app_config_service.dart';
import 'core/services/encrypted_video_service.dart';
import 'core/utils/text_overrides_asset_loader.dart';
import 'core/widgets/maintenance_gate.dart';
import 'core/services/feature_service.dart';
import 'core/services/feature_manager.dart';
import 'core/services/video_settings_service.dart';
import 'core/theme/dynamic_theme.dart';
import 'core/local/hive_service.dart';
import 'core/sync/sync_service.dart';
import 'core/sync/sync_processors.dart';
import 'core/widgets/app_update_gate.dart';
import 'core/widgets/back_button_handler.dart';
import 'features/auth/presentation/screens/login_screen.dart';
import 'features/auth/presentation/screens/splash_screen.dart';
import 'core/session/current_student.dart';
import 'core/session/session_end_reason.dart';
import 'core/session/session_manager.dart';
import 'features/home/data/notification_sync_service.dart';
import 'features/home/presentation/screens/notifications_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(_clearStaleVideoCache());
  // The saved language and the local database do not depend on each other:
  // both load at once. Hive must be up before any repository operation, and
  // before the sync service that reads its queue.
  final hiveService = HiveService();
  final syncService = SyncService();
  await Future.wait([
    EasyLocalization.ensureInitialized(),
    hiveService.initialize().then((_) => syncService.initialize()),
  ]);

  // Register all sync processors for pending actions
  // This enables offline queue to sync comments, progress, posts, etc.
  SyncProcessors.registerAll(syncService);

  // Who is signed in, read off the device (no network): downloads, queued
  // views and view rules are the account's, so it must be known before any
  // of them is read — also when the app starts offline.
  try {
    await CurrentStudent().load();
  } catch (e) {
    debugPrint('[main] could not read the signed-in account: $e');
  }

  // Plain leftovers of older builds removed, older downloads moved to the
  // authenticated encryption. In the background: startup does not wait.
  unawaited(EncryptedVideoService().secureStoredDownloads());

  // Sync any pending offline actions if online on startup
  if (syncService.isOnline && syncService.pendingCount > 0) {
    unawaited(syncService.syncPendingActions());
  }

  // Parallelize independent service initializations for faster startup
  // These services don't depend on each other, so we can load them simultaneously
  final results = await Future.wait([
    screenProtectionInitialization(),
    notificationInitialization(),
    featureInitialization(),
    // Push (Firebase) when this build has its config files; otherwise off.
    PushService().initialize(),
    // Last good app config off the device (no network): the texts the server
    // replaced are needed before the first frame.
    AppConfigService().initialize(),
  ]);

  // Timings, option lists, home order, maintenance and texts owned by the
  // server. Never waited for: the app starts on the saved copy or defaults.
  AppConfigService().start();

  // Exam / live session links shared by teachers, including the one that
  // started the app; opened once the student's home screen is up.
  ShareLinkService()
    ..open = openShareLink
    ..start();

  final screenProtection = results[0] as ScreenProtectionService;
  final notificationService = results[1] as NotificationService;
  final featureServices = results[2] as Map<String, dynamic>;
  final featureManager = featureServices['manager'] as FeatureManager;
  final featureService = featureServices['service'] as FeatureService;
  final themeService = featureServices['theme'] as DynamicThemeService;

  // Screenshot/recording blocking follows the dashboard feature
  // `feature_block_screenshots` (cached features + last known value, protected
  // when unknown) and updates whenever features are refreshed.
  screenProtection.bindFeatureManager(featureManager);
  // The screen-awake window is saved through the feature store, so a student
  // token that cannot read /v1/video-settings still gets it with the features.
  unawaited(
    featureService
        .fetchFeatures()
        .whenComplete(() => VideoSettingsService().refresh()),
  );

  // How long a lecture holds the screen awake (`sleep_per_minute`) is read
  // right after the features above — once, not a second time from here. The
  // cached value is already loaded, so playback works from the first frame.

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
    ),
  );
  
  runApp(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('ar')],
      path: 'assets/translations',
      fallbackLocale: const Locale('en'),
      // Bundled texts with the server's replacements (app config `texts`)
      // laid over them; new replacements apply on the next start.
      assetLoader: TextOverridesAssetLoader(
        (language) => AppConfigService().config.textsFor(language),
      ),
      // Use real CLDR plural rules so Arabic picks zero/one/two/few/many/other.
      ignorePluralRules: false,
      child: LearnooApp(
        themeService: themeService,
        featureManager: featureManager,
      ),
    ),
  );
}

class LearnooApp extends StatefulWidget {
  final DynamicThemeService themeService;
  final FeatureManager featureManager;

  const LearnooApp({
    super.key,
    required this.themeService,
    required this.featureManager,
  });

  @override
  State<LearnooApp> createState() => _HomeAppState();
}

class _HomeAppState extends State<LearnooApp> with WidgetsBindingObserver {
  final WebSocketService _webSocketService = WebSocketService();

  @override
  void initState() {
    super.initState();
    widget.featureManager.addListener(_onFeaturesChanged);
    widget.themeService.addListener(_onFeaturesChanged);
    WidgetsBinding.instance.addObserver(this);
    ApiClient.onUnauthorized = _onSessionRevoked;
    // Student notifications in the phone's notification bar while the app
    // runs: sync now, on resume and periodically. While it is in the
    // background or closed they arrive as pushes (PushService).
    NotificationService().setOpenNotificationsHandler(_openNotificationsScreen);
    NotificationSyncService().start();
  }

  @override
  void dispose() {
    widget.themeService.removeListener(_onFeaturesChanged);
    widget.featureManager.removeListener(_onFeaturesChanged);
    WidgetsBinding.instance.removeObserver(this);
    ApiClient.onUnauthorized = null;
    NotificationService().setOpenNotificationsHandler(null);
    NotificationSyncService().pause();
    _webSocketService.disconnect();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _webSocketService.connect();
        _webSocketService.subscribeToNotifications();
        NotificationSyncService().resume();
        // Pick up dashboard changes (e.g. screenshot blocking) on resume.
        final featureService = FeatureService();
        if (featureService.needsRefresh(maxAge: const Duration(minutes: 5))) {
          unawaited(
            featureService
                .fetchFeatures()
                .whenComplete(() => VideoSettingsService().refresh()),
          );
        } else {
          unawaited(VideoSettingsService().refreshIfStale());
        }
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _webSocketService.unsubscribeFromNotifications();
        NotificationSyncService().pause();
        break;
      case AppLifecycleState.inactive:
        _webSocketService.unsubscribeFromNotifications();
        break;
      case AppLifecycleState.hidden:
        break;
    }
  }

  void _onFeaturesChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = context.locale;

    // Every API request carries this as the `lang` header, so the backend
    // returns content in the language the student is actually reading —
    // matching how the web dashboard sends its `locale` cookie.
    ApiClient.locale = locale.languageCode;

    return MaterialApp(
      navigatorKey: appNavigatorKey,
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: locale,
      title: widget.featureManager.platformName,
      debugShowCheckedModeBanner: false,
      theme: widget.themeService.getLightTheme(),
      darkTheme: widget.themeService.getDarkTheme(),
      themeMode: widget.themeService.themeMode,
      home: const BackButtonHandler(
        child: SplashScreen(),
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: locale.languageCode == 'ar'
              ? TextDirection.rtl
              : TextDirection.ltr,
          // Above the navigator: an app below the dashboard's minimum version
          // shows only the "update required" screen; under it, the server's
          // maintenance notice.
          child: AppUpdateGate(child: MaintenanceGate(child: child!)),
        );
      },
    );
  }

  static const String _notificationsRouteName = '/notifications';

  /// Tap on a student notification in the tray: open the notifications
  /// screen on top of wherever the student is (once, not stacked).
  Future<void> _openNotificationsScreen() async {
    if (!await SessionManager().isSignedIn) return;
    final navigator = appNavigatorKey.currentState;
    if (navigator == null) return;
    var alreadyOpen = false;
    navigator.popUntil((route) {
      alreadyOpen = route.settings.name == _notificationsRouteName;
      return true;
    });
    if (alreadyOpen) return;
    navigator.push(
      MaterialPageRoute(
        settings: const RouteSettings(name: _notificationsRouteName),
        builder: (_) => const NotificationsScreen(),
      ),
    );
  }

  /// Wired to [ApiClient.onUnauthorized]: any 401 that is not a business rule
  /// drops the session and returns the student to sign-in, from wherever they
  /// were. The web does the same in `handleResponse`.
  void _onSessionRevoked(SessionEndReason reason) {
    _webSocketService.disconnect();
    final navigator = appNavigatorKey.currentState;
    if (navigator == null) return;
    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => LoginScreen(sessionNotice: reason)),
      (route) => false,
    );
  }
}

/// Lets services outside the widget tree drive navigation (session expiry).
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

// Helper functions for parallel service initialization
Future<ScreenProtectionService> screenProtectionInitialization() async {
  final service = ScreenProtectionService();
  await service.initialize();
  return service;
}

Future<NotificationService> notificationInitialization() async {
  final service = NotificationService();
  await service.initialize();
  // Permission is asked once the student is signed in (PushService.start).
  return service;
}

Future<Map<String, dynamic>> featureInitialization() async {
  final featureManager = FeatureManager();
  await featureManager.initialize();

  final featureService = FeatureService();
  await featureService.initialize();

  final themeService = DynamicThemeService();
  await themeService.initialize();

  // Last good `sleep_per_minute` off the device, so the lecture player knows
  // the window before any request completes.
  await VideoSettingsService().initialize();

  return {
    'manager': featureManager,
    'service': featureService,
    'theme': themeService,
  };
}

/// Deletes the player's disk cache on Android before any player exists. Older
/// builds cached HLS playlists and keys there, and a stale playlist made lessons
/// restart or close; HLS is no longer cached, and this also removes the keys.
Future<void> _clearStaleVideoCache() async {
  if (!Platform.isAndroid) return;
  try {
    final dir = Directory('${(await getTemporaryDirectory()).path}/betterPlayerCache');
    if (await dir.exists()) await dir.delete(recursive: true);
  } catch (_) {
    // Best effort: a cache that cannot be removed only costs space.
  }
}
