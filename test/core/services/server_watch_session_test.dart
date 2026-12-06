import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/core/services/server_watch_session.dart';

/// The app reports watching and the server counts the view, the same way the
/// website's `useChapterViewRecording.ts` does.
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

  /// Plays [seconds] of video, sampling once a second like the session does.
  void playFor(ServerWatchSession session, int seconds) {
    for (var i = 0; i < seconds; i++) {
      position += const Duration(seconds: 1);
      session.sample();
    }
  }
}

Map<String, dynamic> _state({
  bool tracked = true,
  int threshold = 600,
  int count = 1,
  int limit = 3,
}) => {
  'tracked': tracked,
  'percent': 50,
  'duration_seconds': 1200,
  'threshold_seconds': threshold,
  'views': {
    'count': count,
    'limit': limit,
    'remaining': limit > 0 ? limit - count : null,
  },
  'resume_seconds': 0,
};

void main() {
  late _FakePlayback playback;
  late List<Map<String, dynamic>> sent;
  late List<WatchApiResponse> replies;
  late List<String> denied;
  late List<List<int>> views;

  ServerWatchSession makeSession({WatchApiResponse? state}) {
    return ServerWatchSession(
      loadState: () async =>
          state ?? WatchApiResponse(statusCode: 200, data: _state()),
      sendHeartbeat: (body) async {
        sent.add(body);
        return replies.isEmpty
            ? const WatchApiResponse(
                statusCode: 200,
                data: {'tracked': true, 'counted': false},
              )
            : replies.removeAt(0);
      },
      onDenied: (state, _) => denied.add(state),
      onViews: (count, limit) => views.add([count, limit]),
      sessionId: 'test-session-1',
      // The test drives sampling and reporting itself.
      heartbeatEvery: const Duration(hours: 1),
      sampleEvery: const Duration(hours: 1),
    );
  }

  setUp(() {
    playback = _FakePlayback();
    sent = [];
    replies = [];
    denied = [];
    views = [];
  });

  test('loads the views left and the point from the server', () async {
    final session = makeSession();
    expect(await session.load(), isTrue);
    expect(session.ready, isTrue);
    expect(session.tracked, isTrue);
    expect(session.thresholdSeconds, 600);
    expect(session.remaining, 2);
    expect(session.limit, 3);
    expect(session.isLastView, isFalse);
  });

  test(
    'falls back when the server cannot be reached or lacks the endpoint',
    () async {
      expect(
        await makeSession(state: const WatchApiResponse()).load(),
        isFalse,
      );
      expect(
        await makeSession(
          state: const WatchApiResponse(statusCode: 404),
        ).load(),
        isFalse,
      );
    },
  );

  test(
    'reports seconds played, with this opening\'s id and the position',
    () async {
      final session = makeSession();
      await session.load();
      session.attach(playback);
      playback.playFor(session, 15);

      expect(await session.send(), isTrue);
      expect(sent.single['session_id'], 'test-session-1');
      expect(sent.single['watched'], 15);
      expect(sent.single['position'], 15);
      expect(sent.single['duration'], 1200);
    },
  );

  test('a seek is not watching: dragging forward credits nothing', () async {
    final session = makeSession();
    await session.load();
    session.attach(playback);
    playback.playFor(session, 5);
    playback.position = const Duration(minutes: 8); // drag the bar
    session.sample();
    playback.playFor(session, 3);

    await session.send();
    expect(sent.single['watched'], 8);
    expect(sent.single['position'], 483);
  });

  test('reaching the point stops the video and asks before counting', () async {
    final session = makeSession();
    await session.load();
    session.attach(playback);
    playback.position = const Duration(seconds: 598);
    session.sample();
    playback.playFor(session, 2);

    expect(session.atPoint, isTrue);
    expect(playback.calls, contains('pause'));

    // A report while waiting says the point is not reached yet.
    await session.send(force: true);
    expect(sent.single['position'], 599);
  });

  test('continue counts the view at once and plays on', () async {
    final session = makeSession();
    await session.load();
    session.attach(playback);
    playback.position = const Duration(seconds: 599);
    session.sample();
    playback.playFor(session, 1);
    expect(session.atPoint, isTrue);

    replies.add(
      const WatchApiResponse(
        statusCode: 200,
        data: {
          'tracked': true,
          'counted': true,
          'session_counted': true,
          'threshold_seconds': 600,
          'views': {'count': 2, 'limit': 3, 'remaining': 1},
        },
      ),
    );
    session.continueAndCount();
    await pumpEventQueue();

    expect(session.atPoint, isFalse);
    expect(playback.calls.last, 'play');
    expect(sent.single['position'], 600);
    expect(session.sessionCounted, isTrue);
    expect(session.countedAt, isNotNull);
    expect(session.remaining, 1);
    expect(session.isLastView, isTrue);
    expect(views, [
      [2, 3],
    ]);

    // This opening counted: it plays on to the end without asking again.
    playback.playFor(session, 30);
    expect(session.atPoint, isFalse);
  });

  test('start over goes back to the start without counting', () async {
    final session = makeSession();
    await session.load();
    session.attach(playback);
    playback.position = const Duration(seconds: 600);
    session.sample();
    expect(session.atPoint, isTrue);

    await session.startOver();
    expect(session.atPoint, isFalse);
    expect(playback.calls, containsAllInOrder(['seek:0', 'play']));
    expect(session.sessionCounted, isFalse);
    expect(views, isEmpty);
  });

  test('a refused opening stops playback and says why', () async {
    final session = makeSession();
    await session.load();
    session.attach(playback);
    playback.playFor(session, 15);

    replies.add(
      const WatchApiResponse(
        statusCode: 403,
        data: {
          'message':
              'You have reached the maximum number of views for this chapter.',
          'watch_access_state': 'view_limit_reached',
          'max_views': 3,
          'current_views': 3,
        },
      ),
    );
    await session.send();

    expect(session.stopped, isTrue);
    expect(playback.calls, contains('pause'));
    expect(denied, ['view_limit_reached']);
    // Nothing more is reported once refused.
    playback.playFor(session, 15);
    expect(await session.send(), isFalse);
  });

  test('no answer keeps the seconds for the next report', () async {
    final session = makeSession();
    await session.load();
    session.attach(playback);
    playback.playFor(session, 10);

    replies.add(const WatchApiResponse());
    expect(await session.send(), isFalse);
    playback.playFor(session, 5);
    await session.send();

    expect(sent.map((b) => b['watched']), [10, 15]);
  });

  test('pausing reports right away', () async {
    final session = makeSession();
    await session.load();
    session.attach(playback);
    playback.playFor(session, 7);
    playback.isPlaying = false;
    session.sample();
    await pumpEventQueue();

    expect(sent.single['watched'], 7);
  });

  test('staff watching is not tracked', () async {
    final session = makeSession(
      state: WatchApiResponse(statusCode: 200, data: _state(tracked: false)),
    );
    await session.load();
    session.attach(playback);
    playback.playFor(session, 700);

    expect(session.atPoint, isFalse);
    expect(await session.send(), isFalse);
    expect(sent, isEmpty);
  });

  test('credited steps: small forward moves only', () {
    int step(int? from, int to) => ServerWatchSession.creditedStepMs(
      from == null ? null : Duration(milliseconds: from),
      Duration(milliseconds: to),
    );
    expect(step(null, 1000), 0);
    expect(step(1000, 2000), 1000);
    expect(step(1000, 3000), 2000); // 2x speed
    expect(step(1000, 5000), 4000);
    expect(step(1000, 5001), 0); // a seek
    expect(step(5000, 1000), 0); // back
  });

  test('session ids are safe for the server', () {
    final id = ServerWatchSession.newSessionId();
    expect(RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(id), isTrue);
    expect(id, isNot(ServerWatchSession.newSessionId()));
  });

  test('a new opening with no view left must not play', () async {
    final session = makeSession(
      state: WatchApiResponse(
        statusCode: 200,
        data: _state(count: 3, limit: 3),
      ),
    );
    expect(await session.load(), isTrue);
    expect(session.viewsExhausted, isTrue);
  });

  test('views left, or no limit, keep the lesson open', () async {
    final some = makeSession(
      state: WatchApiResponse(
        statusCode: 200,
        data: _state(count: 2, limit: 3),
      ),
    );
    await some.load();
    expect(some.viewsExhausted, isFalse);

    final unlimited = makeSession(
      state: WatchApiResponse(
        statusCode: 200,
        data: _state(count: 9, limit: 0),
      ),
    );
    await unlimited.load();
    expect(unlimited.viewsExhausted, isFalse);
  });

  group('the server decides the lock (the website\'s viewsUsedUp)', () {
    Future<ServerWatchSession> loaded(Map<String, dynamic> data) async {
      final session = makeSession(
        state: WatchApiResponse(statusCode: 200, data: data),
      );
      expect(await session.load(), isTrue);
      return session;
    }

    test('view_limit_reached locks, whatever the numbers say', () async {
      final session = await loaded({
        ..._state(count: 1, limit: 3),
        'watch_access_state': 'view_limit_reached',
      });
      expect(session.accessState, 'view_limit_reached');
      expect(session.viewsExhausted, isTrue);
    });

    test('available with views left never locks', () async {
      final session = await loaded({
        ..._state(count: 2, limit: 3),
        'watch_access_state': 'available',
      });
      expect(session.accessState, 'available');
      expect(session.viewsExhausted, isFalse);
    });

    test('an older server without the state still locks by its count', () async {
      final session = await loaded(_state(count: 3, limit: 3));
      expect(session.accessState, isNull);
      expect(session.viewsExhausted, isTrue);
    });

    test('staff are never locked by views', () async {
      final session = await loaded({
        'tracked': false,
        'threshold_seconds': 600,
        'watch_access_state': 'view_limit_reached',
      });
      expect(session.viewsExhausted, isFalse);
    });

    test('the opening that used the last view plays on', () async {
      final session = await loaded(_state(count: 2, limit: 3));
      session.attach(playback);
      playback.position = const Duration(seconds: 600);
      session.sample();
      replies.add(
        const WatchApiResponse(
          statusCode: 200,
          data: {
            'tracked': true,
            'counted': true,
            'session_counted': true,
            'views': {'count': 3, 'limit': 3, 'remaining': 0},
          },
        ),
      );
      session.continueAndCount();
      await Future<void>.delayed(Duration.zero);

      expect(session.sessionCounted, isTrue);
      expect(session.remaining, 0);
      expect(session.viewsExhausted, isFalse);
      session.dispose();
    });
  });

  group('"continue where you stopped?" (the website\'s offerResume)', () {
    Future<ServerWatchSession> opened({
      required int resume,
      bool tracked = true,
      int threshold = 600,
    }) async {
      final session = makeSession(
        state: WatchApiResponse(
          statusCode: 200,
          data: {
            ..._state(tracked: tracked, threshold: threshold),
            'resume_seconds': resume,
          },
        ),
      );
      await session.load();
      session.attach(playback);
      return session;
    }

    test('worth asking: 15 s in, more than 15 s before the end, at the start', () {
      bool worth(int saved, {int duration = 1200, int current = 0}) =>
          ServerWatchSession.resumeWorthOffering(
            savedSeconds: saved,
            durationSeconds: duration,
            currentSeconds: current,
          );
      expect(worth(14), isFalse);
      expect(worth(15), isTrue);
      expect(worth(1184), isTrue);
      expect(worth(1185), isFalse, reason: 'within 15 s of the end');
      expect(worth(1200), isFalse);
      // The length is not known yet: only the start is checked.
      expect(worth(5000, duration: 0), isTrue);
      // The student already moved the player.
      expect(worth(300, current: 11), isFalse);
      expect(worth(300, current: 10), isTrue);
    });

    test('asks, and holds the video stopped at the start', () async {
      final session = await opened(resume: 300);
      playback.position = const Duration(seconds: 2);

      expect(session.offerResume(), isTrue);
      await Future<void>.delayed(Duration.zero);

      expect(session.resumeOffered, isTrue);
      expect(session.resumeCounts, isFalse);
      expect(playback.calls, ['pause', 'seek:0']);
      expect(playback.position, Duration.zero);

      // Something starts the player again: it is stopped, and nothing is
      // counted or asked at the point while the question is open.
      playback.isPlaying = true;
      session.sample();
      expect(playback.isPlaying, isFalse);
      expect(session.atPoint, isFalse);
      expect(sent, isEmpty, reason: 'second 0 must not overwrite the saved place');
      session.dispose();
    });

    test('continue goes to the saved place and plays', () async {
      final session = await opened(resume: 300);
      session.offerResume();
      await Future<void>.delayed(Duration.zero);
      playback.calls.clear();

      await session.answerResume(continueFromSaved: true);

      expect(session.resumeOffered, isFalse);
      expect(playback.calls, ['seek:300', 'play']);
      // The jump is not watching, and the point still asks later.
      session.sample();
      playback.playFor(session, 3);
      expect(await session.send(), isTrue);
      expect(sent.single['watched'], 3);
      expect(sent.single['agreed'], isFalse);
      session.dispose();
    });

    test('start over plays from the start and keeps the view', () async {
      final session = await opened(resume: 700);
      session.offerResume();
      await Future<void>.delayed(Duration.zero);
      playback.calls.clear();

      expect(session.resumeCounts, isTrue);
      await session.answerResume(continueFromSaved: false);

      expect(playback.calls, ['seek:0', 'play']);
      expect(sent, isEmpty);
      // Reaching the point later still asks.
      playback.position = const Duration(seconds: 600);
      session.sample();
      expect(session.atPoint, isTrue);
      session.dispose();
    });

    test('continuing past the point counts the view without a second question',
        () async {
      final session = await opened(resume: 700);
      session.offerResume();
      await Future<void>.delayed(Duration.zero);
      replies.add(
        const WatchApiResponse(
          statusCode: 200,
          data: {
            'tracked': true,
            'counted': true,
            'session_counted': true,
            'views': {'count': 2, 'limit': 3, 'remaining': 1},
          },
        ),
      );

      await session.answerResume(continueFromSaved: true);
      session.sample();
      await Future<void>.delayed(Duration.zero);

      expect(session.atPoint, isFalse, reason: 'already agreed in the dialog');
      expect(sent.single['agreed'], isTrue);
      expect(sent.single['position'], 700);
      expect(session.sessionCounted, isTrue);
      expect(views, [
        [2, 3],
      ]);
      session.dispose();
    });

    test('asked once per opening, and not for a place near the start or end',
        () async {
      final session = await opened(resume: 300);
      expect(session.offerResume(), isTrue);
      await session.answerResume(continueFromSaved: false);
      playback.position = Duration.zero;
      expect(session.offerResume(), isFalse);
      session.dispose();

      final early = await opened(resume: 10);
      expect(early.offerResume(), isFalse);
      early.dispose();

      final late = await opened(resume: 1190);
      expect(late.offerResume(), isFalse);
      late.dispose();
    });

    test('not asked once this opening counted a view, or at the point',
        () async {
      final session = await opened(resume: 300);
      playback.position = const Duration(seconds: 600);
      session.sample();
      expect(session.atPoint, isTrue);
      expect(session.offerResume(), isFalse);
      session.dispose();
    });

    test('staff (not tracked) are never asked', () async {
      final session = await opened(resume: 300, tracked: false);
      expect(session.offerResume(), isFalse);
      expect(session.resumeOffered, isFalse);
      expect(playback.calls, isEmpty);
    });
  });
}
