/// The exam countdown, measured from when the attempt really started.
///
/// The website computes the time left from a start time saved when the attempt
/// starts (`TakeExamRun.tsx`: `endsAtMs = startedAt + duration`), so leaving
/// the exam and coming back never gives time back. The app used to count
/// `duration * 60` from whenever the screen opened.
library;

import 'package:shared_preferences/shared_preferences.dart';

/// How far the device clock may differ from the server's before the server's
/// `started_at` is no longer read on the device clock as it stands.
const Duration kExamClockTolerance = Duration(seconds: 60);

/// Tolerant read of a server date: an ISO string, or epoch seconds /
/// milliseconds as a number or numeric string. `null` for anything else.
DateTime? parseExamInstant(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  if (value is num) return _fromEpoch(value);
  final text = value.toString().trim();
  if (text.isEmpty) return null;
  final asNumber = num.tryParse(text);
  if (asNumber != null) return _fromEpoch(asNumber);
  return DateTime.tryParse(text);
}

DateTime? _fromEpoch(num value) {
  if (value <= 0 || value.isNaN || value.isInfinite) return null;
  // Seconds until the year 2286 stay below 1e10; anything larger is ms.
  final ms = value < 1e10 ? (value * 1000).round() : value.round();
  return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
}

/// When the attempt started, on this device's clock.
///
///  1. [savedStartedAt] — the start worked out the first time this attempt was
///     opened here. Reopening the screen continues that same countdown.
///  2. [serverStartedAt] — the attempt's `started_at` from the server. When
///     this device has just started the attempt ([startResponseAt] is the
///     moment its start answer arrived) and the two differ by more than
///     [kExamClockTolerance], the device clock is off: the server created the
///     attempt at that very moment, so [startResponseAt] is the same instant
///     on this clock and is used instead.
///  3. [startResponseAt], then [now] — the server sent no start time.
///
/// The result is never in the future.
DateTime resolveExamStart({
  required DateTime now,
  DateTime? serverStartedAt,
  DateTime? startResponseAt,
  DateTime? savedStartedAt,
}) {
  DateTime start;
  if (savedStartedAt != null) {
    start = savedStartedAt;
  } else if (serverStartedAt != null) {
    final clocksDisagree = startResponseAt != null &&
        startResponseAt.difference(serverStartedAt).abs() >
            kExamClockTolerance;
    start = clocksDisagree ? startResponseAt : serverStartedAt;
  } else {
    start = startResponseAt ?? now;
  }
  return start.isAfter(now) ? now : start;
}

/// Whole seconds left at [now] for an exam of [durationMinutes] that started
/// at [startedAt], rounded up like the website (`Math.ceil`) and never
/// negative. A missing or zero duration leaves nothing.
int examRemainingSeconds({
  required DateTime startedAt,
  required int durationMinutes,
  required DateTime now,
}) {
  if (durationMinutes <= 0) return 0;
  final endsAt = startedAt.add(Duration(minutes: durationMinutes));
  final leftMs = endsAt.difference(now).inMilliseconds;
  if (leftMs <= 0) return 0;
  return (leftMs / 1000).ceil();
}

/// Remembers, per attempt, when it started on this device.
class ExamStartStore {
  const ExamStartStore();

  static const String _prefix = 'exam_attempt_started_at_';

  /// Entries older than this belong to exams long over and are dropped.
  static const Duration _keepFor = Duration(days: 3);

  /// The saved start of [attemptId], or `null` (also when storage fails).
  Future<DateTime?> read(String attemptId) async {
    if (attemptId.trim().isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.get('$_prefix$attemptId');
      final ms = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
      if (ms == null || ms <= 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    } catch (_) {
      return null;
    }
  }

  /// Saves the start of [attemptId] and forgets attempts older than three days.
  Future<void> save(String attemptId, DateTime startedAt, {DateTime? now}) async {
    if (attemptId.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cutoff = (now ?? DateTime.now())
          .subtract(_keepFor)
          .millisecondsSinceEpoch;
      for (final key in prefs.getKeys().toList()) {
        if (!key.startsWith(_prefix)) continue;
        final raw = prefs.get(key);
        final ms = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
        if (ms == null || ms < cutoff) await prefs.remove(key);
      }
      await prefs.setInt(
        '$_prefix$attemptId',
        startedAt.millisecondsSinceEpoch,
      );
    } catch (_) {
      // The countdown still runs from the start worked out in memory.
    }
  }
}
