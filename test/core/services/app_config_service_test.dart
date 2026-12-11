import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnoo/core/network/api_constants.dart';
import 'package:learnoo/core/services/app_config_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The backend's answer with nothing changed by the owner
/// (AppConfigController defaults).
Map<String, dynamic> backendDefaults() => {
  'version': 1,
  'maintenance': {'enabled': false, 'message_ar': null, 'message_en': null},
  'player': {
    'heartbeat_seconds': 15,
    'speeds': [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2],
    'sleep_timer_minutes': [0, 5, 10, 15, 30, 45, 60],
    'resume_min_seconds': 15,
  },
  'protection': {
    'capture_check_seconds': 3,
    'app_scan_seconds': 5,
    'watermark_move_seconds': 10,
  },
  'auth': {'otp_resend_seconds': 81},
  'home': {
    'sections': [
      'live_classes',
      'continue_watching',
      'subjects',
      'notes',
      'libraries',
      'latest_posts',
      'latest_exams',
    ],
  },
  'texts': {'ar': {}, 'en': {}},
};

http.Response answer(Object? data, [int status = 200]) => http.Response(
  jsonEncode({'data': data}),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('AppConfig.tryParse', () {
    test('the compiled defaults are the values the app had hard-coded', () {
      const d = AppConfig.defaults;
      expect(d.maintenanceEnabled, isFalse);
      expect(d.heartbeatSeconds, 15);
      expect(d.speeds, [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]);
      expect(d.sleepTimerMinutes, [0, 5, 10, 15, 30, 45, 60]);
      expect(d.resumeMinSeconds, 15);
      expect(d.captureCheckSeconds, 3);
      expect(d.appScanSeconds, 5);
      expect(d.watermarkMoveSeconds, 10);
      expect(d.otpResendSeconds, 81);
      expect(d.homeSections.toSet(), AppConfig.knownHomeSections);
      expect(d.textsAr, isEmpty);
      expect(d.textsEn, isEmpty);
    });

    test('the backend defaults give the same values (home order aside)', () {
      final c = AppConfig.tryParse(backendDefaults())!;
      const d = AppConfig.defaults;
      expect(c.heartbeatSeconds, d.heartbeatSeconds);
      expect(c.speeds, d.speeds);
      expect(c.sleepTimerMinutes, d.sleepTimerMinutes);
      expect(c.resumeMinSeconds, d.resumeMinSeconds);
      expect(c.captureCheckSeconds, d.captureCheckSeconds);
      expect(c.appScanSeconds, d.appScanSeconds);
      expect(c.watermarkMoveSeconds, d.watermarkMoveSeconds);
      expect(c.otpResendSeconds, d.otpResendSeconds);
      expect(c.homeSections.first, 'live_classes');
      expect(c.maintenanceEnabled, isFalse);
    });

    test('empty text maps may arrive as a JSON list', () {
      final data = backendDefaults()..['texts'] = {'ar': [], 'en': []};
      final c = AppConfig.tryParse(data)!;
      expect(c.textsAr, isEmpty);
      expect(c.textsEn, isEmpty);
    });

    test('not an object, or a newer version: no config', () {
      expect(AppConfig.tryParse(null), isNull);
      expect(AppConfig.tryParse('x'), isNull);
      expect(AppConfig.tryParse([1]), isNull);
      expect(AppConfig.tryParse(backendDefaults()..['version'] = 2), isNull);
      expect(
        AppConfig.tryParse(backendDefaults()..['version'] = 'new'),
        isNull,
      );
    });

    test('an empty object is the defaults', () {
      final c = AppConfig.tryParse(<String, dynamic>{})!;
      expect(c.heartbeatSeconds, 15);
      expect(c.speeds, AppConfig.defaultSpeeds);
      expect(c.homeSections, AppConfig.defaultHomeSections);
    });

    test('numbers are clamped to the backend ranges', () {
      final c = AppConfig.tryParse({
        'player': {'heartbeat_seconds': 1, 'resume_min_seconds': 100000},
        'protection': {
          'capture_check_seconds': 0,
          'app_scan_seconds': '900',
          'watermark_move_seconds': -4,
        },
        'auth': {'otp_resend_seconds': 3},
      })!;
      expect(c.heartbeatSeconds, 5);
      expect(c.resumeMinSeconds, 300);
      expect(c.captureCheckSeconds, 1);
      expect(c.appScanSeconds, 60);
      expect(c.watermarkMoveSeconds, 3);
      expect(c.otpResendSeconds, 20);
    });

    test('wrong types fall back to the default of that value only', () {
      final c = AppConfig.tryParse({
        'maintenance': 'yes',
        'player': {
          'heartbeat_seconds': 'fast',
          'speeds': [1, 1.5, 9, 'fast', 1.5, 0],
          'sleep_timer_minutes': 'none',
          'resume_min_seconds': 30,
        },
        'protection': [],
        'auth': null,
        'home': {'sections': 'subjects'},
        'texts': 'nope',
      })!;
      expect(c.maintenanceEnabled, isFalse);
      expect(c.heartbeatSeconds, 15);
      expect(c.speeds, [1.0, 1.5]);
      expect(c.sleepTimerMinutes, AppConfig.defaultSleepTimerMinutes);
      expect(c.resumeMinSeconds, 30);
      expect(c.captureCheckSeconds, 3);
      expect(c.otpResendSeconds, 81);
      expect(c.homeSections, AppConfig.defaultHomeSections);
      expect(c.textsAr, isEmpty);
    });

    test('a list with nothing usable is the default list', () {
      final c = AppConfig.tryParse({
        'player': {
          'speeds': [9, 'x'],
          'sleep_timer_minutes': [-1, 5000],
        },
      })!;
      expect(c.speeds, AppConfig.defaultSpeeds);
      expect(c.sleepTimerMinutes, AppConfig.defaultSleepTimerMinutes);
    });

    test('home sections: order kept, unknown and repeated names dropped', () {
      final c = AppConfig.tryParse({
        'home': {
          'sections': [
            'subjects',
            'banners',
            'continue_watching',
            'subjects',
            7,
          ],
        },
      })!;
      expect(c.homeSections, ['subjects', 'continue_watching']);
      final none = AppConfig.tryParse({
        'home': {
          'sections': ['banners'],
        },
      })!;
      expect(none.homeSections, AppConfig.defaultHomeSections);
    });

    test('maintenance message by language; texts keep only real texts', () {
      final c = AppConfig.tryParse({
        'maintenance': {
          'enabled': true,
          'message_ar': '  صيانة لمدة ساعة ',
          'message_en': '   ',
        },
        'texts': {
          'ar': {'course.watch': 'شاهد الدرس', 'bad': 5, 'empty': ' '},
          'en': {'course.watch': 'Watch', 'long': 'x' * 2001},
        },
      })!;
      expect(c.maintenanceEnabled, isTrue);
      expect(c.maintenanceMessage('ar'), 'صيانة لمدة ساعة');
      expect(c.maintenanceMessage('en'), isNull);
      expect(c.textsFor('ar'), {'course.watch': 'شاهد الدرس'});
      expect(c.textsFor('en'), {'course.watch': 'Watch'});
    });
  });

  group('AppConfigService', () {
    test('asks the public endpoint, applies and saves the answer', () async {
      late http.Request seen;
      final service = AppConfigService.forTest(
        client: MockClient((request) async {
          seen = request;
          final data = backendDefaults();
          (data['player'] as Map)['heartbeat_seconds'] = 30;
          return answer(data);
        }),
      );
      var notified = 0;
      service.addListener(() => notified++);

      expect(service.config.heartbeatSeconds, 15);
      expect(await service.refresh(), isTrue);
      expect(service.config.heartbeatSeconds, 30);
      expect(notified, 1);
      expect(seen.url.toString(), '${ApiConstants.baseUrl}/v1/app-config');
      expect(seen.headers.containsKey('Authorization'), isFalse);

      // A new start with no network reads the saved answer.
      final next = AppConfigService.forTest(
        client: MockClient((_) async => throw Exception('offline')),
      );
      await next.initialize();
      expect(next.config.heartbeatSeconds, 30);
      expect(await next.refresh(), isFalse);
      expect(next.config.heartbeatSeconds, 30);
    });

    test(
      '404, an error, a broken body or a newer version: nothing changes',
      () async {
        final responses = <Future<http.Response> Function()>[
          () async => http.Response('Not Found', 404),
          () async => http.Response('{"message":"Server Error"}', 500),
          () async => http.Response('<html>', 200),
          () async => http.Response('{"data": 5}', 200),
          () async => answer(backendDefaults()..['version'] = 2),
          () async => throw Exception('no network'),
        ];
        for (final respond in responses) {
          final service = AppConfigService.forTest(
            client: MockClient((_) => respond()),
          );
          await service.initialize();
          expect(await service.refresh(), isFalse);
          expect(service.config.heartbeatSeconds, 15);
          expect(service.config.homeSections, AppConfig.defaultHomeSections);
          expect(service.maintenanceActive, isFalse);
        }
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(AppConfigService.cacheKey), isNull);
      },
    );

    test('a failed answer keeps the last good one', () async {
      var fail = false;
      final service = AppConfigService.forTest(
        client: MockClient((_) async {
          if (fail) return http.Response('Not Found', 404);
          final data = backendDefaults();
          (data['auth'] as Map)['otp_resend_seconds'] = 120;
          return answer(data);
        }),
      );
      await service.refresh();
      fail = true;
      expect(await service.refresh(), isFalse);
      expect(service.config.otpResendSeconds, 120);
    });

    test('a broken saved copy is ignored', () async {
      SharedPreferences.setMockInitialValues({
        AppConfigService.cacheKey: '{not json',
      });
      final service = AppConfigService.forTest(
        client: MockClient((_) async => http.Response('', 404)),
      );
      await service.initialize();
      expect(service.config.heartbeatSeconds, 15);
    });

    test('a saved maintenance flag does not block; a live one does', () async {
      final data = backendDefaults();
      (data['maintenance'] as Map)['enabled'] = true;
      SharedPreferences.setMockInitialValues({
        AppConfigService.cacheKey: jsonEncode(data),
      });
      var reachable = false;
      final service = AppConfigService.forTest(
        client: MockClient((_) async {
          if (!reachable) throw Exception('offline');
          return answer(data);
        }),
      );
      await service.initialize();
      expect(service.config.maintenanceEnabled, isTrue);
      expect(service.maintenanceActive, isFalse);
      await service.refresh();
      expect(service.maintenanceActive, isFalse);

      reachable = true;
      await service.refresh();
      expect(service.maintenanceActive, isTrue);
    });

    test('refreshed at most once per hour unless asked', () async {
      var calls = 0;
      var now = DateTime(2026, 1, 1, 10);
      final service = AppConfigService.forTest(
        now: () => now,
        client: MockClient((_) async {
          calls++;
          return answer(backendDefaults());
        }),
      );
      await service.refreshIfStale();
      await service.refreshIfStale();
      expect(calls, 1);

      now = now.add(const Duration(minutes: 59));
      await service.refreshIfStale();
      expect(calls, 1);

      now = now.add(const Duration(minutes: 2));
      await service.refreshIfStale();
      expect(calls, 2);

      // Calls made together share one request.
      await Future.wait([service.refresh(), service.refresh()]);
      expect(calls, 3);
    });
  });

  group('limits, course tabs, features and contact links', () {
    test('missing values are the defaults', () {
      final config = AppConfig.tryParse({'version': 1})!;
      expect(config.limit('continue_watching'), 10);
      expect(config.limit('libraries'), 5);
      expect(config.courseTabs, AppConfig.defaultCourseTabs);
      expect(config.feature('lesson_tabs'), isTrue);
      expect(config.contactLinks, isEmpty);
    });

    test('values are read, clamped and checked', () {
      final config = AppConfig.tryParse({
        'limits': {'continue_watching': 99, 'libraries': 'x', 'latest_exams': 4},
        'course': {
          'tabs': ['live', 'nope', 'lectures', 'live'],
        },
        'features': {'lesson_tabs': false, 'social_links': true, 'unknown': false},
        'contact': {
          'whatsapp': 'https://wa.me/20100',
          'telegram': 'javascript:alert(1)',
          'website': '',
        },
      })!;
      expect(config.limit('continue_watching'), 30);
      expect(config.limit('libraries'), 5);
      expect(config.limit('latest_exams'), 4);
      expect(config.courseTabs, ['live', 'lectures']);
      expect(config.feature('lesson_tabs'), isFalse);
      expect(config.feature('social_links'), isTrue);
      expect(config.contactLinks, {'whatsapp': 'https://wa.me/20100'});
    });
  });
}
