import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../session/current_student.dart';
import 'server_watch_session.dart';

/// What the server last said about counting a lesson's views.
///
/// Kept on the device so a lesson played without the server — a downloaded
/// copy, or an opening whose watch state could not be loaded — follows the
/// same rule: the same limit, the same counting point.
@immutable
class ChapterWatchRules {
  const ChapterWatchRules({
    this.count = 0,
    this.limit = 0,
    this.thresholdSeconds = 0,
    this.courseId,
  });

  /// Views the server has counted for this student.
  final int count;

  /// The student's view limit; 0 means unlimited.
  final int limit;

  /// Seconds into the video where a view counts; 0 when not known yet.
  final int thresholdSeconds;

  /// The course the lesson belongs to (so a course activation code, which
  /// resets every lesson's views, can reset these too).
  final String? courseId;

  ChapterWatchRules copyWith({
    int? count,
    int? limit,
    int? thresholdSeconds,
    String? courseId,
  }) => ChapterWatchRules(
    count: count ?? this.count,
    limit: limit ?? this.limit,
    thresholdSeconds: thresholdSeconds ?? this.thresholdSeconds,
    courseId: courseId ?? this.courseId,
  );

  Map<String, dynamic> toJson() => {
    'count': count,
    'limit': limit,
    'threshold_seconds': thresholdSeconds,
    if (courseId != null) 'course_id': courseId,
  };

  static ChapterWatchRules? fromJson(Object? json) {
    if (json is! Map) return null;
    int read(String key) {
      final value = json[key];
      final n = value is num ? value.toInt() : int.tryParse('${value ?? ''}');
      return n == null || n < 0 ? 0 : n;
    }

    final course = json['course_id']?.toString();
    return ChapterWatchRules(
      count: read('count'),
      limit: read('limit'),
      thresholdSeconds: read('threshold_seconds'),
      courseId: course == null || course.isEmpty ? null : course,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ChapterWatchRules &&
      other.count == count &&
      other.limit == limit &&
      other.thresholdSeconds == thresholdSeconds &&
      other.courseId == courseId;

  @override
  int get hashCode => Object.hash(count, limit, thresholdSeconds, courseId);

  @override
  String toString() =>
      'ChapterWatchRules(count: $count, limit: $limit, '
      'threshold: $thresholdSeconds, course: $courseId)';
}

/// Remembers [ChapterWatchRules] per lesson (SharedPreferences).
///
/// Nothing here depends on the clock: the count and the limit do not expire,
/// so changing the device's date cannot bring views back.
///
/// The rules are the signed-in student's own: each account has its own
/// record per lesson, and nothing is read or kept while nobody is signed in.
class ChapterWatchRulesStore {
  /// The signed-in student's rules.
  ChapterWatchRulesStore() : _pinned = false, _pinnedOwner = null;

  /// The rules of the account [ownerId] (`null`: data with no owner yet),
  /// whoever is signed in by the time an answer arrives — a queued view's
  /// answer belongs to the student who watched.
  ChapterWatchRulesStore.forOwner(String? ownerId)
    : _pinned = true,
      _pinnedOwner = ownerId ?? CurrentStudent.unowned;

  final bool _pinned;
  final String? _pinnedOwner;

  /// Records written before rules had an owner.
  static const String _legacyPrefix = 'chapter_watch_rules_';
  static const String _ownedPrefix = 'student_watch_rules_';
  static const String _percentKey = 'chapter_watch_percent';

  /// The owner's default share of a video where a view counts, used only
  /// until the server's own value has been seen once.
  static const int defaultPercent = 50;

  static String _prefixFor(String owner) => owner.isEmpty
      ? _legacyPrefix
      : '$_ownedPrefix${Uri.encodeComponent(owner)}/';

  /// The key prefix of the records in use; `null` when nobody is signed in.
  String? get _prefix {
    final owner = _pinned ? _pinnedOwner : CurrentStudent().ownerKey;
    return owner == null ? null : _prefixFor(owner);
  }

  /// Gives the records that have no owner to the account [id]. A record the
  /// account already has is kept.
  static Future<void> adoptUnowned(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final target = _prefixFor(id);
    final legacy = prefs
        .getKeys()
        .where((key) => key.startsWith(_legacyPrefix))
        .toList();
    for (final key in legacy) {
      final value = prefs.getString(key);
      final owned = '$target${key.substring(_legacyPrefix.length)}';
      if (value != null && !prefs.containsKey(owned)) {
        await prefs.setString(owned, value);
      }
      await prefs.remove(key);
    }
  }

  Future<ChapterWatchRules?> read(String chapterId) async {
    final prefix = _prefix;
    if (prefix == null) return null;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$prefix$chapterId');
    if (raw == null) return null;
    try {
      return ChapterWatchRules.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  /// Stores what the server just said; values left out keep what was known.
  ///
  /// Nothing is stored for a lesson whose limit was never heard: a record
  /// without one would read as "unlimited".
  Future<ChapterWatchRules?> remember(
    String chapterId, {
    int? count,
    int? limit,
    int? thresholdSeconds,
    String? courseId,
  }) async {
    final prefix = _prefix;
    if (prefix == null) return null;
    final prefs = await SharedPreferences.getInstance();
    final before = await read(chapterId);
    if (before == null && limit == null) return null;
    final known = before ?? const ChapterWatchRules();
    final next = known.copyWith(
      count: count == null ? null : max(0, count),
      limit: limit == null ? null : max(0, limit),
      // A point of 0 is "not known", never a reason to forget a real one.
      thresholdSeconds:
          thresholdSeconds != null && thresholdSeconds > 0
          ? thresholdSeconds
          : null,
      courseId: courseId == null || courseId.isEmpty ? null : courseId,
    );
    await prefs.setString('$prefix$chapterId', jsonEncode(next.toJson()));
    return next;
  }

  /// One more view reached the server and it did not say its new count.
  Future<void> addCountedView(String chapterId) async {
    final known = await read(chapterId);
    if (known == null) return;
    await remember(chapterId, count: known.count + 1);
  }

  /// An activation code for the lesson reset its views on the server.
  Future<void> resetCount(String chapterId) async {
    if (await read(chapterId) == null) return;
    await remember(chapterId, count: 0);
  }

  /// A course activation code reset the views of every lesson in it.
  Future<void> resetCountsForCourse(String courseId) async {
    final prefix = _prefix;
    if (prefix == null) return;
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getKeys().where((k) => k.startsWith(prefix)).toList();
    for (final key in keys) {
      final chapterId = key.substring(prefix.length);
      final known = await read(chapterId);
      if (known != null && known.courseId == courseId && known.count != 0) {
        await remember(chapterId, count: 0);
      }
    }
  }

  /// The share of a video where a view counts, as the server last sent it.
  Future<int> percent() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getInt(_percentKey) ?? defaultPercent;
    return value >= 1 && value <= 100 ? value : defaultPercent;
  }

  Future<void> rememberPercent(int percent) async {
    if (percent < 1 || percent > 100) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_percentKey, percent);
  }
}

/// The point (seconds into the video) where a view counts when the server
/// cannot be asked.
///
/// The server's own answer for the lesson ([cachedThreshold], from its watch
/// state) is used when there is one. Otherwise this is the server's rule
/// (`ViewRule::thresholdSeconds`): the lesson's own minute, never past the
/// end of the video; else the owner's share of the video's length.
int localThresholdSeconds({
  int? cachedThreshold,
  int viewByMinute = 0,
  int durationSeconds = 0,
  int percent = ChapterWatchRulesStore.defaultPercent,
}) {
  if (cachedThreshold != null && cachedThreshold > 0) return cachedThreshold;
  if (viewByMinute > 0) {
    final own = viewByMinute * 60;
    return durationSeconds > 0 ? max(1, min(own, durationSeconds)) : own;
  }
  if (durationSeconds <= 0) return 1;
  return max(1, (durationSeconds * percent / 100).ceil());
}

/// Views a downloaded lesson has used and its limit, when it is played
/// without the server.
///
/// With the server's last answer on record ([rules]) the views used are that
/// count plus the views this device counted since and still holds in its
/// queue ([queuedViews]) — a queued view that reaches the server moves into
/// the count, it does not disappear. Without one (a download from before
/// this was kept) the numbers recorded with the download are used.
({int used, int limit}) offlineViewState({
  required ChapterWatchRules? rules,
  required int queuedViews,
  required int downloadedViews,
  required int downloadedLimit,
}) {
  if (rules != null) {
    return (used: rules.count + queuedViews, limit: rules.limit);
  }
  return (
    used: max(downloadedViews, queuedViews),
    limit: max(0, downloadedLimit),
  );
}

/// How counting a view on this device went.
@immutable
class LocalViewResult {
  /// The view counted (recorded by the server, or kept to be sent later).
  /// [count] is the server's new total when it answered.
  const LocalViewResult.counted({this.count})
    : denied = false,
      state = null,
      message = null;

  /// The server refused the view for good.
  const LocalViewResult.denied({this.state, this.message})
    : denied = true,
      count = null;

  final bool denied;
  final int? count;
  final String? state;
  final String? message;
}

/// Stands in for the server's watch endpoints when they cannot be used: a
/// downloaded lesson played offline, or an opening whose watch state did not
/// load. It answers a [ServerWatchSession] exactly as the server would, so
/// the same session, the same counting point and the same "continue (counts
/// a view) / start over" question run in every case.
///
/// The view counts when the session reports a position at or past the point
/// with the student's agreement; [recordView] then does the real work (queue
/// the view for later, or send it to `POST /chapter/{id}/view`). One backend
/// is one opening: it counts at most once.
class LocalWatchBackend {
  LocalWatchBackend({
    required int count,
    required int limit,
    required this.thresholdSeconds,
    required Future<LocalViewResult> Function() recordView,
    this.enforceLimit = true,
  }) : _count = max(0, count),
       _limit = max(0, limit),
       _recordView = recordView;

  final int thresholdSeconds;

  /// Whether this device refuses an opening once the views are used up
  /// (offline playback). False when [recordView] asks the server, which then
  /// refuses the view itself.
  final bool enforceLimit;
  final Future<LocalViewResult> Function() _recordView;
  int _count;
  final int _limit;
  bool _counted = false;

  int get count => _count;
  int get limit => _limit;

  /// This opening's view was counted.
  bool get counted => _counted;

  bool get _usedUp => enforceLimit && _limit > 0 && _count >= _limit;

  Map<String, dynamic> get _views => {
    'count': _count,
    'limit': _limit,
    'remaining': _limit > 0 ? max(0, _limit - _count) : null,
  };

  /// Answers like `GET /chapter/{id}/watch-state`.
  Future<WatchApiResponse> loadState() async => WatchApiResponse(
    statusCode: 200,
    data: {
      'tracked': true,
      'percent': 0,
      'threshold_seconds': thresholdSeconds,
      'views': _views,
      'resume_seconds': 0,
      'watch_access_state': _usedUp ? 'view_limit_reached' : 'available',
    },
  );

  /// Answers like `POST /chapter/{id}/watch`.
  Future<WatchApiResponse> heartbeat(Map<String, dynamic> body) async {
    var justCounted = false;
    if (!_counted) {
      // A new opening with no view left is refused, as the server does.
      if (_usedUp) return _refused('view_limit_reached', null);

      final agreed = body['agreed'] != false;
      final raw = body['position'];
      final position = raw is num ? raw.toInt() : int.tryParse('$raw') ?? 0;
      if (agreed && thresholdSeconds > 0 && position >= thresholdSeconds) {
        final result = await _recordView();
        if (result.denied) {
          return _refused(result.state ?? 'denied', result.message);
        }
        _count = result.count ?? _count + 1;
        _counted = true;
        justCounted = true;
      }
    }
    return WatchApiResponse(
      statusCode: 200,
      data: {
        'tracked': true,
        'counted': justCounted,
        'session_counted': _counted,
        'threshold_seconds': thresholdSeconds,
        'views': _views,
      },
    );
  }

  WatchApiResponse _refused(String state, String? message) => WatchApiResponse(
    statusCode: 403,
    data: {'watch_access_state': state, 'message': ?message},
  );
}
