import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/core/services/server_watch_session.dart';
import 'package:learnoo/features/course_content/presentation/widgets/view_meter_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePlayback implements WatchPlayback {
  @override
  Duration position = Duration.zero;
  @override
  Duration duration = const Duration(minutes: 20);
  @override
  bool isPlaying = true;
  final List<String> calls = [];

  @override
  Future<void> pause() async {
    isPlaying = false;
    calls.add('pause');
  }

  @override
  Future<void> play() async {
    isPlaying = true;
    calls.add('play');
  }

  @override
  Future<void> seekTo(Duration to) async {
    position = to;
    calls.add('seek:${to.inSeconds}');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const texts = {
    'ar': (
      viewsLeft: 'المشاهدات المتبقية: 2 من 3',
      title: 'وصلت لنقطة احتساب المشاهدة',
      continueLabel: 'كمّل (تتحسب مشاهدة)',
      startOver: 'ابدأ من الأول',
    ),
    'en': (
      viewsLeft: 'Views left: 2 of 3',
      title: 'You reached the point where the view counts',
      continueLabel: 'Continue (counts a view)',
      startOver: 'Start over',
    ),
  };

  // The inline player at phone width, a small phone, and fullscreen.
  const sizes = {
    'inline portrait': Size(393, 220),
    'small inline': Size(320, 180),
    'fullscreen landscape': Size(852, 393),
  };

  Future<(ServerWatchSession, _FakePlayback)> pump(
    WidgetTester tester, {
    required String language,
    required Size size,
    int resumeSeconds = 0,
  }) async {
    final playback = _FakePlayback();
    final session = ServerWatchSession(
      loadState: () async => WatchApiResponse(
        statusCode: 200,
        data: {
          'tracked': true,
          'percent': 50,
          'threshold_seconds': 600,
          'views': const {'count': 1, 'limit': 3, 'remaining': 2},
          'resume_seconds': resumeSeconds,
        },
      ),
      sendHeartbeat: (_) async => const WatchApiResponse(
        statusCode: 200,
        data: {'tracked': true, 'counted': false},
      ),
      heartbeatEvery: const Duration(hours: 1),
      sampleEvery: const Duration(hours: 1),
    );
    await session.load();
    session.attach(playback);

    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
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
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox.fromSize(
                  size: size,
                  child: ColoredBox(
                    color: Colors.black,
                    child: ViewMeterOverlay(
                      session: session,
                      controlsVisible: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (session, playback);
  }

  for (final language in texts.keys) {
    final t = texts[language]!;
    for (final entry in sizes.entries) {
      testWidgets(
        '$language ${entry.key}: badges, then the choice at the point',
        (tester) async {
          final (session, playback) = await pump(
            tester,
            language: language,
            size: entry.value,
          );

          expect(find.text(t.viewsLeft), findsOneWidget);
          expect(find.byKey(ViewMeterOverlay.pointDialogKey), findsNothing);

          playback.position = const Duration(seconds: 600);
          session.sample();
          await tester.pumpAndSettle();

          expect(find.text(t.title), findsOneWidget);
          expect(find.text(t.continueLabel), findsOneWidget);
          expect(find.text(t.startOver), findsOneWidget);
          expect(tester.takeException(), isNull); // no overflow

          await tester.tap(find.byKey(ViewMeterOverlay.startOverKey));
          await tester.pumpAndSettle();
          expect(find.byKey(ViewMeterOverlay.pointDialogKey), findsNothing);
          expect(playback.calls, containsAllInOrder(['seek:0', 'play']));
          session.dispose();
        },
      );
    }
  }

  testWidgets('continue closes the choice and plays on', (tester) async {
    final (session, playback) = await pump(
      tester,
      language: 'ar',
      size: sizes['inline portrait']!,
    );
    playback.position = const Duration(seconds: 600);
    session.sample();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ViewMeterOverlay.continueKey));
    await tester.pumpAndSettle();
    expect(find.byKey(ViewMeterOverlay.pointDialogKey), findsNothing);
    expect(playback.calls.last, 'play');
    session.dispose();
  });

  group('continue where you stopped?', () {
    const resumeTexts = {
      'ar': (
        title: 'تكمّل من حيث وقفت؟',
        body: 'آخر مرة وقفت عند 5:00.',
        bodyPast: 'آخر مرة وقفت عند 11:40.',
        continueLabel: 'كمّل من هنا',
        continueCounts: 'كمّل من هنا (تتحسب مشاهدة)',
        startOver: 'ابدأ من الأول',
        warningStart: 'لو كمّلت من النقطة دي',
      ),
      'en': (
        title: 'Continue where you stopped?',
        body: 'Last time you stopped at 5:00.',
        bodyPast: 'Last time you stopped at 11:40.',
        continueLabel: 'Continue',
        continueCounts: 'Continue (counts a view)',
        startOver: 'Start over',
        warningStart: 'Continuing from here counts a view right away',
      ),
    };

    for (final language in resumeTexts.keys) {
      final t = resumeTexts[language]!;
      for (final entry in sizes.entries) {
        testWidgets(
          '$language ${entry.key}: before the point it only asks',
          (tester) async {
            final (session, playback) = await pump(
              tester,
              language: language,
              size: entry.value,
              resumeSeconds: 300,
            );
            expect(find.byKey(ViewMeterOverlay.resumeDialogKey), findsNothing);

            expect(session.offerResume(), isTrue);
            await tester.pumpAndSettle();

            expect(find.text(t.title), findsOneWidget);
            expect(find.text(t.body), findsOneWidget);
            expect(find.text(t.continueLabel), findsOneWidget);
            expect(find.text(t.startOver), findsOneWidget);
            expect(find.textContaining(t.warningStart), findsNothing);
            // Continuing costs nothing: it is the main button.
            expect(
              tester.widget(find.byKey(ViewMeterOverlay.resumeContinueKey)),
              isA<FilledButton>(),
            );
            expect(
              tester.widget(find.byKey(ViewMeterOverlay.resumeStartOverKey)),
              isA<OutlinedButton>(),
            );
            expect(playback.isPlaying, isFalse);
            expect(playback.position, Duration.zero);
            expect(tester.takeException(), isNull); // no overflow

            await tester.tap(find.byKey(ViewMeterOverlay.resumeContinueKey));
            await tester.pumpAndSettle();
            expect(find.byKey(ViewMeterOverlay.resumeDialogKey), findsNothing);
            expect(playback.calls, containsAllInOrder(['seek:300', 'play']));
            session.dispose();
          },
        );

        testWidgets(
          '$language ${entry.key}: past the point it warns and prefers start over',
          (tester) async {
            final (session, playback) = await pump(
              tester,
              language: language,
              size: entry.value,
              resumeSeconds: 700,
            );
            expect(session.offerResume(), isTrue);
            await tester.pumpAndSettle();

            expect(find.text(t.title), findsOneWidget);
            expect(find.text(t.bodyPast), findsOneWidget);
            expect(find.text(t.continueCounts), findsOneWidget);
            expect(find.textContaining(t.warningStart), findsOneWidget);
            // Continuing counts a view: start over is the main button.
            expect(
              tester.widget(find.byKey(ViewMeterOverlay.resumeStartOverKey)),
              isA<FilledButton>(),
            );
            expect(
              tester.widget(find.byKey(ViewMeterOverlay.resumeContinueKey)),
              isA<OutlinedButton>(),
            );
            expect(tester.takeException(), isNull); // no overflow

            await tester.tap(find.byKey(ViewMeterOverlay.resumeStartOverKey));
            await tester.pumpAndSettle();
            expect(find.byKey(ViewMeterOverlay.resumeDialogKey), findsNothing);
            expect(playback.calls, containsAllInOrder(['seek:0', 'play']));
            expect(session.atPoint, isFalse);
            session.dispose();
          },
        );
      }
    }

    testWidgets('continuing past the point does not ask a second time', (
      tester,
    ) async {
      final (session, playback) = await pump(
        tester,
        language: 'ar',
        size: sizes['inline portrait']!,
        resumeSeconds: 700,
      );
      session.offerResume();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ViewMeterOverlay.resumeContinueKey));
      await tester.pumpAndSettle();
      session.sample();
      await tester.pumpAndSettle();

      expect(playback.position, const Duration(seconds: 700));
      expect(find.byKey(ViewMeterOverlay.resumeDialogKey), findsNothing);
      expect(find.byKey(ViewMeterOverlay.pointDialogKey), findsNothing);
      session.dispose();
    });
  });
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
