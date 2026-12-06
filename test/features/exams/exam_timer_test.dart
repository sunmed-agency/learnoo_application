import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/exams/domain/exam_timer.dart';
import 'package:learnoo/features/exams/models/quiz_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The exam countdown runs from the real start of the attempt, as on the
/// website (`TakeExamRun.tsx`), not from whenever the screen opened.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final t0 = DateTime.utc(2026, 12, 1, 10, 0, 0);
  DateTime at(int seconds) => t0.add(Duration(seconds: seconds));

  group('examRemainingSeconds', () {
    test('counts down from the start, not from now', () {
      expect(
        examRemainingSeconds(startedAt: t0, durationMinutes: 30, now: t0),
        1800,
      );
      expect(
        examRemainingSeconds(startedAt: t0, durationMinutes: 30, now: at(600)),
        1200,
      );
    });

    test('rounds a started second up, like the website', () {
      final now = t0.add(const Duration(milliseconds: 500));
      expect(
        examRemainingSeconds(startedAt: t0, durationMinutes: 1, now: now),
        60,
      );
    });

    test('is zero once the time is over, never negative', () {
      expect(
        examRemainingSeconds(startedAt: t0, durationMinutes: 30, now: at(1800)),
        0,
      );
      expect(
        examRemainingSeconds(startedAt: t0, durationMinutes: 30, now: at(9999)),
        0,
      );
      expect(
        examRemainingSeconds(startedAt: t0, durationMinutes: 0, now: t0),
        0,
      );
      expect(
        examRemainingSeconds(startedAt: t0, durationMinutes: -5, now: t0),
        0,
      );
    });
  });

  group('resolveExamStart', () {
    test('uses the server start time when the clocks agree', () {
      expect(
        resolveExamStart(
          now: at(5),
          serverStartedAt: t0,
          startResponseAt: at(2),
        ),
        t0,
      );
    });

    test('an attempt started earlier keeps its server start', () {
      // Opened ten minutes after the server started it, with no local record.
      final start = resolveExamStart(now: at(600), serverStartedAt: t0);
      expect(start, t0);
      expect(
        examRemainingSeconds(startedAt: start, durationMinutes: 30, now: at(600)),
        1200,
      );
    });

    test('a wrong device clock does not eat or add exam time', () {
      // Device ten minutes ahead of the server: the start answer arrived
      // "ten minutes after" the server start, although it is the same moment.
      final ahead = resolveExamStart(
        now: at(603),
        serverStartedAt: t0,
        startResponseAt: at(601),
      );
      expect(ahead, at(601));

      // Device ten minutes behind.
      final behind = resolveExamStart(
        now: at(-597),
        serverStartedAt: t0,
        startResponseAt: at(-599),
      );
      expect(behind, at(-599));
    });

    test('reopening continues the saved countdown', () {
      final first = resolveExamStart(
        now: at(3),
        serverStartedAt: t0,
        startResponseAt: at(1),
      );
      // Later, the same attempt without the start answer at hand.
      final again = resolveExamStart(
        now: at(900),
        serverStartedAt: t0,
        savedStartedAt: first,
      );
      expect(again, first);

      // No server time at all: the saved local start still holds.
      expect(
        resolveExamStart(now: at(900), savedStartedAt: at(4)),
        at(4),
      );
    });

    test('without a server time the local start is used', () {
      expect(resolveExamStart(now: at(7), startResponseAt: at(5)), at(5));
      expect(resolveExamStart(now: at(7)), at(7));
    });

    test('a start in the future is brought back to now', () {
      expect(resolveExamStart(now: t0, serverStartedAt: at(30)), t0);
      expect(resolveExamStart(now: t0, savedStartedAt: at(30)), t0);
    });
  });

  group('parseExamInstant', () {
    test('reads ISO strings and epoch numbers', () {
      expect(parseExamInstant('2026-12-01T10:00:00+00:00'), t0);
      expect(parseExamInstant('2026-12-01T12:00:00+02:00')!.toUtc(), t0);
      expect(parseExamInstant(t0.millisecondsSinceEpoch), t0);
      expect(parseExamInstant(t0.millisecondsSinceEpoch ~/ 1000), t0);
      expect(parseExamInstant('${t0.millisecondsSinceEpoch ~/ 1000}'), t0);
    });

    test('is null for anything unusable', () {
      for (final value in <dynamic>[null, '', '  ', 'soon', 0, -4, true, [], {}]) {
        expect(parseExamInstant(value), isNull, reason: '$value');
      }
    });
  });

  group('QuizAttempt start time', () {
    Map<String, dynamic> json(dynamic startedAt) => {
          'id': 77,
          'attributes': {
            'quiz_id': 3,
            'score': 0,
            'total_score': 20,
            'started_at': startedAt,
            'finished_at': null,
            'created_at': '2026-12-01T10:00:00+00:00',
          },
        };

    test('keeps the server start and the moment the start answer arrived', () {
      final attempt = QuizAttempt.fromJson(
        json('2026-12-01T10:00:00+00:00'),
        startResponseAt: at(2),
      );
      expect(attempt.id, '77');
      expect(attempt.serverStartedAt, t0);
      expect(attempt.startResponseAt, at(2));
    });

    test('a missing, null or odd start time never crashes', () {
      for (final value in <dynamic>[null, '', 'soon', 12.5, true, []]) {
        final attempt = QuizAttempt.fromJson(json(value));
        expect(attempt.startResponseAt, isNull);
        expect(attempt.startedAt, isNotNull, reason: '$value');
      }
      expect(QuizAttempt.fromJson(json(null)).serverStartedAt, isNull);
      expect(QuizAttempt.fromJson(json('soon')).serverStartedAt, isNull);
      expect(QuizAttempt.fromJson(const {}).serverStartedAt, isNull);
      // Numbers sent as strings still parse.
      final typed = QuizAttempt.fromJson({
        'id': '9',
        'attributes': {'quiz_id': '3', 'score': '4.5', 'total_score': '20'},
      });
      expect(typed.quizId, 3);
      expect(typed.totalScore, 20);
    });
  });

  group('ExamStartStore', () {
    const store = ExamStartStore();

    test('remembers the start of each attempt', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await store.read('77'), isNull);

      await store.save('77', t0, now: at(1));
      await store.save('78', at(50), now: at(51));

      expect(await store.read('77'), t0);
      expect(await store.read('78'), at(50));
      expect(await store.read('79'), isNull);
      expect(await store.read(''), isNull);
    });

    test('forgets attempts older than three days and unreadable entries',
        () async {
      SharedPreferences.setMockInitialValues({
        'exam_attempt_started_at_1':
            t0.subtract(const Duration(days: 4)).millisecondsSinceEpoch,
        'exam_attempt_started_at_2': 'broken',
        'exam_attempt_started_at_3':
            t0.subtract(const Duration(hours: 5)).millisecondsSinceEpoch,
        'something_else': 'kept',
      });

      await store.save('4', t0, now: t0);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {
        'exam_attempt_started_at_3',
        'exam_attempt_started_at_4',
        'something_else',
      });
      expect(await store.read('2'), isNull);
    });
  });
}
