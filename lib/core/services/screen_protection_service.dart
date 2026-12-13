import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, debugPrint, kDebugMode;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:screen_capture_event/screen_capture_event.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_config_service.dart';
import 'capture_signal.dart';
import 'feature_manager.dart';

/// Production-grade screen protection service with extreme security.
///
/// Whether protection is on is controlled from the admin dashboard
/// (Feature Control -> "Block Screenshots & Recording"), stored by the backend
/// as the platform feature `feature_block_screenshots` (`GET /v1/feature`,
/// value `'1'`/`'0'`). The policy fails closed: when the value is unknown
/// (never fetched, missing key, fetch failure) the app stays protected.
class ScreenProtectionService {
  static final ScreenProtectionService _instance = ScreenProtectionService._internal();
  factory ScreenProtectionService() => _instance;
  ScreenProtectionService._internal();

  static const MethodChannel _channel = MethodChannel('com.learnoo.screen_protection');
  static const EventChannel _eventChannel = EventChannel('com.learnoo.screen_protection/events');

  /// Dashboard keys for the "Block Screenshots & Recording" toggle. The web
  /// dashboard writes `feature_*`; `enable_*` is the legacy alias.
  static const List<String> dashboardKeys = [
    'feature_block_screenshots',
    'enable_block_screenshots',
  ];

  /// Last dashboard value seen, so the policy survives restarts offline.
  static const String _policyCacheKey = 'screen_protection_policy_enabled';

  final ScreenCaptureEvent _captureEvent = ScreenCaptureEvent();
  final StreamController<bool> _securityStatusController = StreamController<bool>.broadcast();
  final StreamController<bool> _policyController = StreamController<bool>.broadcast();

  bool _isInitialized = false;
  bool _isSecure = false;
  FeatureManager? _boundFeatureManager;

  /// Dashboard policy. Defaults to protected until a value is known.
  bool _policyEnabled = true;

  /// Recording/capture as reported by the native channel (Android display
  /// listener + Android 15 screen-recording callback, iOS `isCaptured`) and
  /// by the screen_capture_event plugin.
  final CaptureSignal _capture = CaptureSignal();
  final ValueNotifier<bool> _mediaCaptureActive = ValueNotifier<bool>(false);

  /// Re-checks a believed-active capture: the signals are edges that can stay
  /// latched (see [CaptureSignal]).
  Timer? _captureVerifyTimer;
  AppLifecycleListener? _lifecycleListener;
  bool _verifying = false;

  /// How often an active capture is re-checked against the platform.
  /// The server's value (app config `protection.capture_check_seconds`),
  /// 3 seconds by default.
  static Duration get captureVerifyInterval =>
      AppConfigService().config.captureCheckEvery;

  /// True while the screen is being recorded/captured and the dashboard
  /// requires protection: video players must pause and stay muted (the
  /// picture is already black, the sound must not leak either). Goes back to
  /// false when capture stops or the dashboard turns protection off.
  ValueListenable<bool> get mediaCaptureActive => _mediaCaptureActive;

  void _updateMediaCapture() {
    // Android used to close the whole app here, without a word, also for a TV
    // or a second screen. It now does what iOS does: the lecture is paused and
    // muted (the picture is already black) and the player says why.
    _mediaCaptureActive.value = isProtectionActive && _capture.isCapturing;
    _syncCaptureVerifyTimer();
  }

  /// While capture is believed active, keep asking the platform whether it
  /// still is. The signals are edges, so without this a
  /// "started" that is never followed by a "stopped" — AirPlay, mirroring, a
  /// recording begun before launch, or a notification missed while the app was
  /// suspended — left every video player paused and muted for good.
  void _syncCaptureVerifyTimer() {
    if (!_mediaCaptureActive.value) {
      _captureVerifyTimer?.cancel();
      _captureVerifyTimer = null;
      return;
    }
    _captureVerifyTimer ??= Timer.periodic(
      captureVerifyInterval,
      (_) => unawaited(refreshCaptureState()),
    );
  }

  /// Asks the platform whether the screen is being captured right now and
  /// replaces the edge signals with the answer.
  ///
  /// Safe to call at any time; a platform that cannot answer leaves the
  /// current state alone, so protection never relaxes on a failed check.
  Future<void> refreshCaptureState() async {
    if (!Platform.isIOS && !Platform.isAndroid) return;
    if (!_isInitialized || screenCaptureAllowed || _verifying) return;
    _verifying = true;
    try {
      if (Platform.isAndroid) {
        // Two different things are watched on Android (displays and the
        // recorder's file), so each source is asked about its own signal.
        final bool? native = await _readNativeCaptureState();
        final bool? plugin = await _readPluginCaptureState();
        final wasCapturing = _capture.isCapturing;
        if (native != null) _capture.setNative(native);
        if (plugin != null) _capture.setPlugin(plugin);
        _updateMediaCapture();
        if (wasCapturing && !_capture.isCapturing) _resetSecurityStatus();
        return;
      }
      final bool? capturing = await _readCaptureState();
      if (capturing == null) return;
      if (_capture.verify(capturing)) {
        debugPrint(
          '[ScreenProtection] Capture re-checked: ${capturing ? 'active' : 'clear'}',
        );
      }
      _updateMediaCapture();
      if (!capturing && !_capture.isCapturing) _resetSecurityStatus();
    } finally {
      _verifying = false;
    }
  }

  /// The platform's current answer, or null when neither side could answer.
  Future<bool?> _readCaptureState() async =>
      await _readPluginCaptureState() ?? await _readNativeCaptureState();

  Future<bool?> _readPluginCaptureState() async {
    try {
      return await _captureEvent.isRecording();
    } catch (e) {
      debugPrint('[ScreenProtection] Plugin capture check failed: ${e.runtimeType}');
      return null;
    }
  }

  Future<bool?> _readNativeCaptureState() async {
    try {
      return await _channel.invokeMethod<bool>('isScreenRecording');
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('[ScreenProtection] Native capture check failed: ${e.code}');
      return null;
    }
  }

  Stream<bool> get onSecurityStatusChanged => _securityStatusController.stream;
  bool get isSecure => _isSecure;

  /// Emits whenever the dashboard policy changes.
  Stream<bool> get onPolicyChanged => _policyController.stream;

  /// Whether the dashboard currently requires screenshot/recording blocking.
  bool get isPolicyEnabled => _policyEnabled;

  /// Whether protection is actually enforced on this build: the dashboard
  /// policy, except in debug builds (see [screenCaptureAllowed]).
  bool get isProtectionActive => _policyEnabled && !_staffMode && !screenCaptureAllowed;

  /// A teacher, the owner or a supervisor is signed in. Protection is for
  /// students' lessons; staff share their own screen in live sessions, and
  /// with protection on that share would reach students as a black picture
  /// (FLAG_SECURE on Android, the secure canvas on iOS).
  bool _staffMode = false;
  bool get isStaffMode => _staffMode;

  Future<void> setStaffMode(bool on) async {
    if (_staffMode == on) return;
    _staffMode = on;
    await _pushPolicyToNative();
    _policyController.add(_policyEnabled && !on);
    _updateMediaCapture();
    if (!isProtectionActive) _resetSecurityStatus();
  }

  /// Debug builds only: report the device as safe and never react to
  /// screenshot/recording events, so the app can be screen-recorded for the
  /// Play Console permission-declaration videos. The native side skips
  /// FLAG_SECURE under the same condition (debuggable build). Release builds
  /// are unaffected and always follow the dashboard policy.
  static const bool screenCaptureAllowed = kDebugMode;

  Future<void> initialize() async {
    if (_isInitialized) return;
    _isInitialized = true;

    await _loadCachedPolicy();
    await _pushPolicyToNative();

    if (screenCaptureAllowed) {
      _resetSecurityStatus();
      return;
    }

    // Hybrid Detection: Plugin + Native
    _captureEvent.addScreenShotListener((_) => _handleSecurityBreach());
    _captureEvent.addScreenRecordListener((recording) {
      _capture.setPlugin(recording);
      _updateMediaCapture();
      if (recording) _handleSecurityBreach();
    });
    _captureEvent.watch();

    _eventChannel.receiveBroadcastStream().listen((data) {
      if (data is Map && data['event'] == 'recording_started') {
        _capture.setNative(true);
        _updateMediaCapture();
        _handleSecurityBreach();
      } else if (data is Map && data['event'] == 'screenshot') {
        _handleSecurityBreach();
      } else if (data is Map && data['event'] == 'recording_stopped') {
        _capture.setNative(false);
        _updateMediaCapture();
        _resetSecurityStatus();
      }
    });

    // Coming back to the foreground is when a missed capture transition shows
    // up, so re-check then as well as on the periodic timer.
    _lifecycleListener ??= AppLifecycleListener(
      onResume: () => unawaited(refreshCaptureState()),
    );

    unawaited(_checkInitialStatus());
  }

  /// Follow the dashboard value held by [manager], now and whenever the
  /// features are refreshed.
  void bindFeatureManager(FeatureManager manager) {
    if (identical(_boundFeatureManager, manager)) return;
    _boundFeatureManager?.removeListener(_onFeaturesChanged);
    _boundFeatureManager = manager;
    manager.addListener(_onFeaturesChanged);
    _onFeaturesChanged();
  }

  void _onFeaturesChanged() {
    final manager = _boundFeatureManager;
    if (manager == null) return;
    unawaited(setPolicyEnabled(resolvePolicy(manager)));
  }

  /// Resolve the dashboard policy from the feature list, failing closed.
  ///
  /// A key that is present decides the policy. When no key is present, the
  /// last known dashboard value is kept (which itself defaults to protected).
  bool resolvePolicy(FeatureManager manager) {
    for (final key in dashboardKeys) {
      if (manager.hasFeature(key)) return manager.isEnabled(key);
    }
    return _policyEnabled;
  }

  /// Apply a dashboard policy value: persist it and update native protection.
  Future<void> setPolicyEnabled(bool enabled) async {
    if (enabled == _policyEnabled) {
      // Still re-assert natively so the window flag matches after restarts.
      await _pushPolicyToNative();
      return;
    }
    _policyEnabled = enabled;
    debugPrint('[ScreenProtection] Dashboard policy: ${enabled ? 'protected' : 'allowed'}');
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_policyCacheKey, enabled);
    } catch (e) {
      debugPrint('[ScreenProtection] Failed to cache policy: $e');
    }
    await _pushPolicyToNative();
    _policyController.add(enabled);
    _updateMediaCapture();
    if (!isProtectionActive) {
      // Clear any breach overlay raised while protection was on.
      _resetSecurityStatus();
    } else if (_isInitialized && !screenCaptureAllowed) {
      unawaited(_checkInitialStatus());
    }
  }

  Future<void> _loadCachedPolicy() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _policyEnabled = prefs.getBool(_policyCacheKey) ?? true;
    } catch (e) {
      debugPrint('[ScreenProtection] Failed to read cached policy: $e');
      _policyEnabled = true;
    }
  }

  /// Native sides persist the value themselves (Android SharedPreferences,
  /// iOS UserDefaults) so it applies before Dart runs on the next cold start.
  ///
  /// `allowCapture` carries [screenCaptureAllowed] (debug builds) to the
  /// platform: Android decides that itself from its debuggable flag and
  /// ignores the argument, while iOS has no build-time equivalent it can
  /// trust and uses this to skip the secure canvas in debug builds, keeping
  /// the two platforms' debug exception the same.
  Future<void> _pushPolicyToNative() async {
    try {
      await _channel.invokeMethod(
        _policyEnabled && !_staffMode ? 'enableGlobalProtection' : 'disableGlobalProtection',
        <String, dynamic>{'allowCapture': screenCaptureAllowed},
      );
    } on MissingPluginException {
      // Platform without the native channel (e.g. tests/desktop).
    } on PlatformException catch (e) {
      debugPrint('[ScreenProtection] Native policy update failed: ${e.code}');
    }
  }

  void _handleSecurityBreach() {
    if (!isProtectionActive) return;
    _isSecure = false;
    _securityStatusController.add(false);
  }

  void _resetSecurityStatus() {
    _isSecure = true;
    _securityStatusController.add(true);
  }

  Future<void> _checkInitialStatus() async {
    try {
      final status = await getProtectionStatus();
      _capture.setNative(status['isRecording'] == true);
      _updateMediaCapture();
      _isSecure = !isProtectionActive ||
          (!(status['isRecording'] ?? false) && !(status['isJailbroken'] ?? false));
    } catch (e) {
      debugPrint('[ScreenProtection] Status check failed: $e');
      return;
    }
    _securityStatusController.add(_isSecure);
  }

  Future<Map<String, dynamic>> getProtectionStatus() async {
    if (screenCaptureAllowed) {
      return {
        'isGlobalEnabled': false,
        'isSecure': false,
        'isRecording': false,
        'isJailbroken': false,
        'isMultiWindow': false,
      };
    }
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('getProtectionStatus');
    return result?.cast<String, dynamic>() ?? {};
  }

  Future<bool> detectSuspiciousApps() async {
    if (!isProtectionActive || !Platform.isAndroid) return false;
    final List<dynamic>? apps = await _channel.invokeMethod('detectSuspiciousApps');
    return apps != null && apps.isNotEmpty;
  }

  Future<bool> isUsageStatsPermissionGranted() async {
    if (!Platform.isAndroid) return true;
    return await _channel.invokeMethod('isUsageStatsPermissionGranted');
  }

  Future<void> requestUsageStatsPermission() async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod('requestUsageStatsPermission');
    }
  }
}
