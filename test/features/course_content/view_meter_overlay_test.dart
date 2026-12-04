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
  }) async {
    final playback = _FakePlayback();
    final session = ServerWatchSession(
      loadState: () async => const WatchApiResponse(
        statusCode: 200,
        data: {
          'tracked': true,
          'percent': 50,
          'threshold_seconds': 600,
          'views': {'count': 1, 'limit': 3, 'remaining': 2},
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
