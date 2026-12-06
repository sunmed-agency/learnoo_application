import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/home/domain/continue_watching_access.dart';
import 'package:learnoo/features/home/presentation/widgets/continue_watching_footer.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The home "continue watching" card follows the server's
/// `watch_access_state`, like `ContinueWatchingSection.tsx` on the website.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> chapter(
    Map<String, dynamic> attributes, {
    dynamic id = '31',
  }) =>
      {'id': id, 'attributes': attributes};

  group('ContinueWatchingAccess.of', () {
    test('an available lesson can be continued', () {
      final a = ContinueWatchingAccess.of(
        chapter({'watch_access_state': 'available', 'video_ready': true}),
      );
      expect(a.action, ContinueWatchingAction.resume);
      expect(a.messageKey, isNull);
      expect(a.chapterId, isNull);
    });

    test('a lesson that needs activation offers the activation', () {
      final a = ContinueWatchingAccess.of(
        chapter({'watch_access_state': 'activation_required'}),
      );
      expect(a.action, ContinueWatchingAction.activate);
      expect(a.messageKey, ContinueWatchingAccess.activationRequiredKey);
      expect(a.chapterId, 31);
    });

    test('a lesson with no views left offers the activation', () {
      final a = ContinueWatchingAccess.of(
        chapter({'watch_access_state': 'view_limit_reached'}, id: 31),
      );
      expect(a.action, ContinueWatchingAction.activate);
      expect(a.messageKey, ContinueWatchingAccess.viewLimitReachedKey);
      expect(a.chapterId, 31);
    });

    test('not published, outside schedule or not ready: message, no button',
        () {
      for (final state in [
        'not_published',
        'outside_schedule',
        'video_not_ready',
        'authentication_required',
        'something_new',
      ]) {
        final a = ContinueWatchingAccess.of(
          chapter({'watch_access_state': state}),
        );
        expect(a.action, ContinueWatchingAction.unavailable, reason: state);
        expect(
          a.messageKey,
          ContinueWatchingAccess.notAvailableKey,
          reason: state,
        );
        expect(a.chapterId, isNull, reason: state);
      }
    });

    test('available but the video is explicitly not ready is not openable',
        () {
      for (final notReady in [false, 0, '0', 'false']) {
        final a = ContinueWatchingAccess.of(
          chapter({'watch_access_state': 'available', 'video_ready': notReady}),
        );
        expect(a.action, ContinueWatchingAction.unavailable);
      }
      // A missing or unreadable flag does not close an available lesson.
      for (final unknown in [null, '', 'soon']) {
        final a = ContinueWatchingAccess.of(
          chapter({'watch_access_state': 'available', 'video_ready': unknown}),
        );
        expect(a.action, ContinueWatchingAction.resume);
      }
    });

    test('a payload without the state keeps the lesson openable', () {
      for (final value in <dynamic>[
        chapter({}),
        chapter({'watch_access_state': null}),
        chapter({'watch_access_state': '  '}),
        <String, dynamic>{},
        null,
        'x',
        42,
      ]) {
        expect(
          ContinueWatchingAccess.of(value).action,
          ContinueWatchingAction.resume,
          reason: '$value',
        );
      }
    });

    test('a closed lesson without a usable id shows the reason only', () {
      for (final id in [null, '', 'abc', 0, -3]) {
        final a = ContinueWatchingAccess.of(
          chapter({'watch_access_state': 'activation_required'}, id: id),
        );
        expect(a.action, ContinueWatchingAction.unavailable, reason: '$id');
        expect(a.messageKey, ContinueWatchingAccess.activationRequiredKey);
        expect(a.chapterId, isNull);
      }
    });
  });

  const texts = {
    'en': (
      resume: 'Continue',
      activation: 'Activation is required for this lesson.',
      views: "You have reached this lesson's view limit.",
      activate: 'Activate lesson',
      unavailable: 'This lesson is not available yet.',
    ),
    'ar': (
      resume: 'متابعة',
      activation: 'تحتاج هذه المحاضرة إلى التفعيل.',
      views: 'لقد وصلت إلى الحد الأقصى لمشاهدات هذه المحاضرة.',
      activate: 'تفعيل الدرس',
      unavailable: 'هذا الدرس غير متاح بعد.',
    ),
  };

  for (final language in texts.keys) {
    final t = texts[language]!;

    Future<List<String>> pump(WidgetTester tester, String? state) async {
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      final taps = <String>[];
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en'), Locale('ar')],
          startLocale: Locale(language),
          saveLocale: false,
          path: 'assets/translations',
          assetLoader: const _TestTranslations(),
          child: Builder(
            builder: (context) => MaterialApp(
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              home: Scaffold(
                body: Column(
                  children: [
                    ContinueWatchingFooter(
                      access: ContinueWatchingAccess.of(
                        chapter({'watch_access_state': state}),
                      ),
                      onContinue: () => taps.add('continue'),
                      onActivate: () => taps.add('activate'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return taps;
    }

    testWidgets('an available lesson shows Continue in $language', (
      tester,
    ) async {
      final taps = await pump(tester, 'available');
      expect(find.text(t.activate), findsNothing);
      await tester.tap(find.byType(ElevatedButton));
      expect(taps, ['continue']);
    });

    testWidgets('activation required: reason and activate button in $language',
        (tester) async {
      final taps = await pump(tester, 'activation_required');
      expect(find.text(t.activation), findsOneWidget);
      await tester.tap(find.text(t.activate));
      expect(taps, ['activate']);
    });

    testWidgets('views used up: reason and activate button in $language', (
      tester,
    ) async {
      final taps = await pump(tester, 'view_limit_reached');
      expect(find.text(t.views), findsOneWidget);
      await tester.tap(find.text(t.activate));
      expect(taps, ['activate']);
    });

    testWidgets('not published: plain message without a button in $language', (
      tester,
    ) async {
      final taps = await pump(tester, 'not_published');
      expect(find.text(t.unavailable), findsOneWidget);
      expect(find.byType(ElevatedButton), findsNothing);
      expect(find.text(t.activate), findsNothing);
      expect(taps, isEmpty);
    });
  }
}

class _TestTranslations extends AssetLoader {
  const _TestTranslations();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async {
    return jsonDecode(
          File('$path/${locale.languageCode}.json').readAsStringSync(),
        )
        as Map<String, dynamic>;
  }
}
