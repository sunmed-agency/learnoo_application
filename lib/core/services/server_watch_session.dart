import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// What [ServerWatchSession] needs from the video player.
///
/// Kept this small so the counting rules can be exercised in tests without a
/// real player; [BetterPlayerWatchPlayback] adapts the app's player.
abstract class WatchPlayback {
  Duration get position;

  /// The video's length; [Duration.zero] until the player knows it.
  Duration get duration;
  bool get isPlaying;
  Future<void> pause();
  Future<void> play();
  Future<void> seekTo(Duration position);
}

/// One answer from `GET /v1/chapter/{id}/watch-state` or
/// `POST /v1/chapter/{id}/watch`.
///
/// [statusCode] is null when no answer arrived (no network, a timeout).
class WatchApiResponse {
  const WatchApiResponse({this.statusCode, this.data});

  final int? statusCode;
  final Map<String, dynamic>? data;

  bool get ok => statusCode == 200;
  bool get denied => statusCode == 403;
}

/// Counting a view on the server, the same way the website does
/// (`useChapterViewRecording.ts` + `ViewMeterOverlay.tsx`).
///
/// Every opening of the lesson is one session with its own random id. The
/// player reports to the server about every 15 s, on pause, and at once when it
/// passes the point where a view counts. The server decides everything that
/// matters — where that point is (the lesson's own minute, else the owner's
/// share of the video), whether this opening already counted, how many views
/// are left, and whether a new opening is refused — so changing the rule on the
/// server changes it in the app too, with no new app release.
///
/// When the video reaches the point the session stops it and asks the student:
/// continue (the view counts) or start over (it does not). An opening that
/// already counted plays on to the end.
///
/// A lesson the student left part-way asks first whether to continue from
/// there or start over ([offerResume]); when that place is past the point,
/// continuing is the agreement to count the view.
class ServerWatchSession extends ChangeNotifier {
  ServerWatchSession({
    required Future<WatchApiResponse> Function() loadState,
    required Future<WatchApiResponse> Function(Map<String, dynamic> body)
    sendHeartbeat,
    this.onDenied,
    this.onViews,
    String? sessionId,
    this.heartbeatEvery = const Duration(seconds: 15),
    this.sampleEvery = const Duration(seconds: 1),
    this.resumeMin = resumeMinSeconds,
  }) : _loadState = loadState,
       _sendHeartbeat = sendHeartbeat,
       sessionId = sessionId ?? newSessionId();

  final Future<WatchApiResponse> Function() _loadState;
  final Future<WatchApiResponse> Function(Map<String, dynamic> body)
  _sendHeartbeat;

  /// The server refused this opening: `view_limit_reached`, or another
  /// `watch_access_state` such as `activation_required`. Playback is already
  /// paused when this is called.
  final void Function(String state, String? message)? onDenied;

  /// The server's view count and limit after a heartbeat (limit 0 = none).
  final void Function(int count, int limit)? onViews;

  final String sessionId;
  final Duration heartbeatEvery;
  final Duration sampleEvery;

  /// [resumeMinSeconds] as the caller wants it for this opening (the app
  /// config's `player.resume_min_seconds`).
  final int resumeMin;

  /// A move of the video bigger than this between two samples is a seek, not
  /// watching. Samples are a second apart; 2x speed moves about two seconds.
  static const int maxPlayStepMs = 4000;

  // ── What the server said ──────────────────────────────────────────────────

  bool _ready = false;
  bool _tracked = false;
  int _thresholdSeconds = 0;
  int _percent = 0;
  int? _remaining;
  int _limit = 0;
  int _count = 0;
  int _resumeSeconds = 0;
  String? _accessState;
  bool _sessionCounted = false;
  DateTime? _countedAt;

  /// The state arrived from the server; before that nothing is shown.
  bool get ready => _ready;

  /// False for staff: their watching is never counted.
  bool get tracked => _tracked;
  int get thresholdSeconds => _thresholdSeconds;
  int get percent => _percent;

  /// Views left; null means unlimited.
  int? get remaining => _remaining;
  int get limit => _limit;
  int get count => _count;

  /// Where the student stopped last time, in seconds.
  int get resumeSeconds => _resumeSeconds;

  /// This opening already used a view (it plays on to the end).
  bool get sessionCounted => _sessionCounted;

  /// Set each time this opening's view was just counted: show the notice.
  DateTime? get countedAt => _countedAt;

  // ── What the player is doing ──────────────────────────────────────────────

  int _positionSeconds = 0;
  int _durationSeconds = 0;
  bool _atPoint = false;

  int get positionSeconds => _positionSeconds;
  int get durationSeconds => _durationSeconds;

  /// The video stopped at the point: waiting for continue or start over.
  bool get atPoint => _atPoint;

  /// Seconds left before this opening's view counts.
  int get secondsToPoint => max(0, _thresholdSeconds - _positionSeconds);

  /// Whether the next view to count is the student's last one.
  bool get isLastView => _limit > 0 && (_remaining ?? 0) <= 1;

  /// The server's `watch_access_state` when the lesson was opened, e.g.
  /// `available` or `view_limit_reached`; null when it sent none.
  String? get accessState => _accessState;

  /// Every view is used and this opening is not the one that used the last
  /// of them: the lesson must not play at all. Without this a new opening
  /// played everything before the point for free, again and again.
  ///
  /// The server's own word comes first (`view_limit_reached`), then its
  /// count — the website's `viewsUsedUp`. Nothing counted on this device is
  /// read here: when the server says a view is left, the lesson plays.
  bool get viewsExhausted =>
      _tracked &&
      !_sessionCounted &&
      (_accessState == 'view_limit_reached' ||
          (_limit > 0 && (_remaining ?? 1) <= 0));

  WatchPlayback? _playback;
  Timer? _sampler;
  Timer? _heartbeat;

  Duration? _lastPosition;
  bool _wasPlaying = false;
  int _pendingMs = 0;
  bool _inFlight = false;
  bool _stopped = false;
  bool _agreed = false;
  bool _crossing = false;
  bool _disposed = false;
  bool _resumeAsked = false;
  bool _resumeOffered = false;

  /// Whether the session is stopped for good (the server refused it).
  bool get stopped => _stopped;

  bool _playingElsewhere = false;

  /// A lesson of this student is open on another device right now: the first
  /// device keeps playing and this one waits until it is closed there.
  bool get playingElsewhere => _playingElsewhere;

  /// Loads the state before playing. Returns false when the server could not
  /// be reached or does not know the endpoint; the caller may then fall back
  /// to the older, on-device counting.
  Future<bool> load() async {
    final WatchApiResponse response;
    try {
      response = await _loadState();
    } catch (_) {
      return false;
    }
    final data = response.data;
    if (!response.ok || data == null) return false;
    _tracked = data['tracked'] == true;
    _thresholdSeconds = _int(data['threshold_seconds']) ?? 0;
    _percent = _int(data['percent']) ?? 0;
    _resumeSeconds = _int(data['resume_seconds']) ?? 0;
    _accessState = data['watch_access_state']?.toString();
    _carriesOn = data['carries_on'] == true;
    _playingElsewhere = data['playing_elsewhere'] == true;
    _readViews(data['views']);
    _ready = true;
    _notify();
    return true;
  }

  /// Starts following [playback]. Does nothing for staff (not tracked).
  void attach(WatchPlayback playback) {
    if (_disposed || !_tracked) return;
    _playback = playback;
    _lastPosition = null;
    _wasPlaying = false;
    _sampler?.cancel();
    _heartbeat?.cancel();
    _sampler = Timer.periodic(sampleEvery, (_) => sample());
    // Paused or not, the open lesson keeps telling the server it is here:
    // while it does, another device may not play (the first one keeps it).
    _heartbeat = Timer.periodic(heartbeatEvery, (_) => send(force: true));
    sample();
  }

  /// Stops following the current player (it is being rebuilt). What was
  /// watched so far is sent; the session itself goes on.
  void detach() {
    _sampler?.cancel();
    _heartbeat?.cancel();
    _sampler = null;
    _heartbeat = null;
    if (_playback != null) unawaited(send());
    _playback = null;
    _lastPosition = null;
  }

  /// One look at the player. Runs every [sampleEvery]; public for tests.
  @visibleForTesting
  void sample() {
    final playback = _playback;
    if (playback == null || _stopped || _disposed) return;

    final position = playback.position;
    final playing = playback.isPlaying;
    if (playing) _pendingMs += creditedStepMs(_lastPosition, position);
    _lastPosition = position;

    // Paused or finished: report what was watched now, not 15 s later.
    if (_wasPlaying && !playing) unawaited(send());
    _wasPlaying = playing;

    final second = position.inSeconds;
    final length = playback.duration.inSeconds;
    if (second != _positionSeconds || length != _durationSeconds) {
      _positionSeconds = second;
      _durationSeconds = length;
      _notify();
    }

    // While waiting for the choice the video stays stopped.
    if (_atPoint || _resumeOffered) {
      if (playing) unawaited(playback.pause());
      return;
    }
    if (_sessionCounted ||
        _thresholdSeconds <= 0 ||
        second < _thresholdSeconds) {
      return;
    }
    if (!_agreed) {
      // Reached the point (watching or seeking): stop and ask first.
      _atPoint = true;
      unawaited(playback.pause());
      _notify();
      return;
    }
    // Agreed: tell the server now, not at the next heartbeat.
    _crossOnce();
  }

  /// Count this opening's view and play on.
  void continueAndCount() {
    _agreed = true;
    _atPoint = false;
    _notify();
    _crossOnce();
    unawaited(_playback?.play());
  }

  /// Back to the start without counting.
  Future<void> startOver() async {
    _atPoint = false;
    _notify();
    final playback = _playback;
    if (playback == null) return;
    await playback.seekTo(Duration.zero);
    _lastPosition = Duration.zero;
    await playback.play();
  }

  /// The student already agreed (e.g. chose to resume past the point).
  void allowCount() => _agreed = true;

  // ── "Continue where you stopped?" ─────────────────────────────────────────

  /// A saved place nearer than this to the start or to the end is not worth
  /// asking about (the website's `RESUME_MIN_SECONDS`).
  static const int resumeMinSeconds = 15;

  /// The question is only asked while the lesson is still at its start; a
  /// student who already moved the player has chosen where to watch.
  static const int resumeMaxStartSeconds = 10;

  /// Whether a lesson that is being opened should ask "continue where you
  /// stopped?" — the website's `offerResume`: the saved place is at least
  /// [resumeMinSeconds] in and more than that before the end ([duration] 0 =
  /// not known yet), and the player is still at the start.
  static bool resumeWorthOffering({
    required int savedSeconds,
    required int durationSeconds,
    required int currentSeconds,
    int minSeconds = resumeMinSeconds,
  }) {
    if (savedSeconds < minSeconds) return false;
    if (durationSeconds > 0 && savedSeconds >= durationSeconds - minSeconds) {
      return false;
    }
    return currentSeconds <= resumeMaxStartSeconds;
  }

  /// The resume question is open: the video waits, stopped at the start.
  bool get resumeOffered => _resumeOffered;

  /// Continuing from the saved place counts a view at once: it is at or past
  /// the counting point (the website's `resumeCounts`).
  ///
  /// Not when the server says this opening carries on the last one (reopened
  /// on the same device within 10 minutes): its view is already this one.
  bool get resumeCounts =>
      !_carriesOn &&
      _thresholdSeconds > 0 &&
      _resumeSeconds >= _thresholdSeconds;

  bool _carriesOn = false;

  /// Reopened on the same device within 10 minutes of an opening that took a
  /// view: the server carries that opening on, so no new view is counted.
  bool get carriesOn => _carriesOn;

  /// Opens the resume question when the saved place is worth it, at most
  /// once per opening and never after this opening counted a view. Call it
  /// after [attach]. Returns whether the question is now open; the video is
  /// then stopped and taken back to the start until the student answers.
  bool offerResume() {
    final playback = _playback;
    if (_disposed ||
        _stopped ||
        !_tracked ||
        playback == null ||
        _resumeAsked ||
        _sessionCounted ||
        _atPoint) {
      return false;
    }
    if (!resumeWorthOffering(
      savedSeconds: _resumeSeconds,
      durationSeconds: playback.duration.inSeconds,
      currentSeconds: playback.position.inSeconds,
      minSeconds: resumeMin,
    )) {
      return false;
    }
    _resumeAsked = true;
    _resumeOffered = true;
    _notify();
    unawaited(_holdAtStart(playback));
    return true;
  }

  Future<void> _holdAtStart(WatchPlayback playback) async {
    await playback.pause();
    if (playback.position > Duration.zero) {
      await playback.seekTo(Duration.zero);
    }
    if (identical(_playback, playback)) _lastPosition = Duration.zero;
  }

  /// The student's answer to the resume question: carry on from the saved
  /// place, or from the start. Continuing from a place at or past the
  /// counting point is the agreement to count the view, so the point does
  /// not ask a second time.
  Future<void> answerResume({required bool continueFromSaved}) async {
    if (!_resumeOffered) return;
    _resumeOffered = false;
    if (continueFromSaved && resumeCounts) allowCount();
    _notify();
    final playback = _playback;
    if (playback == null) return;
    final target = continueFromSaved
        ? Duration(seconds: _resumeSeconds)
        : Duration.zero;
    await playback.seekTo(target);
    if (identical(_playback, playback)) _lastPosition = target;
    await playback.play();
  }

  void _crossOnce() {
    if (_crossing) return;
    _crossing = true;
    unawaited(
      send(force: true).then((ok) {
        if (!ok) _crossing = false;
      }),
    );
  }

  /// Reports the seconds watched since the last report. Returns whether the
  /// server answered.
  ///
  /// [closing] is the lesson's last report: the server lets go of the
  /// account at once, so another device may play.
  Future<bool> send({bool force = false, bool closing = false}) async {
    final playback = _playback;
    if (_stopped || (_inFlight && !closing) || !_tracked || playback == null) {
      return false;
    }
    final watched = _pendingMs ~/ 1000;
    if (watched < 1 && !force) return false;
    _pendingMs -= watched * 1000;

    final raw = playback.position.inSeconds;
    // Until the student agrees, the point is not reached, wherever the player
    // is: a seek past it used to reach the server before the question showed.
    final mayCount = _agreed || _sessionCounted;
    final position = !mayCount && _thresholdSeconds > 0
        ? min(raw, _thresholdSeconds - 1)
        : raw;
    final length = playback.duration.inSeconds;

    _inFlight = true;
    WatchApiResponse response;
    try {
      response = await _sendHeartbeat({
        'session_id': sessionId,
        'watched': watched,
        'position': max(0, position),
        'agreed': mayCount,
        if (length > 0) 'duration': length,
        if (closing) 'closing': true,
      });
    } catch (_) {
      response = const WatchApiResponse();
    } finally {
      _inFlight = false;
    }

    final data = response.data;
    if (response.ok && data != null) {
      if (data['tracked'] == true) {
        _sessionCounted = data['session_counted'] == true;
        _thresholdSeconds =
            _int(data['threshold_seconds']) ?? _thresholdSeconds;
        _readViews(data['views']);
        if (data['counted'] == true) {
          _countedAt = DateTime.now();
          onViews?.call(_count, _limit);
        }
        _notify();
      }
      return true;
    }

    if (response.denied) {
      // A new opening after the views were used up, or access was lost.
      _stopped = true;
      _atPoint = false;
      _resumeOffered = false;
      _sampler?.cancel();
      _heartbeat?.cancel();
      await playback.pause();
      _notify();
      final state = data?['watch_access_state']?.toString() ?? 'denied';
      onDenied?.call(state, data?['message']?.toString());
      return true;
    }

    // No answer, or the server failed: keep the seconds for the next report.
    _pendingMs += watched * 1000;
    return false;
  }

  void _readViews(Object? views) {
    if (views is! Map) return;
    _count = _int(views['count']) ?? _count;
    _limit = _int(views['limit']) ?? _limit;
    _remaining = views['remaining'] == null ? null : _int(views['remaining']);
  }

  /// Milliseconds of video played between two samples: none for the first
  /// sample, a pause, going back, or a jump bigger than [maxPlayStepMs].
  static int creditedStepMs(Duration? previous, Duration current) {
    if (previous == null) return 0;
    final delta = current.inMilliseconds - previous.inMilliseconds;
    return delta > 0 && delta <= maxPlayStepMs ? delta : 0;
  }

  static String newSessionId() {
    final random = Random.secure();
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return 'app-${List.generate(24, (_) => chars[random.nextInt(chars.length)]).join()}';
  }

  static int? _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse('${value ?? ''}');
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    // Leaving the lesson: send what is left, and let go of the account so
    // another device may play at once.
    _sampler?.cancel();
    _heartbeat?.cancel();
    _sampler = null;
    _heartbeat = null;
    if (_playback != null) unawaited(send(force: true, closing: true));
    detach();
    _disposed = true;
    super.dispose();
  }
}
