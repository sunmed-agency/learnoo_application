import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../network/api_constants.dart';
import 'server_clock.dart';

/// What the server may change in the app without a store release
/// (`GET /v1/app-config`): timings, option lists, the order of the home
/// sections, a maintenance notice and replacement texts.
///
/// [defaults] is what the app does when the server has never answered. Every
/// value is read tolerantly and clamped to the same ranges as the backend, so
/// a wrong value falls back to its default instead of reaching a screen.
@immutable
class AppConfig {
  const AppConfig({
    this.maintenanceEnabled = false,
    this.maintenanceMessageAr,
    this.maintenanceMessageEn,
    this.heartbeatSeconds = defaultHeartbeatSeconds,
    this.speeds = defaultSpeeds,
    this.sleepTimerMinutes = defaultSleepTimerMinutes,
    this.resumeMinSeconds = defaultResumeMinSeconds,
    this.captureCheckSeconds = defaultCaptureCheckSeconds,
    this.appScanSeconds = defaultAppScanSeconds,
    this.watermarkMoveSeconds = defaultWatermarkMoveSeconds,
    this.otpResendSeconds = defaultOtpResendSeconds,
    this.homeSections = defaultHomeSections,
    this.limits = defaultLimits,
    this.courseTabs = defaultCourseTabs,
    this.disabledFeatures = const {},
    this.contactLinks = const {},
    this.textsAr = const {},
    this.textsEn = const {},
  });

  /// The highest `version` this app understands. A higher one means the
  /// shape changed in a way this app must not read; the answer is ignored.
  static const int supportedVersion = 1;

  static const int defaultHeartbeatSeconds = 15;
  static const List<double> defaultSpeeds = [
    0.25,
    0.5,
    0.75,
    1,
    1.25,
    1.5,
    1.75,
    2,
  ];
  static const List<int> defaultSleepTimerMinutes = [0, 5, 10, 15, 30, 45, 60];
  static const int defaultResumeMinSeconds = 15;
  static const int defaultCaptureCheckSeconds = 3;
  static const int defaultAppScanSeconds = 5;
  static const int defaultWatermarkMoveSeconds = 10;
  static const int defaultOtpResendSeconds = 81;

  /// Every home section the server can order or hide.
  static const Set<String> knownHomeSections = {
    'live_classes',
    'continue_watching',
    'subjects',
    'notes',
    'libraries',
    'latest_posts',
    'latest_exams',
  };

  /// The order the home screen had before it followed the server.
  static const List<String> defaultHomeSections = [
    'continue_watching',
    'subjects',
    'latest_posts',
    'latest_exams',
    'live_classes',
    'notes',
    'libraries',
  ];

  /// How many items each home section shows, and the allowed range.
  static const Map<String, int> defaultLimits = {
    'continue_watching': 10,
    'latest_exams': 3,
    'latest_posts': 3,
    'libraries': 5,
    'live_classes': 3,
  };
  static const Map<String, List<int>> limitRanges = {
    'continue_watching': [1, 30],
    'latest_exams': [1, 20],
    'latest_posts': [1, 20],
    'libraries': [1, 30],
    'live_classes': [1, 20],
  };

  /// Course page tabs in the platform's order; one not listed is hidden.
  static const List<String> defaultCourseTabs = [
    'lectures',
    'exams',
    'community',
    'live',
    'notes',
    'library',
  ];

  /// Newer parts of the app the server can turn off.
  static const Set<String> knownFeatures = {
    'social_links',
    'lesson_tabs',
    'exam_sections',
    'countdown_tiles',
    'background_downloads',
  };

  /// The profile's "contact us" buttons.
  static const List<String> contactNames = [
    'whatsapp',
    'telegram',
    'website',
    'facebook',
  ];

  static const AppConfig defaults = AppConfig();

  final bool maintenanceEnabled;
  final String? maintenanceMessageAr;
  final String? maintenanceMessageEn;

  /// Seconds between two watch heartbeats (5–60).
  final int heartbeatSeconds;

  /// Playback speeds offered by the player (0.25–2).
  final List<double> speeds;

  /// Sleep-timer choices in minutes; 0 means off (0–720).
  final List<int> sleepTimerMinutes;

  /// A saved place nearer than this to the start or the end is not offered
  /// as "continue where you stopped" (5–300).
  final int resumeMinSeconds;

  /// Seconds between two re-checks of an active screen capture (1–30).
  final int captureCheckSeconds;

  /// Seconds between two scans for recording apps (2–60).
  final int appScanSeconds;

  /// Seconds between two moves of the moving watermark (3–120).
  final int watermarkMoveSeconds;

  /// Seconds before the OTP code can be sent again (20–600).
  final int otpResendSeconds;

  /// Home sections in the order to draw them; one not listed is hidden.
  final List<String> homeSections;

  /// Items per home section, by section name.
  final Map<String, int> limits;

  /// Course page tabs in the order to draw them.
  final List<String> courseTabs;

  /// Features the server turned off; every other one is on.
  final Set<String> disabledFeatures;

  /// "Contact us" links by name; a missing one hides its button.
  final Map<String, String> contactLinks;

  int limit(String section) => limits[section] ?? defaultLimits[section] ?? 3;

  bool feature(String name) => !disabledFeatures.contains(name);

  /// Replacement texts by dotted translation key.
  final Map<String, String> textsAr;
  final Map<String, String> textsEn;

  Duration get heartbeatEvery => Duration(seconds: heartbeatSeconds);
  Duration get captureCheckEvery => Duration(seconds: captureCheckSeconds);
  Duration get appScanEvery => Duration(seconds: appScanSeconds);
  Duration get watermarkMoveEvery => Duration(seconds: watermarkMoveSeconds);

  /// The owner's maintenance message for [languageCode], or null when none
  /// was written (the app then shows its own text).
  String? maintenanceMessage(String languageCode) =>
      languageCode == 'ar' ? maintenanceMessageAr : maintenanceMessageEn;

  Map<String, String> textsFor(String languageCode) =>
      languageCode == 'ar' ? textsAr : textsEn;

  /// Reads the `data` of `GET /v1/app-config`. Null when it is not an object
  /// or its `version` is newer than this app understands; otherwise every
  /// field that is missing, of the wrong type or out of range is its default.
  static AppConfig? tryParse(Object? data) {
    if (data is! Map) return null;
    final version = data['version'];
    if (version != null) {
      final number = _number(version);
      if (number == null || number > supportedVersion) return null;
    }

    final maintenance = _map(data['maintenance']);
    final player = _map(data['player']);
    final protection = _map(data['protection']);
    final auth = _map(data['auth']);
    final home = _map(data['home']);
    final texts = _map(data['texts']);
    final limits = _map(data['limits']);
    final course = _map(data['course']);
    final features = _map(data['features']);
    final contact = _map(data['contact']);

    return AppConfig(
      maintenanceEnabled: _bool(maintenance['enabled']),
      maintenanceMessageAr: _message(maintenance['message_ar']),
      maintenanceMessageEn: _message(maintenance['message_en']),
      heartbeatSeconds: _int(
        player['heartbeat_seconds'],
        defaultHeartbeatSeconds,
        5,
        60,
      ),
      speeds: _numbers(
        player['speeds'],
        0.25,
        2,
      ).map((n) => n.toDouble()).toList().orDefault(defaultSpeeds),
      sleepTimerMinutes: _numbers(
        player['sleep_timer_minutes'],
        0,
        720,
      ).map((n) => n.round()).toSet().toList().orDefault(
        defaultSleepTimerMinutes,
      ),
      resumeMinSeconds: _int(
        player['resume_min_seconds'],
        defaultResumeMinSeconds,
        5,
        300,
      ),
      captureCheckSeconds: _int(
        protection['capture_check_seconds'],
        defaultCaptureCheckSeconds,
        1,
        30,
      ),
      appScanSeconds: _int(
        protection['app_scan_seconds'],
        defaultAppScanSeconds,
        2,
        60,
      ),
      watermarkMoveSeconds: _int(
        protection['watermark_move_seconds'],
        defaultWatermarkMoveSeconds,
        3,
        120,
      ),
      otpResendSeconds: _int(
        auth['otp_resend_seconds'],
        defaultOtpResendSeconds,
        20,
        600,
      ),
      homeSections: _sections(home['sections']),
      limits: Map.unmodifiable({
        for (final entry in defaultLimits.entries)
          entry.key: _int(
            limits[entry.key],
            entry.value,
            limitRanges[entry.key]![0],
            limitRanges[entry.key]![1],
          ),
      }),
      courseTabs: _names(course['tabs'], defaultCourseTabs),
      disabledFeatures: Set.unmodifiable({
        for (final name in knownFeatures)
          if (features.containsKey(name) && !_bool(features[name])) name,
      }),
      contactLinks: Map.unmodifiable({
        for (final name in contactNames)
          name: ?_link(contact[name]),
      }),
      textsAr: _texts(texts['ar']),
      textsEn: _texts(texts['en']),
    );
  }

  static Map _map(Object? value) => value is Map ? value : const {};

  static num? _number(Object? value) {
    if (value is num) return value.isFinite ? value : null;
    if (value is String) {
      final parsed = num.tryParse(value.trim());
      return parsed != null && parsed.isFinite ? parsed : null;
    }
    return null;
  }

  static bool _bool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value == 1;
    if (value is String) {
      final text = value.trim().toLowerCase();
      return text == 'true' || text == '1' || text == 'on' || text == 'yes';
    }
    return false;
  }

  static int _int(Object? value, int fallback, int min, int max) {
    final number = _number(value);
    if (number == null) return fallback;
    return number.toInt().clamp(min, max);
  }

  /// The numbers of a list that are inside [min]–[max], without repeats, in
  /// the order given. Empty when [value] is not a list.
  static List<num> _numbers(Object? value, num min, num max) {
    if (value is! List) return const [];
    final kept = <num>[];
    for (final item in value) {
      // A list item must be a real number: "1.5" in a list is a mistake.
      if (item is! num || !item.isFinite) continue;
      if (item < min || item > max) continue;
      if (!kept.contains(item)) kept.add(item);
    }
    return kept;
  }

  static List<String> _sections(Object? value) {
    if (value is! List) return defaultHomeSections;
    final kept = <String>[];
    for (final item in value) {
      if (item is String &&
          knownHomeSections.contains(item) &&
          !kept.contains(item)) {
        kept.add(item);
      }
    }
    return kept.isEmpty ? defaultHomeSections : List.unmodifiable(kept);
  }

  static List<String> _names(Object? value, List<String> known) {
    if (value is! List) return known;
    final kept = <String>[];
    for (final item in value) {
      if (item is String && known.contains(item) && !kept.contains(item)) {
        kept.add(item);
      }
    }
    return kept.isEmpty ? known : List.unmodifiable(kept);
  }

  static String? _link(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    final uri = Uri.tryParse(text);
    if (text.isEmpty || text.length > 500 || uri == null) return null;
    return uri.scheme == 'https' || uri.scheme == 'http' ? text : null;
  }

  static Map<String, String> _texts(Object? value) {
    if (value is! Map) return const {};
    final kept = <String, String>{};
    value.forEach((key, text) {
      if (key is String &&
          key.isNotEmpty &&
          text is String &&
          text.trim().isNotEmpty &&
          text.length <= 2000) {
        kept[key] = text;
      }
    });
    return Map.unmodifiable(kept);
  }

  static String? _message(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    if (text.isEmpty) return null;
    return text.length > 500 ? text.substring(0, 500) : text;
  }
}

extension<T> on List<T> {
  List<T> orDefault(List<T> fallback) =>
      isEmpty ? fallback : List.unmodifiable(this);
}

/// Fetches [AppConfig] from the server and keeps the last good answer on the
/// device.
///
/// Nothing waits for the network: [initialize] only reads the copy saved on
/// the device, and until a first answer arrives [config] is [AppConfig.defaults].
/// Any failure — offline, a 404 from a server that does not have the endpoint
/// yet, a malformed body, a newer `version` — leaves [config] as it was.
class AppConfigService extends ChangeNotifier {
  AppConfigService._({
    http.Client? client,
    DateTime Function()? now,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client,
       _now = now ?? DateTime.now;

  static final AppConfigService _instance = AppConfigService._();
  factory AppConfigService() => _instance;

  /// A separate instance with its own HTTP client and clock.
  @visibleForTesting
  AppConfigService.forTest({
    http.Client? client,
    DateTime Function()? now,
    Duration timeout = const Duration(seconds: 10),
  }) : this._(client: client, now: now, timeout: timeout);

  static const String cacheKey = 'app_config_data';

  /// The config is read again when it is older than this.
  static const Duration maxAge = Duration(hours: 1);

  /// Returning to the foreground does not ask again sooner than this.
  static const Duration minResumeGap = Duration(minutes: 1);

  final http.Client? _client;
  final DateTime Function() _now;
  final Duration timeout;

  AppConfig _config = AppConfig.defaults;
  bool? _liveMaintenance;
  DateTime? _lastAttempt;
  Future<bool>? _inFlight;
  Timer? _timer;

  /// The current values: the last good answer, else the saved one, else the
  /// defaults.
  AppConfig get config => _config;

  /// Whether the server said, in an answer received since the app started,
  /// that it is under maintenance. A value saved on the device from an
  /// earlier run never blocks the app: like the forced update, a student who
  /// is offline at start gets in.
  bool get maintenanceActive => _liveMaintenance ?? false;

  /// Loads the answer saved on the device. No network.
  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cacheKey);
      if (raw == null || raw.isEmpty) return;
      final parsed = AppConfig.tryParse(jsonDecode(raw));
      if (parsed != null) _config = parsed;
    } catch (error) {
      debugPrint('App config cache ignored: $error');
    }
  }

  /// Asks the server now. True when a usable answer replaced [config].
  /// Calls made while one is running share its answer.
  Future<bool> refresh() {
    return _inFlight ??= _fetch().whenComplete(() => _inFlight = null);
  }

  /// [refresh] when the last attempt is older than [olderThan].
  Future<void> refreshIfStale({Duration olderThan = maxAge}) async {
    final last = _lastAttempt;
    if (last != null && _now().difference(last) < olderThan) return;
    await refresh();
  }

  /// Fetches now without blocking the caller, then again every [maxAge]
  /// while the app runs.
  void start() {
    unawaited(refresh());
    _timer?.cancel();
    _timer = Timer.periodic(maxAge, (_) => unawaited(refreshIfStale()));
  }

  /// The app came back to the foreground.
  void onResumed() => unawaited(refreshIfStale(olderThan: minResumeGap));

  Future<bool> _fetch() async {
    _lastAttempt = _now();
    try {
      final uri = Uri.parse('${ApiConstants.baseUrl}${ApiConstants.appConfig}');
      final headers = {'Accept': 'application/json'};
      final client = _client;
      final response =
          await (client == null
                  ? http.get(uri, headers: headers)
                  : client.get(uri, headers: headers))
              .timeout(timeout);
      if (response.statusCode != 200) return false;

      final body = jsonDecode(response.body);
      final data = body is Map ? body['data'] : null;
      if (data is Map) ServerClock.sync(data['server_time']);
      final parsed = AppConfig.tryParse(data);
      if (parsed == null) return false;

      _config = parsed;
      _liveMaintenance = parsed.maintenanceEnabled;
      notifyListeners();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(cacheKey, jsonEncode(data));
      } catch (error) {
        debugPrint('App config not saved: $error');
      }
      return true;
    } catch (error) {
      debugPrint('App config fetch skipped: $error');
      return false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
