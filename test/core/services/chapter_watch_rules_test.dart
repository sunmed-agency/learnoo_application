import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnoo/core/local/models/pending_action.dart';
import 'package:learnoo/core/services/chapter_watch_rules.dart';
import 'package:learnoo/core/services/server_watch_session.dart';
import 'package:learnoo/core/session/current_student.dart';
import 'package:learnoo/core/sync/sync_processors.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Counting a view without the server (a downloaded lesson played offline,
/// or an opening whose watch state did not load) follows the server's rule:
/// its limit, its counting point, the question before a view is spent, and
/// a view that is never lost on the way to the server.
class _FakePlayback implements WatchPlayback {
  @override
  Duration position = Duration.zero;
  @override
  Duration duration = const Duration(minutes: 20);
  @override
  bool isPlaying = true;

  @override
  Future<void> pause() async => isPlaying = false;

  @override
  Future<void> play() async => isPlaying = true;

  @override
  Future<void> seekTo(Duration to) async => position = to;

  /// Plays [seconds] of video, sampling once a second like the session does.
  void playFor(ServerWatchSession session, int seconds) {
    for (var i = 0; i < seconds; i++) {
      position += const Duration(seconds: 1);
      session.sample();
    }
  }
}

PendingAction _action(
  String type, {
  int retryCount = 0,
  int? lastAttemptAt,
}) => PendingAction(
  id: 'a',
  type: type,
  payload: const {'chapter_id': 809, 'view_key': 'opening-1'},
  createdAt: 0,
  retryCount: retryCount,
  lastAttemptAt: lastAttemptAt,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // Signed in, the account id not known yet: works on data without an owner.
    CurrentStudent().debugSet();
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'token'});
  });

  group('where a view counts without the server', () {
    test('the point the server last named for the lesson comes first', () {
      expect(
        localThresholdSeconds(
          cachedThreshold: 432,
          viewByMinute: 10,
          durationSeconds: 1200,
        ),
        432,
      );
    });

    test('else the lesson minute, never past the end of the video', () {
      expect(localThresholdSeconds(viewByMinute: 10, durationSeconds: 1200), 600);
      expect(localThresholdSeconds(viewByMinute: 30, durationSeconds: 1200), 1200);
      // The length is not known yet: the minute as it is.
      expect(localThresholdSeconds(viewByMinute: 10), 600);
    });

    test('else the share of the video, rounded up like the server', () {
      expect(localThresholdSeconds(durationSeconds: 1200), 600);
      expect(localThresholdSeconds(durationSeconds: 1201), 601);
      expect(localThresholdSeconds(durationSeconds: 1000, percent: 75), 750);
      expect(localThresholdSeconds(durationSeconds: 1, percent: 1), 1);
    });

    test('nothing known: the first second, as on the server', () {
      expect(localThresholdSeconds(), 1);
      expect(localThresholdSeconds(cachedThreshold: 0), 1);
    });
  });

  group('the server rules kept on the device', () {
    final store = ChapterWatchRulesStore();

    test('nothing is kept for a lesson whose limit was never heard', () async {
      expect(await store.remember('809', count: 2), isNull);
      expect(await store.read('809'), isNull);
      // Not even by a view that reached the server.
      await store.addCountedView('809');
      expect(await store.read('809'), isNull);
    });

    test('a later answer replaces what it names and keeps the rest', () async {
      await store.remember(
        '809',
        count: 1,
        limit: 3,
        thresholdSeconds: 600,
        courseId: '12',
      );
      await store.remember('809', count: 2);
      expect(
        await store.read('809'),
        const ChapterWatchRules(
          count: 2,
          limit: 3,
          thresholdSeconds: 600,
          courseId: '12',
        ),
      );

      // The owner changed the limit; a point of 0 is "not known", not a
      // reason to forget the real one.
      await store.remember('809', limit: 5, thresholdSeconds: 0);
      final rules = await store.read('809');
      expect(rules!.limit, 5);
      expect(rules.thresholdSeconds, 600);
      expect(rules.count, 2);
    });

    test('a limit of 0 is unlimited and is kept as that', () async {
      await store.remember('809', count: 7, limit: 0);
      expect((await store.read('809'))!.limit, 0);
    });

    test('an activation code for the lesson starts its count again', () async {
      await store.remember('809', count: 3, limit: 3, courseId: '12');
      await store.resetCount('809');
      final rules = await store.read('809');
      expect(rules!.count, 0);
      expect(rules.limit, 3);
    });

    test('a course code resets its own lessons only', () async {
      await store.remember('809', count: 3, limit: 3, courseId: '12');
      await store.remember('810', count: 2, limit: 3, courseId: '12');
      await store.remember('900', count: 2, limit: 3, courseId: '13');
      await store.resetCountsForCourse('12');
      expect((await store.read('809'))!.count, 0);
      expect((await store.read('810'))!.count, 0);
      expect((await store.read('900'))!.count, 2);
    });

    test('the share of the video is the server one once it was seen', () async {
      expect(await store.percent(), ChapterWatchRulesStore.defaultPercent);
      await store.rememberPercent(70);
      expect(await store.percent(), 70);
      // Nonsense is not kept.
      await store.rememberPercent(0);
      await store.rememberPercent(140);
      expect(await store.percent(), 70);
    });

    test('a damaged record reads as nothing known', () async {
      SharedPreferences.setMockInitialValues({
        'chapter_watch_rules_809': 'not json',
      });
      expect(await store.read('809'), isNull);
    });
  });

  group('views used by a downloaded lesson', () {
    test('the server count plus the views still queued here', () {
      const rules = ChapterWatchRules(count: 1, limit: 3);
      expect(
        offlineViewState(
          rules: rules,
          queuedViews: 1,
          downloadedViews: 0,
          downloadedLimit: 5,
        ),
        (used: 2, limit: 3),
      );
    });

    test('a queued view that was delivered is still used', () {
      // Before: one view on the server, two counted offline and queued.
      const before = ChapterWatchRules(count: 1, limit: 3);
      final offline = offlineViewState(
        rules: before,
        queuedViews: 2,
        downloadedViews: 3,
        downloadedLimit: 3,
      );
      // After the queue delivered them the server count is 3 and nothing is
      // queued: the lesson is as used up as it was.
      const after = ChapterWatchRules(count: 3, limit: 3);
      final delivered = offlineViewState(
        rules: after,
        queuedViews: 0,
        downloadedViews: 3,
        downloadedLimit: 3,
      );
      expect(offline.used, 3);
      expect(delivered.used, 3);
    });

    test('the limit is the server one, not the one saved at download', () {
      // Downloaded when the limit was 5; the owner lowered it to 2.
      const rules = ChapterWatchRules(count: 2, limit: 2);
      final state = offlineViewState(
        rules: rules,
        queuedViews: 0,
        downloadedViews: 2,
        downloadedLimit: 5,
      );
      expect(state.limit, 2);
      expect(state.used >= state.limit, isTrue);
    });

    test('an unlimited lesson stays unlimited', () {
      const rules = ChapterWatchRules(count: 40, limit: 0);
      expect(
        offlineViewState(
          rules: rules,
          queuedViews: 9,
          downloadedViews: 0,
          downloadedLimit: 5,
        ).limit,
        0,
      );
    });

    test('an older download with nothing kept uses its own numbers', () {
      expect(
        offlineViewState(
          rules: null,
          queuedViews: 1,
          downloadedViews: 2,
          downloadedLimit: 3,
        ),
        (used: 2, limit: 3),
      );
      expect(
        offlineViewState(
          rules: null,
          queuedViews: 0,
          downloadedViews: 0,
          downloadedLimit: -1,
        ).limit,
        0,
      );
    });
  });

  group('counting on the device', () {
    late _FakePlayback playback;
    late int recorded;
    late List<String> denied;
    late List<int> counts;
    LocalViewResult answer = const LocalViewResult.counted();

    setUp(() {
      playback = _FakePlayback();
      recorded = 0;
      denied = [];
      counts = [];
      answer = const LocalViewResult.counted();
    });

    Future<ServerWatchSession> open({
      int count = 1,
      int limit = 3,
      int threshold = 600,
      bool enforceLimit = true,
    }) async {
      final backend = LocalWatchBackend(
        count: count,
        limit: limit,
        thresholdSeconds: threshold,
        enforceLimit: enforceLimit,
        recordView: () async {
          recorded++;
          return answer;
        },
      );
      final session = ServerWatchSession(
        loadState: backend.loadState,
        sendHeartbeat: backend.heartbeat,
        onViews: (count, _) => counts.add(count),
        onDenied: (state, _) => denied.add(state),
      );
      expect(await session.load(), isTrue);
      addTearDown(session.dispose);
      return session;
    }

    test('stops at the point and asks before the view is spent', () async {
      final session = await open();
      session.attach(playback);

      playback.playFor(session, 599);
      await pumpEventQueue();
      expect(session.atPoint, isFalse);
      expect(recorded, 0);

      playback.playFor(session, 1);
      await pumpEventQueue();
      expect(session.atPoint, isTrue);
      expect(playback.isPlaying, isFalse);
      // Nothing is counted while the question is open.
      expect(recorded, 0);

      session.continueAndCount();
      await pumpEventQueue();
      expect(recorded, 1);
      expect(session.sessionCounted, isTrue);
      expect(session.count, 2);
      expect(session.remaining, 1);
      expect(counts, [2]);
      expect(playback.isPlaying, isTrue);
    });

    test('one opening is one view, whatever happens to the player', () async {
      final session = await open();
      session.attach(playback);
      playback.position = const Duration(seconds: 700);
      session.sample();
      session.continueAndCount();
      await pumpEventQueue();
      expect(recorded, 1);

      // The player is rebuilt (a retry, another source) and the rest plays.
      session.detach();
      await pumpEventQueue();
      session.attach(playback);
      playback.playFor(session, 300);
      await playback.pause();
      session.sample();
      await pumpEventQueue();
      await session.send(force: true);

      expect(recorded, 1);
      expect(session.count, 2);
      expect(denied, isEmpty);
    });

    test('jumping past the point counts nothing without the answer', () async {
      final session = await open();
      session.attach(playback);
      playback.position = const Duration(seconds: 900);
      session.sample();
      await pumpEventQueue();
      expect(session.atPoint, isTrue);
      expect(recorded, 0);

      // Start over: back to the beginning, still nothing counted.
      await session.startOver();
      await pumpEventQueue();
      expect(playback.position, Duration.zero);
      expect(recorded, 0);
      expect(session.sessionCounted, isFalse);
    });

    test('watching before the point again and again is never a view', () async {
      final session = await open();
      session.attach(playback);
      for (var round = 0; round < 3; round++) {
        playback.position = Duration.zero;
        session.sample();
        playback.playFor(session, 500);
        await pumpEventQueue();
      }
      expect(recorded, 0);
      expect(session.atPoint, isFalse);
    });

    test('no view left: the opening is refused before it plays', () async {
      final session = await open(count: 3, limit: 3);
      expect(session.accessState, 'view_limit_reached');
      expect(session.viewsExhausted, isTrue);

      // And a report from it is refused, as the server refuses one.
      session.attach(playback);
      await session.send(force: true);
      expect(denied, ['view_limit_reached']);
      expect(playback.isPlaying, isFalse);
      expect(recorded, 0);
    });

    test('the last view plays to its end after it is spent', () async {
      final session = await open(count: 2, limit: 3);
      expect(session.viewsExhausted, isFalse);
      expect(session.isLastView, isTrue);
      session.attach(playback);
      playback.position = const Duration(seconds: 600);
      session.sample();
      session.continueAndCount();
      await pumpEventQueue();
      expect(session.count, 3);
      expect(session.remaining, 0);

      playback.playFor(session, 200);
      await playback.pause();
      session.sample();
      await pumpEventQueue();
      expect(denied, isEmpty);
      expect(session.viewsExhausted, isFalse);
    });

    test('airplane mode for ever never plays more than the limit', () async {
      // The server said: 1 of 3 used. Every opening after that is offline.
      const rules = ChapterWatchRules(count: 1, limit: 3);
      var queued = 0;
      var played = 0;
      for (var opening = 0; opening < 10; opening++) {
        final state = offlineViewState(
          rules: rules,
          queuedViews: queued,
          downloadedViews: 0,
          downloadedLimit: 3,
        );
        final session = await open(count: state.used, limit: state.limit);
        if (session.viewsExhausted) continue;
        final player = _FakePlayback();
        session.attach(player);
        player.position = const Duration(seconds: 600);
        session.sample();
        session.continueAndCount();
        await pumpEventQueue();
        if (session.sessionCounted) {
          queued++;
          played++;
        }
      }
      expect(played, 2);
      expect(queued, 2);
    });

    test('an unlimited lesson counts and never locks', () async {
      final session = await open(count: 12, limit: 0);
      expect(session.viewsExhausted, isFalse);
      expect(session.remaining, isNull);
      session.attach(playback);
      playback.position = const Duration(seconds: 600);
      session.sample();
      session.continueAndCount();
      await pumpEventQueue();
      expect(session.count, 13);
      expect(denied, isEmpty);
    });

    test('a view the server refused stops the lesson', () async {
      answer = const LocalViewResult.denied(state: 'view_limit_reached');
      final session = await open(enforceLimit: false);
      session.attach(playback);
      playback.position = const Duration(seconds: 600);
      session.sample();
      session.continueAndCount();
      await pumpEventQueue();
      expect(recorded, 1);
      expect(denied, ['view_limit_reached']);
      expect(session.stopped, isTrue);
      expect(playback.isPlaying, isFalse);
    });

    test('online the server is asked even when the count says none left', () async {
      // The server sent the lesson (a spent last view it still lets play):
      // this device does not refuse it, the server answers the view.
      answer = const LocalViewResult.counted(count: 3);
      final session = await open(count: 3, limit: 3, enforceLimit: false);
      expect(session.accessState, 'available');
      session.attach(playback);
      playback.position = const Duration(seconds: 600);
      session.sample();
      session.continueAndCount();
      await pumpEventQueue();
      expect(recorded, 1);
      expect(denied, isEmpty);
      // The server's own count, not this device's guess.
      expect(session.count, 3);
    });
  });

  group('a queued view reaching the server', () {
    final store = ChapterWatchRulesStore();

    Future<bool> deliver(http.Response response) => http.runWithClient(
      () => SyncProcessors.processChapterView(
        _action(PendingActionTypes.chapterView),
      ),
      () => MockClient((_) async => response),
    );

    test('recorded: the server count takes the view over', () async {
      await store.remember('809', count: 1, limit: 3);
      final done = await deliver(
        http.Response(
          jsonEncode({
            'data': {
              'attributes': {'current_user_views': 2, 'max_views': 3},
            },
          }),
          200,
        ),
      );
      expect(done, isTrue);
      expect((await store.read('809'))!.count, 2);
      // One queued view left the queue and one more is on the server: the
      // views used offline did not change.
      expect(
        offlineViewState(
          rules: await store.read('809'),
          queuedViews: 0,
          downloadedViews: 0,
          downloadedLimit: 3,
        ).used,
        2,
      );
    });

    test('recorded without a count: one more view', () async {
      await store.remember('809', count: 1, limit: 3);
      expect(await deliver(http.Response('{}', 201)), isTrue);
      expect((await store.read('809'))!.count, 2);
    });

    test('refused for the limit: dropped, and the limit is learned', () async {
      await store.remember('809', count: 1, limit: 3);
      final done = await deliver(
        http.Response(
          jsonEncode({
            'message': 'limit',
            'watch_access_state': 'view_limit_reached',
            'max_views': 3,
            'current_views': 3,
          }),
          403,
        ),
      );
      // Final: the view leaves the queue instead of waiting there for ever.
      expect(done, isTrue);
      final rules = await store.read('809');
      expect(rules!.count, 3);
      expect(rules.limit, 3);
    });

    test('the lesson is gone (404, 422): dropped, nothing changes', () async {
      await store.remember('809', count: 1, limit: 3);
      expect(await deliver(http.Response('{"message":"gone"}', 404)), isTrue);
      expect(await deliver(http.Response('{"message":"bad"}', 422)), isTrue);
      expect((await store.read('809'))!.count, 1);
    });

    test('the server failed or the session expired: kept for later', () async {
      await store.remember('809', count: 1, limit: 3);
      expect(await deliver(http.Response('oops', 500)), isFalse);
      expect(await deliver(http.Response('{}', 401)), isFalse);
      expect(await deliver(http.Response('{}', 429)), isFalse);
      expect((await store.read('809'))!.count, 1);

      await expectLater(
        http.runWithClient(
          () => SyncProcessors.processChapterView(
            _action(PendingActionTypes.chapterView),
          ),
          () => MockClient(
            (_) async => throw const SocketException('no network'),
          ),
        ),
        throwsException,
      );
      expect((await store.read('809'))!.count, 1);
    });
  });

  group('retrying what is queued', () {
    const now = 1000000000;

    test('a view is never given up on', () {
      for (final retries in [5, 6, 50, 5000]) {
        final view = _action(
          PendingActionTypes.chapterView,
          retryCount: retries,
          lastAttemptAt: now - 600000,
        );
        expect(view.hasGivenUp(), isFalse, reason: '$retries failures');
        expect(view.shouldRetry(nowMs: now), isTrue, reason: '$retries');
      }
    });

    test('other actions still stop after five failures', () {
      final comment = _action(
        PendingActionTypes.comment,
        retryCount: 5,
        lastAttemptAt: now - 600000,
      );
      expect(comment.hasGivenUp(), isTrue);
      expect(comment.shouldRetry(nowMs: now), isFalse);
      expect(
        _action(PendingActionTypes.comment, retryCount: 4).hasGivenUp(),
        isFalse,
      );
    });

    test('the wait doubles and stops growing at about 8.5 minutes', () {
      PendingAction view(int retries, int agoMs) => _action(
        PendingActionTypes.chapterView,
        retryCount: retries,
        lastAttemptAt: now - agoMs,
      );
      expect(view(1, 1999).shouldRetry(nowMs: now), isFalse);
      expect(view(1, 2000).shouldRetry(nowMs: now), isTrue);
      expect(view(9, 511999).shouldRetry(nowMs: now), isFalse);
      expect(view(9, 512000).shouldRetry(nowMs: now), isTrue);
      // Far past the cap: the shift must not overflow into "never".
      expect(view(70, 511999).shouldRetry(nowMs: now), isFalse);
      expect(view(70, 512000).shouldRetry(nowMs: now), isTrue);
    });

    test('a clock moved back does not hold a view', () {
      final view = _action(
        PendingActionTypes.chapterView,
        retryCount: 3,
        // The last attempt is "in the future": the date was changed.
        lastAttemptAt: now + 86400000,
      );
      expect(view.shouldRetry(nowMs: now), isTrue);
    });

    test('a first attempt goes at once', () {
      expect(
        _action(PendingActionTypes.chapterView).shouldRetry(nowMs: now),
        isTrue,
      );
    });
  });
}
