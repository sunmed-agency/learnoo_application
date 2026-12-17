import 'dart:io';
import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:shimmer/shimmer.dart';
import 'package:better_player_plus/better_player_plus.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';
import '../models/pdf_annotation.dart';
import '../managers/pdf_annotation_manager.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../../../../core/utils/coerce.dart';
import '../../../../core/utils/latest_call_guard.dart';
import '../../../../core/services/student_scope.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/utils/watermark_text.dart';
import '../../../../core/services/feature_manager.dart';
import '../../../../core/services/pdf_watermark_service.dart';
import '../../../../core/services/download_service.dart';
import '../../../../core/services/offline_view_service.dart';
import '../../../../core/sync/sync_service.dart';
import '../../../../core/services/chapter_audio_watermark_service.dart';
import '../../../../core/sync/sync_processors.dart';
import '../../../../core/services/chapter_watch_rules.dart';
import '../../../../core/services/server_watch_session.dart';
import '../../../../core/services/app_config_service.dart';
import '../../../../core/services/better_player_watch_playback.dart';
import '../widgets/view_meter_overlay.dart';
import '../../../../core/services/capture_media_guard.dart';
import '../../../../core/services/video_settings_service.dart';
import '../../../../core/video/screen_awake_controller.dart';
import '../../services/video_frame_capture_service.dart';
import '../../../../core/services/encrypted_video_service.dart';
import '../../../../core/widgets/header_back_button.dart';
import '../../../../core/widgets/watermark_wrapper.dart';
import '../../data/chapter_repository.dart';
import '../../data/discussion_repository.dart';
import '../../../../features/exams/data/exam_repository.dart';
import '../../../../features/exams/models/quiz_models.dart';
import '../../services/attachment_permission_service.dart';
import '../../../auth/data/auth_repository.dart';
import '../widgets/learnoo_video_controls.dart';
import '../../domain/video_quality.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/still_watching_prompt.dart';
import '../widgets/capture_blocked_notice.dart';
import '../../domain/resume_position.dart';
import '../../domain/queued_views_wait.dart';
import '../../../../core/services/connectivity_service.dart';
import '../../../../core/services/screen_protection_service.dart';
import '../widgets/lecture_header.dart';
import '../widgets/attachments_list.dart';
import '../widgets/quizzes_list.dart';
import '../widgets/discussion_panel.dart';
import '../widgets/lesson_tabs_card.dart';
import '../../../exams/presentation/screens/quiz_screen.dart';
import 'pdf_reviewer_screen.dart';
import '../../domain/chapter_access.dart';

enum AnnotationMode { none, pen, highlighter, eraser }

enum VideoErrorType { network, source, unknown }

class VideoErrorMapper {
  static const List<String> _networkErrorKeywords = [
    'timeout',
    'connection',
    'socket',
    'network',
    'failed to load',
    'unable to load',
    'internet',
    'unreachable',
    'refused',
    'failed host lookup',
    'offline',
  ];

  static const List<String> _sourceErrorKeywords = [
    'invalid url',
    '404',
    'not found',
    'unavailable',
    'forbidden',
    '403',
    'format',
    'unsupported',
  ];

  static VideoErrorType mapError(String errorMessage) {
    final lowerError = errorMessage.toLowerCase();
    if (_networkErrorKeywords.any((k) => lowerError.contains(k))) {
      return VideoErrorType.network;
    }
    if (_sourceErrorKeywords.any((k) => lowerError.contains(k))) {
      return VideoErrorType.source;
    }
    return VideoErrorType.unknown;
  }

  static String getUserMessage(VideoErrorType type, String fallbackKey) {
    switch (type) {
      case VideoErrorType.network:
        return 'course.no_internet'.tr();
      case VideoErrorType.source:
        return 'course.video_unavailable'.tr();
      case VideoErrorType.unknown:
        return fallbackKey.tr();
    }
  }
}

class VideoControllerHandler {
  BetterPlayerController? _controller;
  bool _isRetrying = false;
  Timer? _initTimeoutTimer;

  /// The answer to the source still loading, if any; [_releaseController]
  /// ends it so a caller left waiting on a player that was taken down stops.
  Completer<BetterPlayerController?>? _pendingInit;

  /// Only the newest build may create a player. Releasing the old one takes
  /// time (it is paused first), and two builds asked for together both used
  /// to get past that wait and each create a player: the second took over and
  /// the first was left playing with nothing holding it.
  final LatestCallGuard _builds = LatestCallGuard();
  Duration _currentPosition = Duration.zero;
  Duration _totalDuration = Duration.zero;
  bool _isPlaying = false;
  bool _isBuffering = false;
  bool _isCompleted = false;

  /// True once the current data source has reported `initialized`.
  ///
  /// After that point a player exception is a *playback* failure, not a dead
  /// URL, and must not restart the candidate search: on iOS AVPlayer reports
  /// one for an ordinary stall or a lost connection, and walking to the next
  /// candidate threw away a lecture that was already playing.
  bool _hasInitialized = false;

  void Function(Duration position, Duration duration)? onPositionChanged;
  void Function(bool isPlaying)? onPlayingStateChanged;
  void Function(bool isBuffering)? onBufferingStateChanged;
  void Function()? onCompleted;
  void Function(bool visible)? onControlsVisibilityChanged;

  /// Called for an exception raised after the source was initialized.
  void Function()? onPlaybackError;

  /// Called when the player seeks (a stall right after it is not a weak connection).
  void Function()? onSeek;

  Map<String, String>? _headers;

  BetterPlayerController? get controller => _controller;
  get videoPlayerController => _controller?.videoPlayerController;
  bool get isRetrying => _isRetrying;

  /// Whether the current data source already reached `initialized`.
  bool get hasInitialized => _hasInitialized;

  Duration get currentPosition => _currentPosition;
  Duration get totalDuration => _totalDuration;
  bool get isPlaying => _isPlaying;
  bool get isBuffering => _isBuffering;
  bool get isCompleted => _isCompleted;

  void setRetrying(bool value) => _isRetrying = value;

  /// Holds the screen on while a lecture plays.
  ///
  /// Nothing kept the device awake on this screen, so the phone's own display
  /// timeout — often a minute — blanked the screen mid-lecture even though the
  /// video was running. How long the screen is held is the dashboard's
  /// `sleep_per_minute` setting; [ScreenAwakeController] owns the countdown and
  /// calls back here only when the wakelock actually has to change.
  /// When the window elapses the student is asked whether they are still
  /// watching; if nobody answers the lecture is paused, so the phone is not
  /// left playing to a dark screen.
  late final ScreenAwakeController _screenAwake = ScreenAwakeController(
    setAwake: _toggleWakelock,
    timeout: () => VideoSettingsService().screenAwakeTimeout,
    onExpired: _pauseForScreenSleep,
  );

  /// The dashboard value can land after a lecture is already playing; the
  /// countdown then starts against it instead of never running at all.
  late final VoidCallback _onVideoSettingsChanged = _screenAwake.timeoutChanged;

  bool _screenAwakeListenerAttached = false;

  void _attachVideoSettingsListener() {
    if (_screenAwakeListenerAttached) return;
    _screenAwakeListenerAttached = true;
    VideoSettingsService().addListener(_onVideoSettingsChanged);
  }

  void _detachVideoSettingsListener() {
    if (!_screenAwakeListenerAttached) return;
    _screenAwakeListenerAttached = false;
    VideoSettingsService().removeListener(_onVideoSettingsChanged);
  }

  /// Seconds left on the "still watching?" notice, `null` while it is hidden.
  ValueListenable<int?> get stillWatchingPrompt =>
      _screenAwake.promptSecondsLeft;

  /// How long the notice stays up before the video pauses.
  Duration get stillWatchingPromptDuration => _screenAwake.promptDuration;

  /// The student answered the notice: keep playing and start a new window.
  void stillWatching() => _screenAwake.stillWatching();

  /// Bumped each time the notice ran out and the lecture was paused, so the
  /// player on screen can bring its controls (and the play button) back up.
  final ValueNotifier<int> sleepPauses = ValueNotifier<int>(0);

  void _pauseForScreenSleep() {
    try {
      _controller?.pause();
    } catch (e) {
      debugPrint('[VideoControllerHandler] pause on screen sleep failed');
    }
    sleepPauses.value++;
  }

  void _toggleWakelock(bool value) {
    WakelockPlus.toggle(enable: value).catchError((Object error) {
      debugPrint('[VideoControllerHandler] wakelock toggle failed');
    });
  }

  /// How long to wait for a source before trying the next candidate.
  ///
  /// 90s meant a dead URL held the student on a spinner for a minute and a
  /// half before the fallback was even attempted.
  static const Duration _initTimeout = Duration(seconds: 20);

  Future<bool> checkConnectivity() async {
    final result = await Connectivity().checkConnectivity();
    return result.any((r) => r != ConnectivityResult.none);
  }

  Future<void> dispose() async {
    // Cleared first: the screen is going away, so nothing the teardown emits
    // may reach a callback that would call setState on it.
    onPositionChanged = null;
    onPlayingStateChanged = null;
    onBufferingStateChanged = null;
    onCompleted = null;
    onControlsVisibilityChanged = null;
    onPlaybackError = null;

    // A build still waiting for the old player to go must not create one now.
    _builds.invalidate();
    await _releaseController();
  }

  /// Tears the current player down but keeps the screen's callbacks.
  ///
  /// Building a source used to go through [dispose], which cleared them — and
  /// the screen assigns them *before* it asks for a source, so every one of
  /// them (`onCompleted`, which saves the student's progress, among them) was
  /// silently null for the whole of playback.
  Future<void> _releaseController() async {
    _initTimeoutTimer?.cancel();
    _initTimeoutTimer = null;
    _detachVideoSettingsListener();
    _screenAwake.playbackStopped();
    _hasInitialized = false;

    final pending = _pendingInit;
    _pendingInit = null;
    if (pending != null && !pending.isCompleted) pending.complete(null);

    final ctrl = _controller;
    _controller = null;
    if (ctrl != null) {
      CaptureMediaGuard.detach(ctrl);
      try {
        if (ctrl.isVideoInitialized() ?? false) await ctrl.pause();
      } catch (_) {}
      // The configuration sets `autoDispose: false` (the fullscreen route
      // shares this controller, and its BetterPlayer widget disposes the
      // controller it was given), and in that mode a plain `dispose()` returns
      // without doing anything. So every rebuild — a slow start, the next
      // candidate, a stall recovery, a retry, leaving the lesson — left the
      // native player alive. One still loading went on to start by itself
      // (autoPlay): students heard the lecture two or three times at once,
      // and the players split the connection until the video stalled.
      try {
        ctrl.dispose(forceDispose: true);
      } catch (_) {}
    }
  }

  BetterPlayerConfiguration _buildConfiguration({bool autoPlay = true}) {
    return BetterPlayerConfiguration(
      autoPlay: autoPlay,
      looping: false,
      aspectRatio: 16 / 9,
      fit: BoxFit.contain,
      autoDispose: false,
      handleLifecycle: false,
      showPlaceholderUntilPlay: false,
      placeholderOnTop: false,
      placeholder: const SizedBox.shrink(),
      controlsConfiguration: const BetterPlayerControlsConfiguration(
        // The app draws its own chrome (LearnooVideoControls) so the player
        // matches the website's control bar instead of the packaged one.
        showControls: false,
        showControlsOnInitialize: false,
        controlsHideTime: Duration(milliseconds: 500),
        enablePlayPause: true,
        enableFullscreen: false,
        enableMute: false,
        enableProgressBar: true,
        enableProgressBarDrag: true,
        enableSkips: false,
        enableAudioTracks: false,
        enableSubtitles: false,
        enableQualities: true,
        progressBarPlayedColor: Color(0xFF3451E5),
        progressBarHandleColor: Color(0xFF3451E5),
        controlBarColor: Colors.black54,
      ),
      errorBuilder: (context, errorMessage) {
        final errorType = VideoErrorMapper.mapError(errorMessage ?? '');
        final userMessage = VideoErrorMapper.getUserMessage(
          errorType,
          'course.something_went_wrong',
        );
        return Center(
          child: Text(userMessage, style: const TextStyle(color: Colors.white)),
        );
      },
    );
  }

  Future<BetterPlayerController?> initializeFromFile({
    required File videoFile,
    required VoidCallback onError,
    required VoidCallback onBufferingStart,
    required VoidCallback onBufferingEnd,
    required VoidCallback onTimeout,
  }) async {
    final build = _builds.begin();
    await _releaseController();
    if (!_builds.isCurrent(build)) return null;

    final dataSource = BetterPlayerDataSource(
      BetterPlayerDataSourceType.file,
      videoFile.path,
    );

    final controller = BetterPlayerController(_buildConfiguration());
    _controller = controller;
    CaptureMediaGuard.attachBetterPlayer(controller);

    final completer = Completer<BetterPlayerController?>();
    _pendingInit = completer;
    // A failing player sends its error several times in a row; each one used
    // to start its own rebuild.
    var failureReported = false;

    _initTimeoutTimer = Timer(_initTimeout, () {
      if (!identical(_controller, controller)) return;
      if (!completer.isCompleted) {
        onTimeout();
        completer.complete(null);
      }
    });

    controller.addEventsListener((event) {
      // Only the current player may drive the screen: a replaced one that
      // still sends an exception would otherwise start another rebuild.
      if (!identical(_controller, controller)) return;
      switch (event.betterPlayerEventType) {
        case BetterPlayerEventType.initialized:
          _initTimeoutTimer?.cancel();
          _totalDuration =
              _controller?.videoPlayerController?.value.duration ??
              Duration.zero;
          onPositionChanged?.call(Duration.zero, _totalDuration);
          if (!completer.isCompleted) completer.complete(_controller);
          break;
        case BetterPlayerEventType.exception:
          if (failureReported) break;
          failureReported = true;
          _initTimeoutTimer?.cancel();
          onError();
          if (!completer.isCompleted) completer.complete(null);
          break;
        case BetterPlayerEventType.bufferingStart:
          onBufferingStart();
          break;
        case BetterPlayerEventType.bufferingEnd:
          onBufferingEnd();
          break;
        case BetterPlayerEventType.play:
          _isPlaying = true;
          _attachVideoSettingsListener();
          _screenAwake.playbackStarted();
          onPlayingStateChanged?.call(true);
          break;
        case BetterPlayerEventType.seekTo:
          _screenAwake.userActivity();
          onSeek?.call();
          break;
        case BetterPlayerEventType.progress:
          _currentPosition =
              _controller?.videoPlayerController?.value.position ??
              Duration.zero;
          _totalDuration =
              _controller?.videoPlayerController?.value.duration ??
              _totalDuration;
          onPositionChanged?.call(_currentPosition, _totalDuration);
          break;
        case BetterPlayerEventType.pause:
          _isPlaying = false;
          _screenAwake.playbackStopped();
          onPlayingStateChanged?.call(false);
          break;
        case BetterPlayerEventType.finished:
          _isCompleted = true;
          _screenAwake.playbackStopped();
          onCompleted?.call();
          break;
        case BetterPlayerEventType.controlsVisible:
          debugPrint("[VideoControllerHandler] controlsVisible event received");
          _screenAwake.userActivity();
          onControlsVisibilityChanged?.call(true);
          break;
        case BetterPlayerEventType.controlsHiddenEnd:
          debugPrint(
            "[VideoControllerHandler] controlsHiddenEnd event received",
          );
          onControlsVisibilityChanged?.call(false);
          break;
        default:
          break;
      }
    });

    // Not awaited: a player released while loading never finishes setting
    // up, and the caller must still get its answer (null) from the release.
    unawaited(
      controller.setupDataSource(dataSource).catchError((Object _) {
        if (!identical(_controller, controller)) return;
        _initTimeoutTimer?.cancel();
        if (!completer.isCompleted && !failureReported) {
          failureReported = true;
          onError();
          completer.complete(null);
        }
      }),
    );

    return completer.future;
  }

  BetterPlayerDataSource _networkSource(
    String videoUrl,
    Map<String, String>? headers,
  ) {
    final isHls =
        videoUrl.toLowerCase().contains('.m3u8') ||
        videoUrl.toLowerCase().contains('/hls/');

    return BetterPlayerDataSource(
      BetterPlayerDataSourceType.network,
      videoUrl,
      headers: headers,
      videoFormat: isHls
          ? BetterPlayerVideoFormat.hls
          : BetterPlayerVideoFormat.other,
      // Tracks feed the quality menu; the master playlist is parsed in the
      // background and does not hold up the first frame. Subtitles are never
      // shown, so skip fetching and parsing their segments.
      useAsmsTracks: isHls,
      useAsmsSubtitles: false,
      // ExoPlayer's defaults fill a 25s buffer and wait for 3s of media before
      // the first frame, which is why the app sat on a spinner for several
      // seconds where the website — hls.js, which starts on the first
      // fragment — began playing almost immediately. These bring the start
      // threshold down to roughly one segment while still keeping a healthy
      // buffer running ahead once playback is under way.
      bufferingConfiguration: const BetterPlayerBufferingConfiguration(
        minBufferMs: 8000,
        maxBufferMs: 60000,
        bufferForPlaybackMs: 800,
        bufferForPlaybackAfterRebufferMs: 2000,
      ),
      // Never for HLS: this cache keys by the full link and never asks the
      // server again, so a reopened lesson replayed an old playlist and key —
      // segment links that had expired (403) or, after the lesson was pointed
      // at another video, segments under another key — and the player failed
      // around the end of what was cached ("restarts at 15s" / "closes").
      // Segment links change with every playlist anyway, so HLS lost nothing.
      //
      // Android only: on iOS the plugin routes a cached HLS stream through a
      // local reverse proxy that drops the Authorization header (so the
      // AES key request fails and every candidate has to error out first),
      // and a cached MP4 goes through a resource loader that fetches
      // sequentially. AVPlayer's own HTTP stack starts faster on both.
      cacheConfiguration: BetterPlayerCacheConfiguration(
        useCache: !Platform.isIOS && !isHls,
        maxCacheSize: 300 * 1024 * 1024,
        maxCacheFileSize: 50 * 1024 * 1024,
        preCacheSize: 5 * 1024 * 1024,
      ),
    );
  }

  /// Plays [videoUrl] in the same player from the same second (the iPhone's
  /// way to change quality: a playlist with the picked copy only). The player
  /// stays the same, so full screen and the watch session carry on.
  Future<void> switchSource(String videoUrl) async {
    final controller = _controller;
    if (controller == null) return;
    final position =
        controller.videoPlayerController?.value.position ?? _currentPosition;
    final playing = controller.isPlaying() ?? false;
    try {
      await controller.setupDataSource(_networkSource(videoUrl, _headers));
      if (!identical(_controller, controller)) return;
      await controller.seekTo(position);
      if (playing) {
        await controller.play();
      } else {
        await controller.pause();
      }
    } catch (e) {
      debugPrint('[VideoHandler] Switching the source failed: $e');
    }
  }

  Future<BetterPlayerController?> initialize({
    required String videoUrl,
    required VoidCallback onError,
    required VoidCallback onBufferingStart,
    required VoidCallback onBufferingEnd,
    required VoidCallback onTimeout,
    Map<String, String>? headers,
    bool autoPlay = true,
  }) async {
    final build = _builds.begin();
    await _releaseController();
    if (!_builds.isCurrent(build)) return null;

    _headers = headers;
    final dataSource = _networkSource(videoUrl, headers);

    final controller = BetterPlayerController(
      _buildConfiguration(autoPlay: autoPlay),
    );
    _controller = controller;
    CaptureMediaGuard.attachBetterPlayer(controller);

    final completer = Completer<BetterPlayerController?>();
    _pendingInit = completer;
    // A failing player sends its error several times in a row; each one used
    // to start its own rebuild.
    var failureReported = false;

    _initTimeoutTimer = Timer(_initTimeout, () {
      if (!identical(_controller, controller)) return;
      if (!completer.isCompleted) {
        onTimeout();
        completer.complete(null);
      }
    });

    controller.addEventsListener((event) {
      // Only the current player may drive the screen: a replaced one that
      // still sends an exception would otherwise start another rebuild.
      if (!identical(_controller, controller)) return;
      switch (event.betterPlayerEventType) {
        case BetterPlayerEventType.initialized:
          _initTimeoutTimer?.cancel();
          _hasInitialized = true;
          _totalDuration =
              _controller?.videoPlayerController?.value.duration ??
              Duration.zero;
          onPositionChanged?.call(Duration.zero, _totalDuration);
          if (!completer.isCompleted) completer.complete(_controller);
          break;
        case BetterPlayerEventType.exception:
          if (failureReported) break;
          failureReported = true;
          _initTimeoutTimer?.cancel();
          if (_hasInitialized && onPlaybackError != null) {
            // The source was good enough to start: this is a stall or a lost
            // connection, so recover on the same URL instead of walking to
            // the next candidate from position zero.
            onPlaybackError!.call();
          } else {
            onError();
          }
          if (!completer.isCompleted) completer.complete(null);
          break;
        case BetterPlayerEventType.bufferingStart:
          onBufferingStart();
          break;
        case BetterPlayerEventType.bufferingEnd:
          onBufferingEnd();
          break;
        case BetterPlayerEventType.play:
          // Only the wakelock is driven from here: `_isPlaying` and
          // `onPlayingStateChanged` stay as they were for streamed playback.
          _attachVideoSettingsListener();
          _screenAwake.playbackStarted();
          break;
        case BetterPlayerEventType.seekTo:
          _screenAwake.userActivity();
          onSeek?.call();
          break;
        case BetterPlayerEventType.progress:
          _currentPosition =
              _controller?.videoPlayerController?.value.position ??
              Duration.zero;
          _totalDuration =
              _controller?.videoPlayerController?.value.duration ??
              _totalDuration;
          onPositionChanged?.call(_currentPosition, _totalDuration);
          break;
        case BetterPlayerEventType.pause:
          _isPlaying = false;
          _screenAwake.playbackStopped();
          onPlayingStateChanged?.call(false);
          break;
        case BetterPlayerEventType.finished:
          _isCompleted = true;
          _screenAwake.playbackStopped();
          onCompleted?.call();
          break;
        case BetterPlayerEventType.controlsVisible:
          _screenAwake.userActivity();
          onControlsVisibilityChanged?.call(true);
          break;
        case BetterPlayerEventType.controlsHiddenEnd:
          onControlsVisibilityChanged?.call(false);
          break;
        default:
          break;
      }
    });

    // Not awaited: a player released while loading never finishes setting
    // up, and the caller must still get its answer (null) from the release.
    unawaited(
      controller.setupDataSource(dataSource).catchError((Object _) {
        if (!identical(_controller, controller)) return;
        _initTimeoutTimer?.cancel();
        if (!completer.isCompleted && !failureReported) {
          failureReported = true;
          onError();
          completer.complete(null);
        }
      }),
    );

    return completer.future;
  }
}

class LectureDetailScreen extends StatefulWidget {
  final String lectureId;
  final String lectureTitle;
  final String chapterId;
  final String chapterTitle;
  final String courseId;

  /// Path to the encrypted download. Its presence is what puts the screen into
  /// offline mode; the decryption key is never passed around, it is derived
  /// inside [EncryptedVideoService] from the platform keystore.
  final String? offlineVideoPath;

  final int initialPosition;
  final int? maxViews;

  /// Course lock state as the caller knows it (the web's `courseIsLocked`).
  /// `null` means unknown: the screen then reads enrolment from
  /// [StudentScopeService], treating an unavailable scope as locked.
  final bool? courseLocked;

  const LectureDetailScreen({
    super.key,
    required this.lectureId,
    required this.lectureTitle,
    required this.chapterId,
    required this.chapterTitle,
    required this.courseId,
    this.offlineVideoPath,
    this.initialPosition = 0,
    this.maxViews,
    this.courseLocked,
  });

  @override
  State<LectureDetailScreen> createState() => _LectureDetailScreenState();
}

class _LectureDetailScreenState extends State<LectureDetailScreen>
    with WidgetsBindingObserver {
  final _chapterRepository = ChapterRepository();
  final _discussionRepository = DiscussionRepository();
  final _permissionService = AttachmentPermissionService();
  final _featureManager = FeatureManager();
  final _authRepository = AuthRepository();
  final _videoHandler = VideoControllerHandler();
  final _offlineViewService = OfflineViewService();
  final _encryptedVideoService = EncryptedVideoService();

  BetterPlayerController? get _betterPlayerController =>
      _videoHandler.controller;
  get _videoController => _videoHandler.videoPlayerController;

  /// Counting, as on the website: the app reports watching and the server
  /// decides when a view counts (see [ServerWatchSession]). A downloaded copy
  /// played offline, or an opening whose watch state did not load, runs the
  /// same session against this device instead ([_watchIsLocal]).
  ServerWatchSession? _serverWatch;

  /// [_serverWatch] is answered by this device ([LocalWatchBackend]), not by
  /// the server.
  bool _watchIsLocal = false;

  /// The server's last word on each lesson's views, for offline playback.
  final _watchRules = ChapterWatchRulesStore();

  /// Resolves to whether [_serverWatch] loaded its state from the server.
  Future<bool>? _serverWatchReady;
  ChapterAudioWatermarkService? _audioWatermarkService;

  final _frameCapture = VideoFrameCaptureService();

  /// Wraps the player so the capture service can rasterise it (level 2).
  final GlobalKey _playerBoundaryKey = GlobalKey();

  /// Frame snapshotted when the student tapped "ask about this moment",
  /// attached to the next comment they post. Mirrors the web's
  /// `composerFrameFile`.
  File? _momentFrame;

  /// The moment the frame belongs to, so the comment anchors to the instant
  /// the student asked about rather than wherever the video has since reached.
  int? _momentSeconds;

  bool _isCapturingMoment = false;

  /// Set when the student dismisses the attached frame.
  bool _momentFrameDismissed = false;

  String _userId = '';
  String _studentCode = '';
  String _phoneNumber = '';

  int _lastSavedWatchedSeconds = -1;

  /// Identifies this opening of the lesson to the server, which counts each
  /// key once: the same opening re-sent (a timeout, the offline queue) can
  /// never cost a second view. A reload of the lesson (after an activation
  /// code) is a new opening and takes a new key — with the old one the
  /// server, which had already counted it, would give the next view free.
  String _viewKey = OfflineViewService.newViewKey();

  bool _isLoadingChapter = true;
  bool _isLoadingDiscussions = false;
  bool _isOfflineMode = false;
  Map<String, dynamic>? _chapterData;

  bool _isLocked = true;
  bool _canWatch = false;
  bool _isActivated = false;

  /// The server's reason for refusing this chapter, e.g. `activation_required`.
  String? _watchAccessState;

  /// Views this device counted and the server has not received yet (the
  /// offline queue, a downloaded copy) used the lesson up. The only lock by
  /// views the app decides itself; everything else is the server's answer.
  bool _lockedByDeviceViews = false;

  /// Scheduled, unpublished or still-processing lessons: no activation code
  /// can open them, so they must not show the activation prompt.
  bool get _isNotAvailableYet => const {
    'not_published',
    'outside_schedule',
    'video_not_ready',
  }.contains(_watchAccessState);

  /// Whether the owning course is locked for this student; drives the web's
  /// chapter access helpers (PDF visibility, PDF-only detection).
  bool _courseLocked = true;
  late int _maxViews;
  int _currentViews = 0;
  int _viewByMinute = 0;
  String _videoUrl = '';
  List<String> _videoCandidates = [];
  int _candidateIndex = 0;

  /// Where the next player build should resume from, when it is not the
  /// position the screen was opened at (a mid-stream recovery).
  Duration? _pendingResumePosition;

  /// The decrypted copy this screen plays a downloaded lesson from; deleted
  /// with the screen ([EncryptedVideoService.deletePlaybackCopies]).
  String? _offlinePlaybackPath;

  /// Mid-stream failures recovered on the current source, so a stream that
  /// keeps dying cannot loop forever.
  int _playbackRecoveries = 0;
  static const int _maxPlaybackRecoveries = 2;

  /// Recoveries further apart than this are separate stalls, not one stream
  /// that keeps dying, so the count starts again.
  static const Duration _playbackRecoveryWindow = Duration(minutes: 2);
  DateTime? _lastPlaybackRecoveryAt;

  /// Where the last rebuild resumed, until playback passes it.
  Duration? _recoveryResumeTarget;

  /// Only the newest request to build the player goes through; see
  /// [_initializeVideoPlayer].
  final LatestCallGuard _playerBuilds = LatestCallGuard();

  /// The server's "where the student stopped" is used once per opening.
  bool _serverResumeApplied = false;

  String _duration = '00:00';
  List<dynamic> _attachments = [];
  List<dynamic> _quizzes = [];
  List<dynamic> _discussions = [];

  bool _isPlaying = false;
  double _progress = 0.0;
  String _currentTime = '00:00';
  String _totalTime = '00:00';
  bool _offlineViewServiceInitialized = false;
  Duration _lastPosition = Duration.zero;
  bool _wasPlaying = false;

  bool _isVideoLoading = false;
  bool _isBuffering = false;
  bool _hasVideoError = false;
  VideoErrorType _videoErrorType = VideoErrorType.unknown;
  bool _isRetrying = false;
  bool _isEmulator = false;
  int _retryCount = 0;
  static const int _maxRetries = 3;
  static const List<int> _retryDelays = [1000, 3000, 5000];

  bool _isInFullScreen = false;

  // Playback speed, the sleep timer and quality now live in
  // LearnooVideoControls, which owns the settings sheet.

  bool _showControls = false;
  Timer? _hideControlsTimer;

  bool _hasSlowInternet = false;
  DateTime? _bufferingStartTime;
  Timer? _bufferingTimer;
  static const Duration _slowInternetThreshold = Duration(seconds: 8);

  bool _showDiscussionPanel = false;
  String _discussionTab = 'all';
  // "All discussions" only reads; asking (comment / voice) is from "Ask here".
  bool _discussionBrowse = false;
  String? _focusDiscussionId;
  final _commentController = TextEditingController();
  final _commentFocusNode = FocusNode();

  final _audioRecorder = AudioRecorder();
  final _audioPlayer = AudioPlayer();
  final _recordedPlayer = AudioPlayer();
  bool _isRecording = false;
  String? _recordedPath;
  Duration _recordDuration = Duration.zero;
  Timer? _recordingTimer;

  final _recordedPosition = ValueNotifier<Duration>(Duration.zero);
  final _recordedTotalDuration = ValueNotifier<Duration>(Duration.zero);
  StreamSubscription<RecordState>? _recordSub;
  StreamSubscription<Duration>? _recordedPositionSub;
  StreamSubscription<Duration>? _recordedDurationSub;

  String? _currentlyPlayingUrl;
  final _listAudioPosition = ValueNotifier<Duration>(Duration.zero);
  final _listAudioDuration = ValueNotifier<Duration>(Duration.zero);
  StreamSubscription<Duration>? _listPositionSub;
  StreamSubscription<Duration>? _listDurationSub;

  String? _errorMessage;

  String? _selectedPdfUrl;
  String? _selectedPdfTitle;
  String? _localPdfPath;
  bool _isPdfLoading = false;

  bool _wasVideoPlayingBeforePdf = false;

  // PDF annotation state — mirrors PdfReviewerScreen
  final _pdfViewerController = PdfViewerController();
  final _pdfViewerKey = GlobalKey<SfPdfViewerState>();
  final _annotationManager = PdfAnnotationManager();
  AnnotationMode _currentAnnotationMode = AnnotationMode.none;
  bool _showAnnotationToolbar = false;
  List<AnnotationPoint> _currentStrokePoints = [];
  int _pdfCurrentPage = 0;
  int _pdfPageCount = 0;
  double _pdfZoomLevel = 1.0;
  static const List<Color> _annotationColors = [
    Colors.red,
    Colors.blue,
    Colors.green,
    Colors.yellow,
    Colors.purple,
    Colors.orange,
    Colors.black,
  ];

  ValueNotifier<EncryptedDownloadProgress>? _downloadProgressNotifier;
  bool _isDownloaded = false;
  bool _isDownloading = false;

  /// The URL the running download is keyed on, which is not always the URL the
  /// player is currently using.
  String? _activeDownloadUrl;

  bool _videoListenerAdded = false;
  bool _isOnline = true;

  Future<void> _loadUserData() async {
    final result = await _authRepository.getProfile();
    if (!mounted) return;
    if (result['success'] && mounted) {
      final userId = result['data']['id']?.toString() ?? '';
      final attributes = result['data']['attributes'];
      final studentCode = attributes?['student_code']?.toString() ?? '';
      final phoneNumber = attributes?['phone']?.toString() ?? '';
      setState(() {
        _userId = userId;
        _studentCode = studentCode;
        _phoneNumber = phoneNumber;
      });
    } else {
      // API failed or offline - use cached watermark data
      final cachedData = _authRepository.getCachedWatermarkData();
      if (mounted) {
        setState(() {
          _studentCode = cachedData['student_code'] ?? '';
          _phoneNumber = cachedData['phone'] ?? '';
        });
        debugPrint(
          '[LectureDetail] Using cached watermark data: studentCode=$_studentCode, phone=$_phoneNumber',
        );
      }
    }
  }

  Future<void> _detectEmulator() async {
    try {
      if (Platform.isAndroid) {
        final deviceInfo = DeviceInfoPlugin();
        final androidInfo = await deviceInfo.androidInfo;
        final device = androidInfo.device.toLowerCase();
        final model = androidInfo.model.toLowerCase();

        // Brand alone is not a signal: every real Pixel reports "google".
        final isEmulator =
            !androidInfo.isPhysicalDevice ||
            device.contains('emulator') ||
            device.contains('simulator') ||
            model.contains('emulator');

        if (isEmulator && mounted) {
          setState(() => _isEmulator = true);
          debugPrint(
            '[LectureDetail] Emulator detected - DRM video may not display',
          );
        }
      }
    } catch (e) {
      debugPrint('[LectureDetail] Error detecting emulator: $e');
    }
  }

  /// The watermark line for this chapter, built the same way as on the web.
  ///
  /// Previously this joined the code and phone with " | " and returned null
  /// when neither toggle was on, so a platform watermarking with custom text
  /// got no watermark at all in the app.
  String? get _watermarkText {
    final config = _featureManager.resolveWatermarkConfig('chapters');
    final text = buildWatermarkText(
      config: config,
      studentCode: _studentCode,
      phone: _phoneNumber,
    );
    return text.trim().isEmpty ? null : text;
  }

  Future<void> _initAudioWatermark() async {
    _audioWatermarkService = ChapterAudioWatermarkService();
    await _audioWatermarkService!.init();
    if (!mounted) return;
    await _audioWatermarkService!.loadConfiguration();
  }

  @override
  void initState() {
    super.initState();
    // No limit from the caller means unlimited (0), as on the website. This
    // used to fall back to 5 and lock lessons that have no limit at all.
    _maxViews = normalizedMaxViews(widget.maxViews);
    WidgetsBinding.instance.addObserver(this);
    // The "still watching?" notice ran out and paused the lecture: bring the
    // controls up so the play button is right there.
    _videoHandler.sleepPauses.addListener(_revealControls);
    _detectEmulator();
    _loadUserData();
    // Opening a lecture is the moment the screen-awake window matters, so a
    // stale value is refreshed here too; [VideoSettingsService] caches it and
    // notifies the player, which starts its countdown against the new value
    // even if the lecture is already playing.
    unawaited(VideoSettingsService().refreshIfStale());
    _initAudioWatermark();
    _encryptedVideoService.loadDownloadedVideos();
    // Captures live in temp; drop yesterday's so they do not accumulate.
    _frameCapture.clearOldCaptures();

    if (widget.offlineVideoPath != null) {
      setState(() {
        _isOfflineMode = true;
        _isLocked = false;
        _canWatch = true;
        _isLoadingChapter = false;
        _videoUrl = 'offline';
      });
      _initializeOfflineVideo();
    } else {
      // The chapter payload already carries `discussions`, so one request
      // serves both; a second parallel GET /chapters/{id} only competed with
      // the video for the connection.
      _isLoadingDiscussions = true;
      _loadChapterDetails().whenComplete(() {
        if (mounted && _isLoadingDiscussions) {
          setState(() => _isLoadingDiscussions = false);
        }
      });
    }

    _recordSub = _audioRecorder.onStateChanged().listen((state) {});

    _recordedPositionSub = _recordedPlayer.onPositionChanged.listen((p) {
      _recordedPosition.value = p;
    });
    _recordedDurationSub = _recordedPlayer.onDurationChanged.listen((d) {
      _recordedTotalDuration.value = d;
    });
    _recordedPlayer.onPlayerComplete.listen((_) {
      _recordedPosition.value = Duration.zero;
    });

    _listPositionSub = _audioPlayer.onPositionChanged.listen((p) {
      _listAudioPosition.value = p;
    });
    _listDurationSub = _audioPlayer.onDurationChanged.listen((d) {
      _listAudioDuration.value = d;
    });
    _audioPlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _currentlyPlayingUrl = null);
      _listAudioPosition.value = Duration.zero;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _audioWatermarkService?.pause();
    } else if (state == AppLifecycleState.resumed) {
      _audioWatermarkService?.resume();
    }

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _saveProgressOnExit();
      // Timers may not run in the background: report what was watched now.
      unawaited(_serverWatch?.send());
    }

    // Only a real departure from the foreground stops playback.
    //
    // `inactive` is not one on iOS: UIKit reports it for every transient
    // interruption — the notification shade or Control Centre being dragged
    // down, a banner arriving, the app-switcher being peeked at, a system
    // alert — and returns straight to `resumed`. Pausing there is what made a
    // lecture "start and then cut out" a few seconds in on iPhone, with
    // nothing resuming it. The screen stays protected while inactive because
    // the native side blacks the window out (ScreenProtectionManager's
    // overlay on scene resign-active), not because the video is paused.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _betterPlayerController?.pause();
      _audioPlayer.pause();
      _recordedPlayer.pause();
    }
  }

  /// Starts the server-side count for this opening of the lesson. The state
  /// loads while the player starts; [_initializeVideoPlayer] waits for it.
  void _startServerWatch() {
    final chapterId = int.tryParse(widget.chapterId);
    if (_isOfflineMode || chapterId == null || _serverWatch != null) return;
    final appConfig = AppConfigService().config;
    final session = ServerWatchSession(
      // Owned by the server (app config `player`); 15 s each by default.
      heartbeatEvery: appConfig.heartbeatEvery,
      resumeMin: appConfig.resumeMinSeconds,
      loadState: () => _chapterRepository.getWatchState(chapterId),
      sendHeartbeat: (body) =>
          _chapterRepository.sendWatchHeartbeat(chapterId, body),
      onViews: (count, limit) {
        if (!mounted) return;
        setState(() {
          _currentViews = count;
          // The server's limit as it is: 0 means the lesson has none.
          _maxViews = normalizedMaxViews(limit);
        });
        unawaited(_rememberServerRules(count: count, limit: limit));
      },
      onDenied: _onServerWatchDenied,
    );
    _serverWatch = session;
    _serverWatchReady = session.load().then((ok) {
      if (!ok) {
        debugPrint(
          '[LectureDetail] watch-state unavailable; using on-device counting',
        );
      } else if (session.tracked) {
        unawaited(
          _rememberServerRules(
            count: session.count,
            limit: session.limit,
            thresholdSeconds: session.thresholdSeconds,
            percent: session.percent,
          ),
        );
      }
      return ok;
    });
  }

  /// The server refused this opening (views used up on another device, or
  /// access lost): stop here, as the website does.
  /// Whether the picked quality plays the video's best copy (480p) rather
  /// than the light one; on the iPhone it decides which playlist is loaded.
  bool _qualityHigh = true;

  /// The weak-connection offer: stalls in the last minute, a long one being
  /// timed, and whether the student said no for this lesson.
  final List<DateTime> _stalls = [];
  Timer? _longStallTimer;
  DateTime? _lastSeekAt;
  bool _weakNetworkDeclined = false;
  bool _weakNetworkShowing = false;

  /// On the iPhone the player cannot be held on one copy, so it loads a
  /// playlist holding the picked copy only (`only=high` / `only=low`, read by
  /// the server for the iPhone's media player only).
  String _playerUrl(String url) {
    if (!Platform.isIOS || !url.toLowerCase().contains('/hls/')) return url;
    final uri = Uri.parse(url);
    return uri.replace(queryParameters: {
      ...uri.queryParameters,
      'only': _qualityHigh ? 'high' : 'low',
    }).toString();
  }

  /// A quality was picked (menu, saved choice or the weak-connection offer).
  void _onQualityChosen(String id) {
    final high = isHighQualityId(id);
    if (high == _qualityHigh) return;
    _qualityHigh = high;
    _stalls.clear();
    if (Platform.isIOS && !_isOfflineMode && _videoUrl.isNotEmpty) {
      unawaited(_videoHandler.switchSource(_playerUrl(_videoUrl)));
    }
  }

  void _onBufferingStart() {
    setState(() => _isBuffering = true);
    _noteStall();
  }

  void _onBufferingEnd() {
    _longStallTimer?.cancel();
    setState(() => _isBuffering = false);
  }

  /// The picked quality keeps stopping to load (twice within a minute, or once
  /// for more than 3 s): offer the light copy. Not before the video first
  /// plays, not right after a seek, not when the light copy already plays,
  /// not for a video with a single copy, and once per lesson after a "no".
  void _noteStall() {
    if (_isOfflineMode || _weakNetworkDeclined || _weakNetworkShowing) return;
    if (!_qualityHigh) return;
    final controller = _betterPlayerController;
    if (controller == null) return;
    if (_videoHandler.currentPosition < const Duration(seconds: 2)) return;
    final seek = _lastSeekAt;
    final now = DateTime.now();
    if (seek != null && now.difference(seek) < const Duration(seconds: 3)) {
      return;
    }
    if (!hasSeveralCopies(videoQualityOptions(controller.betterPlayerAsmsTracks))) {
      return;
    }
    _stalls
      ..removeWhere((t) => now.difference(t) > const Duration(minutes: 1))
      ..add(now);
    if (_stalls.length >= 2) {
      unawaited(_offerLightQuality());
      return;
    }
    _longStallTimer?.cancel();
    _longStallTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _isBuffering) unawaited(_offerLightQuality());
    });
  }

  Future<void> _offerLightQuality() async {
    if (!mounted || _weakNetworkShowing || _weakNetworkDeclined) return;
    _weakNetworkShowing = true;
    _longStallTimer?.cancel();
    final lower = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('course.weak_network_title'.tr()),
        content: Text('course.weak_network_body'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('course.weak_network_keep'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('course.weak_network_lower'.tr()),
          ),
        ],
      ),
    );
    _weakNetworkShowing = false;
    _stalls.clear();
    if (!mounted) return;
    final controller = _betterPlayerController;
    if (lower == true && controller != null) {
      LearnooVideoControls.chooseQualityId(controller, '240p');
    } else {
      _weakNetworkDeclined = true;
    }
  }

  void _onServerWatchDenied(String state, String? message) {
    if (!mounted) return;
    // Take the player down as well. This used to only show a message: the
    // lesson went on playing behind it up to the point where a view counts.
    unawaited(_stopDeniedPlayback());
    final limitReached = state == 'view_limit_reached';
    final text = limitReached
        ? 'course.maximum_views_reached'.tr()
        : (message?.isNotEmpty == true
            ? message!
            : 'course.watch_not_allowed'.tr());
    setState(() {
      _canWatch = false;
      _watchAccessState = state;
      _errorMessage = text;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: const Color(0xFFFF4B4B),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  Future<void> _stopDeniedPlayback() async {
    // A build still on its way must not bring a player back.
    _playerBuilds.invalidate();
    _pendingResumePosition = null;
    await _releasePlayer();
    if (!mounted) return;
    setState(() {
      _isVideoLoading = false;
      _isBuffering = false;
      _isPlaying = false;
    });
  }

  /// Counts this opening's view without the server's watch endpoints — a
  /// downloaded lesson played offline, or an opening whose watch state did
  /// not load — by the same rule as everywhere else: the server's counting
  /// point, the question before a view is spent, one view per opening.
  ///
  /// [enforceLimit] is for offline playback, where this device is the only
  /// judge. Online the server refuses the view itself when none is left.
  Future<void> _attachLocalWatch(
    BetterPlayerController controller, {
    required int count,
    required int limit,
    required bool enforceLimit,
  }) async {
    if (_serverWatch == null || !_watchIsLocal) {
      ChapterWatchRules? rules;
      var percent = ChapterWatchRulesStore.defaultPercent;
      try {
        rules = await _watchRules.read(widget.chapterId);
        percent = await _watchRules.percent();
      } catch (e) {
        debugPrint('[LectureDetail] Watch rules unavailable: $e');
      }
      if (!mounted || !identical(_betterPlayerController, controller)) return;
      final thresholdSeconds = localThresholdSeconds(
        cachedThreshold: rules?.thresholdSeconds,
        viewByMinute: _viewByMinute,
        durationSeconds: _videoHandler.totalDuration.inSeconds,
        percent: percent,
      );
      final backend = LocalWatchBackend(
        count: count,
        limit: limit,
        thresholdSeconds: thresholdSeconds,
        enforceLimit: enforceLimit,
        recordView: () => _isOfflineMode
            ? _recordOfflineView(thresholdSeconds)
            : _recordViewOnServer(),
      );
      final session = ServerWatchSession(
        resumeMin: AppConfigService().config.resumeMinSeconds,
        loadState: backend.loadState,
        sendHeartbeat: backend.heartbeat,
        onViews: (count, _) {
          if (mounted) setState(() => _currentViews = count);
        },
        onDenied: _onServerWatchDenied,
      );
      _serverWatch?.dispose();
      _serverWatch = session;
      _watchIsLocal = true;
      _serverWatchReady = Future.value(true);
      await session.load();
      if (!mounted || !identical(_betterPlayerController, controller)) return;
      // The view meter appears now that there is a session to show.
      setState(() {});
      debugPrint(
        '[LectureDetail] Counting on this device: point ${thresholdSeconds}s, '
        'views $count/$limit',
      );
    }
    final session = _serverWatch!;
    if (enforceLimit && session.viewsExhausted) {
      _onServerWatchDenied('view_limit_reached', null);
      return;
    }
    session.attach(BetterPlayerWatchPlayback(controller));
  }

  /// A downloaded lesson reached its counting point with no server to tell:
  /// the view is queued under this opening's key and counts here until the
  /// queue delivers it.
  Future<LocalViewResult> _recordOfflineView(int thresholdSeconds) async {
    await _ensureOfflineViewInitialized();
    await _offlineViewService.incrementOfflineView(
      widget.chapterId,
      watchedMinutes: (thresholdSeconds / 60).ceil(),
      viewKey: _viewKey,
      courseId: widget.courseId,
    );
    await _encryptedVideoService.incrementViewCount(
      '${widget.courseId}_${widget.chapterId}',
    );
    return const LocalViewResult.counted();
  }

  /// The watch endpoints did not answer, so the view goes to
  /// `POST /chapter/{id}/view` under this opening's key.
  Future<LocalViewResult> _recordViewOnServer() async {
    final chapterId = int.tryParse(widget.chapterId);
    if (chapterId == null) return const LocalViewResult.counted();

    final result = await _chapterRepository.incrementViewCount(
      chapterId: chapterId,
      viewKey: _viewKey,
    );

    if (result['success'] == true) {
      // The server recorded the view: it must not also be queued, or it
      // would be sent a second time.
      final count = result['current_views'] as int?;
      try {
        if (count != null) {
          await _watchRules.remember(widget.chapterId, count: count);
        } else {
          await _watchRules.addCountedView(widget.chapterId);
        }
      } catch (_) {}
      return LocalViewResult.counted(count: count);
    }

    final status = result['statusCode'] as int?;
    if (status != null && SyncProcessors.isFinalViewResponse(status)) {
      // The server answered and refused (e.g. the limit was reached on
      // another device): nothing is queued and the lesson stops, as it does
      // when the server refuses a watch report.
      debugPrint(
        '[LectureDetail] View refused by the server: ${result['message']}',
      );
      return LocalViewResult.denied(
        state: result['watch_access_state']?.toString(),
        message: result['message']?.toString(),
      );
    }

    // No answer, or the server failed: the view may or may not have been
    // recorded. Queue it under this opening's key — the server ignores the
    // key if it already counted it.
    debugPrint(
      '[LectureDetail] View not confirmed (${result['message']}); queued for retry',
    );
    await _ensureOfflineViewInitialized();
    await _offlineViewService.incrementOfflineView(
      widget.chapterId,
      viewKey: _viewKey,
      courseId: widget.courseId,
    );
    return const LocalViewResult.counted();
  }

  /// Keeps what the server said about this lesson's views, for the times it
  /// is played without the server.
  Future<void> _rememberServerRules({
    int? count,
    int? limit,
    int? thresholdSeconds,
    int? percent,
  }) async {
    try {
      await _watchRules.remember(
        widget.chapterId,
        count: count,
        limit: limit,
        thresholdSeconds: thresholdSeconds,
        courseId: widget.courseId,
      );
      if (percent != null) await _watchRules.rememberPercent(percent);
    } catch (e) {
      debugPrint('[LectureDetail] Could not keep the watch rules: $e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _videoHandler.sleepPauses.removeListener(_revealControls);

    _videoHandler.onPositionChanged = null;
    _videoHandler.onPlayingStateChanged = null;
    _videoHandler.onBufferingStateChanged = null;
    _videoHandler.onCompleted = null;

    _longStallTimer?.cancel();
    _saveProgressOnExit();
    // Before the player goes: the last report reads its position.
    _serverWatch?.dispose();
    _audioWatermarkService?.dispose();
    _videoHandler.dispose();
    if (widget.offlineVideoPath != null) {
      unawaited(_encryptedVideoService.deletePlaybackCopies());
    }
    _commentController.dispose();
    _commentFocusNode.dispose();
    _recordingTimer?.cancel();
    _bufferingTimer?.cancel();
    _hideControlsTimer?.cancel();
    _recordSub?.cancel();
    _recordedPositionSub?.cancel();
    _recordedDurationSub?.cancel();
    _listPositionSub?.cancel();
    _listDurationSub?.cancel();
    _recordedPosition.dispose();
    _recordedTotalDuration.dispose();
    _listAudioPosition.dispose();
    _listAudioDuration.dispose();
    _audioRecorder.dispose();
    _audioPlayer.dispose();
    _recordedPlayer.dispose();
    // A running download goes on without this screen: only this screen's
    // listener goes, so coming back finds it (and its progress) again.
    final downloadNotifier = _downloadProgressNotifier;
    if (downloadNotifier != null) {
      downloadNotifier.removeListener(_onDownloadProgress);
      final videoId = '${widget.courseId}_${widget.chapterId}';
      if (_encryptedVideoService.activeDownloadUrl(videoId) == null) {
        _encryptedVideoService.disposeNotifier(
          _activeDownloadUrl ?? _videoUrl,
        );
      }
    }
    if (_isOfflineMode) _cleanupTempOfflineVideo();
    super.dispose();
  }

  Future<void> _cleanupTempOfflineVideo() async {
    try {
      final tempDir = await getTemporaryDirectory();
      final tempFile = File(
        '${tempDir.path}/offline_video_${widget.chapterId}.mp4',
      );
      if (await tempFile.exists()) await tempFile.delete();
    } catch (e) {
      debugPrint('Error cleaning up temp offline video: $e');
    }
  }

  void _saveProgressOnExit() {
    if (_isLocked || !_canWatch) return;

    final currentPosition = _videoHandler.currentPosition.inSeconds;
    final totalDuration = _videoHandler.totalDuration.inSeconds;
    final isCompleted =
        _videoHandler.isCompleted ||
        (totalDuration > 0 && currentPosition >= totalDuration - 5);

    if (widget.lectureId.isEmpty || totalDuration <= 0) return;
    // A player that has only just started (or was just rebuilt) is still at
    // the first seconds; saving that wiped the place to resume from.
    if (currentPosition < minSavedProgressSeconds && !isCompleted) return;

    // Saved per chapter, the shape `POST /v1/user-progress` accepts and the
    // website's "continue watching" reads: where the student stopped. (It used
    // to send the seconds counted toward a view, which stop growing once the
    // view counts and overwrote the position the server's heartbeat saved.)
    final chapterIdInt = int.tryParse(widget.chapterId) ?? 0;
    if (chapterIdInt > 0 &&
        (currentPosition != _lastSavedWatchedSeconds || isCompleted)) {
      _lastSavedWatchedSeconds = currentPosition;
      _chapterRepository
          .updateUserProgress(
            chapterId: chapterIdInt,
            progressSeconds: currentPosition,
            isCompleted: isCompleted,
          )
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () => {'success': false, 'timeout': true},
          )
          .catchError((e) => {'success': false, 'error': e.toString()});
    }
  }

  void _checkDownloadStatus() {
    final videoId = '${widget.courseId}_${widget.chapterId}';
    final isDownloaded = _encryptedVideoService.isVideoDownloaded(videoId);
    if (mounted) setState(() => _isDownloaded = isDownloaded);
    if (!isDownloaded) _attachRunningDownload(videoId);
  }

  /// Follows the download of this lesson that is still running from an
  /// earlier visit, instead of offering to start a second one.
  bool _attachRunningDownload(String videoId) {
    final runningUrl = _encryptedVideoService.activeDownloadUrl(videoId);
    if (runningUrl == null) return false;
    if (_downloadProgressNotifier != null && _activeDownloadUrl == runningUrl) {
      return true;
    }
    _downloadProgressNotifier?.removeListener(_onDownloadProgress);
    _activeDownloadUrl = runningUrl;
    _downloadProgressNotifier = _encryptedVideoService.getProgressNotifier(
      runningUrl,
      EncryptedVideoService.storageFileName(videoId),
    )..addListener(_onDownloadProgress);
    if (mounted) setState(() => _isDownloading = true);
    return true;
  }

  void _onDownloadProgress() {
    final notifier = _downloadProgressNotifier;
    if (notifier == null || !mounted) return;
    final progress = notifier.value;
    if (progress.status == EncryptedDownloadStatus.completed) {
      setState(() {
        _isDownloaded = true;
        _isDownloading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('course.video_downloaded'.tr()),
          backgroundColor: const Color(0xFF2DBC77),
        ),
      );
    } else if (progress.status == EncryptedDownloadStatus.failed) {
      setState(() => _isDownloading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            progress.errorMessage ?? 'course.download_failed'.tr(),
          ),
          backgroundColor: const Color(0xFFFF4B4B),
        ),
      );
    } else if (progress.status == EncryptedDownloadStatus.cancelled) {
      setState(() => _isDownloading = false);
    }
  }

  Future<void> _downloadVideo() async {
    if (!mounted) return;
    if (_isOfflineMode) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('course.video_already_downloaded'.tr()),
          backgroundColor: const Color(0xFF2DBC77),
        ),
      );
      return;
    }
    // A bare `return` here is what a student experiences as "the download
    // button does nothing": say which of the two reasons applies instead.
    if (_isLocked || !_canWatch) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('course.download_not_allowed'.tr()),
          backgroundColor: const Color(0xFFFF4B4B),
        ),
      );
      return;
    }
    if (_videoUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('course.download_no_video'.tr()),
          backgroundColor: const Color(0xFFFF4B4B),
        ),
      );
      return;
    }

    final videoId = '${widget.courseId}_${widget.chapterId}';
    if (_encryptedVideoService.isVideoDownloaded(videoId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('course.video_already_downloaded'.tr()),
          backgroundColor: const Color(0xFF2DBC77),
        ),
      );
      return;
    }
    // Still downloading from an earlier visit: follow that one.
    if (_attachRunningDownload(videoId)) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('course.download_started'.tr()),
        backgroundColor: const Color(0xFF3451E5),
        duration: const Duration(seconds: 2),
      ),
    );

    String targetDownloadUrl = _videoUrl;
    for (final candidate in _videoCandidates) {
      final lower = candidate.toLowerCase();
      if (lower.endsWith('.mp4') ||
          lower.contains('.mp4?') ||
          (lower.contains('/storage/') && !lower.contains('/hls/'))) {
        targetDownloadUrl = candidate;
        break;
      }
    }

    final token = await _authRepository.getToken();
    final Map<String, String> headers = {
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      'Accept': '*/*',
    };

    // Remembered so cancelling targets the URL the download is actually keyed
    // on. It used to cancel `_videoUrl`, which the player's candidate fallback
    // can have moved on from, leaving the download running.
    _activeDownloadUrl = targetDownloadUrl;

    final fileName = EncryptedVideoService.storageFileName(videoId);
    _downloadProgressNotifier?.removeListener(_onDownloadProgress);
    _downloadProgressNotifier = _encryptedVideoService.getProgressNotifier(
      targetDownloadUrl,
      fileName,
    )..addListener(_onDownloadProgress);
    if (mounted) setState(() => _isDownloading = true);

    try {
      await _encryptedVideoService.downloadVideo(
        url: targetDownloadUrl,
        chapterId: widget.chapterId,
        chapterTitle: widget.chapterTitle,
        lectureTitle: widget.lectureTitle,
        courseId: widget.courseId,
        duration: _duration,
        currentViews: _currentViews,
        maxViews: _maxViews,
        headers: headers,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isDownloading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            // A translated reason, not a raw Dart exception the student cannot
            // read or act on.
            content: Text(
              EncryptedVideoService.describeDownloadFailure(
                e,
                sourceUrl: targetDownloadUrl,
              ),
            ),
            backgroundColor: const Color(0xFFFF4B4B),
          ),
        );
      }
    }
  }

  void _cancelDownload() {
    if (_isDownloading) {
      _encryptedVideoService.cancelDownload(_activeDownloadUrl ?? _videoUrl);
      setState(() => _isDownloading = false);
    }
  }

  Future<void> _loadDiscussions() async {
    if (widget.chapterId.isEmpty) return;
    setState(() => _isLoadingDiscussions = true);
    try {
      final result = await _chapterRepository.getChapterById(widget.chapterId);
      if (result['success'] && mounted) {
        final data = result['data'] ?? {};
        final attributes = data['attributes'] ?? {};
        setState(() {
          _discussions = (attributes['discussions'] as List<dynamic>?) ?? [];
          _isLoadingDiscussions = false;
        });
      } else if (mounted) {
        setState(() => _isLoadingDiscussions = false);
      }
    } catch (e) {
      if (mounted) setState(() => _isLoadingDiscussions = false);
    }
  }

  Future<void> _ensureOfflineViewInitialized() async {
    if (_offlineViewServiceInitialized) return;
    await _offlineViewService.initialize();
    _offlineViewServiceInitialized = true;
  }

  Future<void> _startRecording() async {
    try {
      final hasPermission = await _audioRecorder.hasPermission();
      if (hasPermission) {
        final directory = await getApplicationDocumentsDirectory();
        final path =
            '${directory.path}/recording_${DateTime.now().millisecondsSinceEpoch}.m4a';
        await _audioRecorder.start(const RecordConfig(), path: path);
        _recordingTimer?.cancel();
        setState(() {
          _isRecording = true;
          _recordedPath = null;
          _recordDuration = Duration.zero;
        });
        _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          setState(() {
            _recordDuration += const Duration(seconds: 1);
          });
        });
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('course.mic_permission_required'.tr())),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('course.error_msg'.tr(args: [e.toString()]))),
        );
      }
    }
  }

  Future<void> _stopRecording() async {
    try {
      _recordingTimer?.cancel();
      _recordingTimer = null;
      final path = await _audioRecorder.stop();
      setState(() {
        _isRecording = false;
        _recordedPath = path;
        // _recordDuration keeps its final value so it can be displayed
      });
    } catch (e) {
      debugPrint('Error stopping recording: $e');
    }
  }

  /// Snapshots the current frame so the next comment is anchored to it.
  ///
  /// The web takes this snapshot the instant "ask about this moment" is
  /// tapped, not at post time — otherwise the video keeps playing while the
  /// student types and the attached frame no longer shows what they asked
  /// about.
  Future<void> _captureMoment([int? specificMoment]) async {
    if (_isCapturingMoment) return;
    if (widget.chapterId.isEmpty) return;

    final moment = specificMoment ?? _videoHandler.currentPosition.inSeconds;
    setState(() {
      _isCapturingMoment = true;
      _momentSeconds = moment;
      _momentFrameDismissed = false;
    });

    // Pause so the frame the student sees is the frame they get.
    final wasPlaying = _isPlaying;
    if (wasPlaying) {
      try {
        _betterPlayerController?.pause();
      } catch (_) {}
    }

    File? frame;
    try {
      final token = await _authRepository.getToken();
      frame = await _frameCapture.capture(
        videoUrl: _videoUrl,
        positionSeconds: moment,
        chapterId: widget.chapterId,
        playerSnapshot: _betterPlayerController?.takeSnapshot,
        headers: {
          if (token != null) 'Authorization': 'Bearer $token',
          'Accept': 'application/json, text/plain, */*',
        },
        boundaryKey: _playerBoundaryKey,
        chapterTitle: widget.chapterTitle,
      );
    } catch (e) {
      debugPrint('[LectureDetail] moment capture failed: $e');
    }

    if (!mounted) return;
    setState(() {
      _momentFrame = frame;
      _isCapturingMoment = false;
      _discussionTab = 'comment';
    });

    // Give the composer focus so the student can type straight away.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        FocusScope.of(context).requestFocus(_commentFocusNode);
      }
    });
  }

  void _dismissMomentFrame() {
    setState(() {
      _momentFrameDismissed = true;
      _momentFrame = null;
    });
  }

  void _clearMomentCapture() {
    _momentFrame = null;
    _momentSeconds = null;
    _momentFrameDismissed = false;
  }

  /// Captures the current frame for a discussion that has none yet.
  ///
  /// The web runs its capture pipeline as soon as the composer opens, so every
  /// discussion — text or voice — carries the frame the student was looking at.
  /// In the app the composer is a tab that can be used without ever tapping
  /// "ask about this moment", so the capture is run here instead, right before
  /// posting. A failure is not fatal: the discussion posts without an image,
  /// exactly as on the web.
  Future<File?> _captureFrameForPost(int momentSeconds) async {
    if (widget.chapterId.isEmpty) return null;
    if (_videoUrl.isEmpty && _betterPlayerController == null) return null;

    try {
      final token = await _authRepository.getToken();
      return await _frameCapture.capture(
        videoUrl: _videoUrl,
        positionSeconds: momentSeconds,
        chapterId: widget.chapterId,
        playerSnapshot: _betterPlayerController?.takeSnapshot,
        headers: {
          if (token != null) 'Authorization': 'Bearer $token',
          'Accept': 'application/json, text/plain, */*',
        },
        boundaryKey: _playerBoundaryKey,
        chapterTitle: widget.chapterTitle,
      );
    } catch (e) {
      debugPrint('[LectureDetail] automatic discussion capture failed: $e');
      return null;
    }
  }

  Future<void> _postReply(int parentId, String content) async {
    if (widget.chapterId.isEmpty) return;
    final chapterId = int.tryParse(widget.chapterId);
    if (chapterId == null) return;

    final moment = _videoHandler.currentPosition.inSeconds;

    // Using setState to trigger UI rebuild isn't strictly necessary since DiscussionPanel
    // manages its own loading state for inline replies, but we'll fetch discussions afterwards.
    final result = await _discussionRepository.postDiscussion(
      chapterId: chapterId,
      type: 'text',
      content: content,
      moment: moment,
      parentId: parentId,
    );

    if (result['success'] && mounted) {
      if (result['offline'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('course.reply_offline_queued'.tr()),
            backgroundColor: const Color(0xFF3451E5),
            duration: const Duration(seconds: 3),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('course.reply_posted'.tr()),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
          ),
        );
      }
      _loadDiscussions();
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result['message'] ?? 'course.error_posting_reply'.tr()),
          backgroundColor: Colors.red,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _postDiscussion() async {
    if (widget.chapterId.isEmpty) return;
    final chapterId = int.tryParse(widget.chapterId);
    if (chapterId == null) return;

    // Prefer the moment the student snapshotted over the live position.
    final moment = _momentSeconds ?? _videoHandler.currentPosition.inSeconds;
    var frame = _momentFrameDismissed ? null : _momentFrame;

    setState(() => _isLoadingDiscussions = true);

    // No snapshot yet, and the student did not deliberately remove one: take
    // it now so text and voice discussions are both anchored to a frame.
    if (frame == null && !_momentFrameDismissed) {
      frame = await _captureFrameForPost(moment);
    }

    Map<String, dynamic> result;
    if (_discussionTab == 'voice' && _recordedPath != null) {
      result = await _discussionRepository.postDiscussion(
        chapterId: chapterId,
        type: 'voice',
        content: '',
        moment: moment,
        voiceFile: File(_recordedPath!),
        // The web sends the clip length so the player can show it before
        // the audio is fetched.
        durationSeconds: _recordDuration.inSeconds,
        screenshotFile: frame,
      );
    } else {
      if (_commentController.text.trim().isEmpty) {
        setState(() => _isLoadingDiscussions = false);
        return;
      }
      result = await _discussionRepository.postDiscussion(
        chapterId: chapterId,
        type: 'text',
        content: _commentController.text.trim(),
        moment: moment,
        screenshotFile: frame,
      );
    }

    if (result['success'] && mounted) {
      _commentController.clear();
      _recordedPath = null;
      _discussionTab = 'all';
      // Posted: the question shows in the list with everyone else's.
      _discussionBrowse = true;
      _clearMomentCapture();
      await _loadDiscussions();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('course.discussion_posted'.tr())));
    } else if (mounted) {
      setState(() => _isLoadingDiscussions = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result['message'] ?? 'course.failed_post_discussion'.tr(),
          ),
        ),
      );
    }
  }

  Future<void> _playDiscussionAudio(String url) async {
    if (_currentlyPlayingUrl == url &&
        _audioPlayer.state == PlayerState.playing) {
      await _audioPlayer.pause();
    } else {
      if (_currentlyPlayingUrl != url) {
        await _audioPlayer.stop();
        setState(() => _currentlyPlayingUrl = url);
        _listAudioPosition.value = Duration.zero;
      }
      final resolvedUrl = _resolveAudioUrl(url);
      try {
        await _audioPlayer.play(UrlSource(resolvedUrl));
      } catch (e) {
        debugPrint('Error playing discussion audio: $e');
      }
    }
    setState(() {});
  }

  Future<void> _playRecordedAudio() async {
    if (_recordedPath == null) return;
    try {
      if (_recordedPlayer.state == PlayerState.playing) {
        await _recordedPlayer.pause();
      } else {
        await _recordedPlayer.play(DeviceFileSource(_recordedPath!));
      }
    } catch (e) {
      debugPrint('Error playing recorded audio: $e');
    }
  }

  bool _isNoVideoUrl(String? url) {
    if (url == null) return true;
    final s = url.trim();
    if (s.isEmpty) return true;
    return s == 'https://api.learnoo.app/storage' ||
        s == 'https://api.learnoo.app/storage/';
  }

  String _normaliseVideoUrl(dynamic raw) {
    if (raw == null) return '';
    var str = raw.toString().trim().replaceAll('\\', '/');
    if (str.isEmpty || str == 'null') return '';
    if (!str.startsWith('http://') && !str.startsWith('https://')) {
      if (!str.startsWith('/')) str = '/$str';
      str = '${ApiConstants.baseUrl}$str';
    }
    return str;
  }

  List<String> _buildVideoCandidates(Map<String, dynamic> attributes) {
    final chapterNumericId = int.tryParse(widget.chapterId.toString());
    final rawList = [
      attributes['video_hls_url'],
      attributes['video'],
      attributes['main_video'],
      attributes['video_mp4_url'],
      attributes['playlist'],
    ];

    final seen = <String>{};
    final candidates = <String>[];
    for (final raw in rawList) {
      final url = _normaliseVideoUrl(raw);
      if (url.isNotEmpty && !_isNoVideoUrl(url) && !seen.contains(url)) {
        seen.add(url);
        candidates.add(url);
      }
    }

    // Only add the constructed HLS playlist fallback when at least one
    // explicit video field carried a real URL.  For PDF-only chapters none of
    // the five fields above will survive filtering, so we avoid injecting a
    // phantom candidate that forces a broken video load.
    if (candidates.isNotEmpty &&
        chapterNumericId != null &&
        chapterNumericId > 0) {
      final hlsUrl = ApiConstants.chapterHlsPlaylist(chapterNumericId);
      if (!seen.contains(hlsUrl)) {
        candidates.add(hlsUrl);
      }
    }

    return candidates;
  }

  Future<bool> _resolveCourseLocked() async {
    final known = widget.courseLocked;
    if (known != null) return known;
    try {
      final scope = await StudentScopeService().load();
      return !scope.isEnrolled(widget.courseId);
    } catch (_) {
      // Unknown enrolment: locked is the safe direction.
      return true;
    }
  }

  /// Whether the chapter PDF may be opened — the website rule, plus the
  /// offline views this device has spent since the last sync.
  bool get _canOpenChapterPdf {
    if (_maxViews > 0 &&
        chapterMaxViews(_chapterData) != null &&
        _currentViews >= _maxViews) {
      return false;
    }
    return canOpenChapterPdf(_chapterData, courseLocked: _courseLocked);
  }

  /// Sends the views still waiting in the queue for this lesson, when there
  /// are any and the server can be reached; gives up quietly otherwise (the
  /// views stay queued and keep counting on this device).
  Future<void> _deliverQueuedViews() async {
    try {
      await _ensureOfflineViewInitialized();
      if (_offlineViewService.getOfflineViewsSync(widget.chapterId) == 0) {
        return;
      }
      // Offline nothing can be delivered: do not hold the lesson for it.
      // The views stay queued and go out when the connection returns.
      var hasConnection = true;
      try {
        hasConnection = await ConnectivityService().hasConnection().timeout(
          const Duration(seconds: 1),
        );
      } catch (_) {
        // Unknown: wait as before.
      }
      final wait = queuedViewsDeliveryWait(hasConnection: hasConnection);
      if (wait == Duration.zero) return;
      await SyncService().syncPendingActions().timeout(wait);
    } catch (e) {
      debugPrint('[LectureDetail] Queued views not delivered yet: $e');
    }
  }

  Future<void> _loadChapterDetails() async {
    if (widget.chapterId.isEmpty) {
      setState(() {
        _isLoadingChapter = false;
        _errorMessage = 'course.invalid_chapter_id'.tr();
      });
      return;
    }

    setState(() => _isLoadingChapter = true);
    // Views this device still holds go to the server first, so its answer
    // below already includes them and the server decides, not this device.
    // Whether the course is locked is a separate question, asked meanwhile.
    final delivering = _deliverQueuedViews();
    _courseLocked = await _resolveCourseLocked();
    await delivering;
    if (!mounted) return;
    // A reload (e.g. after an activation code) is a new opening: the previous
    // watch session still holds the server's old answer and would refuse it.
    _serverWatch?.dispose();
    _serverWatch = null;
    _serverWatchReady = null;
    _watchIsLocal = false;
    _viewKey = OfflineViewService.newViewKey();
    try {
      final result = await _chapterRepository.getChapterById(widget.chapterId);
      if (result['success'] && mounted) {
        final data = result['data'] ?? {};
        final attributes = data['attributes'] ?? {};

        // Missing or 0 means unlimited, never 5.
        final apiMaxViews = normalizedMaxViews(attributes['max_views']);
        final apiCurrentViews =
            int.tryParse(attributes['current_user_views']?.toString() ?? '') ??
            0;

        await _ensureOfflineViewInitialized();
        final offlineViews = await _offlineViewService.syncWithApi(
          widget.chapterId,
          apiCurrentViews,
          apiMaxViews,
        );
        final totalViews = apiCurrentViews + offlineViews;
        // Only the server's own answer is kept, never a cached copy of it.
        if (result['fromCache'] != true) {
          unawaited(
            _rememberServerRules(count: apiCurrentViews, limit: apiMaxViews),
          );
        }

        setState(() {
          // Fresh server data replaces any earlier error, e.g. the
          // view-limit message after a code has just reset the views.
          _errorMessage = null;
          // So does the server's earlier refusal and this device's own lock:
          // both are decided again from this answer.
          _watchAccessState = null;
          _lockedByDeviceViews = false;
          _chapterData = data;
          // Same coercion as everywhere else: the API mixes true, 1 and "1".
          _isLocked = coerceFlagOrNull(attributes['is_locked']) ?? true;
          _canWatch = coerceCanWatchExplicitTrue(attributes['can_watch']);
          _isActivated = coerceFlagOrNull(attributes['is_activated']) == true;
          _maxViews = apiMaxViews;
          _currentViews = totalViews;
          _viewByMinute =
              int.tryParse(attributes['view_by_minute']?.toString() ?? '') ?? 0;
          _duration = attributes['duration']?.toString() ?? '00:00';
          _totalTime = _duration;

          _videoCandidates = _buildVideoCandidates(attributes);
          _candidateIndex = 0;
          _videoUrl = _videoCandidates.isNotEmpty ? _videoCandidates.first : '';

          _attachments = attributes['attachments'] as List<dynamic>? ?? [];
          _quizzes = attributes['quizzes'] as List<dynamic>? ?? [];
          _discussions = attributes['discussions'] as List<dynamic>? ?? [];
          _isLoadingDiscussions = false;
        });

        debugPrint(
          '[LectureDetail] Loaded chapter views - API: $apiCurrentViews, Offline: $offlineViews, Total: $totalViews, Max: $_maxViews, Candidates: ${_videoCandidates.length}, Initial URL: $_videoUrl',
        );

        // The server sent the lesson, so by its count the student may watch
        // — including a last view still inside the window the server keeps
        // open after it was spent, as on the website. Only views this device
        // spent and the server has not received yet can lock it here.
        if (lockedByQueuedViews(
          serverViews: apiCurrentViews,
          queuedViews: offlineViews,
          maxViews: apiMaxViews,
        )) {
          setState(() {
            _errorMessage = 'course.maximum_views_reached'.tr();
            _lockedByDeviceViews = true;
            _canWatch = false;
            _isLoadingChapter = false;
          });
          return;
        }

        // PDF-only chapter (no video, not even one withheld behind the lock)
        // whose PDF the student may open: go straight to the reviewer. A
        // locked PDF stays on this screen, which shows the activation prompt.
        if ((_videoCandidates.isEmpty || _videoUrl.isEmpty) &&
            chapterIsPdfOnly(_chapterData, courseLocked: _courseLocked) &&
            _canOpenChapterPdf) {
          final pdfList = chapterPdfAttachments(_chapterData);
          dynamic chosenPdf = pdfList.isNotEmpty ? pdfList.first : null;
          if (chosenPdf == null && _attachments.isNotEmpty) {
            chosenPdf = _attachments.firstWhere((att) {
              if (att is! Map) return false;
              final a = att['attributes'] is Map
                  ? att['attributes'] as Map
                  : att;
              final ext = coerceString(a['extension'])?.toLowerCase() ?? '';
              final p = coerceString(a['path'])?.toLowerCase() ?? '';
              final n = coerceString(a['name'])?.toLowerCase() ?? '';
              return ext == 'pdf' || p.endsWith('.pdf') || n.endsWith('.pdf');
            }, orElse: () => _attachments.first);
          }

          if (chosenPdf != null) {
            final attAttrs = chosenPdf['attributes'] is Map
                ? chosenPdf['attributes'] as Map
                : chosenPdf;
            String pdfPath = attAttrs['path']?.toString() ?? '';
            final pdfName = attAttrs['name']?.toString() ?? widget.chapterTitle;
            if (pdfPath.isNotEmpty) {
              if (!pdfPath.startsWith('http')) {
                pdfPath = pdfPath.replaceAll('\\', '/');
                if (!pdfPath.startsWith('/')) pdfPath = '/$pdfPath';
                pdfPath = '${ApiConstants.baseUrl}$pdfPath';
              }
              debugPrint(
                '[LectureDetail] Chapter has no video, redirecting to PdfReviewerScreen: $pdfPath',
              );
              setState(() => _isLoadingChapter = false);
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(
                  builder: (context) =>
                      PdfReviewerScreen(pdfUrl: pdfPath, title: pdfName),
                ),
              );
              return;
            }
          }
        }

        final shouldInitVideo =
            (!_isLocked || _canWatch) && _videoUrl.isNotEmpty;

        if (shouldInitVideo) _startServerWatch();
        setState(() {
          _isLoadingChapter = false;
          if (shouldInitVideo) _isVideoLoading = true;
        });
        _checkDownloadStatus();

        if (shouldInitVideo) await _initializeVideoPlayer();
      } else if (mounted) {
        final maxViewsFromError = (result['max_views'] as num?)?.toInt();
        final currentViewsFromError = (result['current_views'] as num?)
            ?.toInt();

        setState(() {
          _isLoadingChapter = false;
          _watchAccessState = result['watch_access_state']?.toString();
          _errorMessage = _isNotAvailableYet
              ? 'course.chapter_not_available_yet'.tr()
              : result['message'] ?? 'course.failed_load_chapter'.tr();
          if (maxViewsFromError != null) _maxViews = maxViewsFromError;
          if (currentViewsFromError != null)
            _currentViews = currentViewsFromError;
        });
        // A refusal that names the count and the limit is the server's word
        // on them too.
        if (maxViewsFromError != null && currentViewsFromError != null) {
          unawaited(
            _rememberServerRules(
              count: currentViewsFromError,
              limit: maxViewsFromError,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingChapter = false;
          _errorMessage = 'course.connection_error'.tr(args: [e.toString()]);
        });
      }
    }
  }

  Future<void> _initializeVideoPlayer() async {
    // A downloaded lesson has no URL to load: its retry, timeout and
    // recovery paths rebuild the player from the decrypted download (the
    // watch session carries on; no view is counted twice).
    if (_isOfflineMode) {
      await _initializeOfflineVideo();
      return;
    }
    if (_videoUrl.isEmpty) return;
    // A recovery, a fallback, a timeout and the retry button can all ask for
    // a player within the same moment. Only the last request builds one; an
    // earlier one stops at its next step instead of building a second player
    // or using up the position to resume from.
    final build = _playerBuilds.begin();

    // Both are local lookups; run them together rather than back to back.
    final connectivityFuture = _videoHandler.checkConnectivity();
    final tokenFuture = _authRepository.getToken();
    final hasInternet = await connectivityFuture;
    if (!mounted || !_playerBuilds.isCurrent(build)) return;
    if (!hasInternet && !_isOfflineMode) {
      setState(() {
        _hasVideoError = true;
        _videoErrorType = VideoErrorType.network;
        _isVideoLoading = false;
      });
      return;
    }

    setState(() {
      _isVideoLoading = true;
      _hasVideoError = false;
      _videoErrorType = VideoErrorType.unknown;
    });

    debugPrint(
      '[LectureDetail] Initializing video player with URL: $_videoUrl',
    );

    _videoHandler.onPositionChanged = (position, duration) {
      if (!mounted) return;
      final target = _recoveryResumeTarget;
      if (target != null && position >= target) _recoveryResumeTarget = null;
      final newTime = _formatDuration(position);
      final newProgress = duration.inSeconds > 0
          ? position.inSeconds / duration.inSeconds
          : 0.0;

      if (newTime != _currentTime || newProgress != _progress) {
        setState(() {
          _currentTime = newTime;
          _totalTime = _formatDuration(duration);
          _progress = newProgress;
        });
      }
    };

    _videoHandler.onPlayingStateChanged = (isPlaying) {
      setState(() => _isPlaying = isPlaying);
    };
    _videoHandler.onCompleted = () => _saveProgressOnExit();
    _videoHandler.onPlaybackError = _recoverPlaybackError;
    _videoHandler.onSeek = () => _lastSeekAt = DateTime.now();
    try {
      String? savedQuality;
      try {
        savedQuality = (await SharedPreferences.getInstance())
            .getString(kSavedVideoQualityKey);
      } catch (_) {}
      _qualityHigh = isHighQualityId(savedQuality);
      final token = await tokenFuture;
      if (!mounted || !_playerBuilds.isCurrent(build)) return;
      final Map<String, String> headers = {
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
        'Accept': '*/*',
      };

      // No debug "pre-check" GET here any more: it cost a full extra
      // round trip before the player was even created, and for an MP4 the
      // un-drained response kept downloading the file in the background,
      // competing with the player for bandwidth. Player errors still drive
      // the candidate fallback below.

      // Resuming: start paused, seek, then play — otherwise the player
      // renders and buffers from 0 and immediately throws that away.
      // Kept until a player really starts: if this build is replaced or the
      // source fails, the next one must still resume here and not from zero.
      final pendingResume = _pendingResumePosition;
      final resumeAt = pendingResume ??
          (widget.initialPosition > 0
              ? Duration(seconds: widget.initialPosition)
              : null);

      final controller = await _videoHandler.initialize(
        videoUrl: _playerUrl(_videoUrl),
        onError: _onVideoError,
        onBufferingStart: _onBufferingStart,
        onBufferingEnd: _onBufferingEnd,
        onTimeout: _onVideoTimeout,
        headers: headers,
        autoPlay: resumeAt == null,
      );

      if (!mounted) return;
      // Null means the handler already reported why (onTimeout / onError /
      // onPlaybackError, each of which moves on by itself), or this player
      // was replaced while loading. Starting the fallback here as well made
      // every slow start open two new players.
      if (controller == null) return;
      LearnooVideoControls.qualityChosenHandlers[controller] = _onQualityChosen;

      _pendingResumePosition = null;
      setState(() {
        _isVideoLoading = false;
        _retryCount = 0;
        _totalTime = _formatDuration(_videoHandler.totalDuration);
      });
      // The recovery count is not reset here: a rebuild that fails again at
      // once must count, or a broken source rebuilt forever from zero. It
      // resets after [_playbackRecoveryWindow] or when the student retries.

      // The packaged controls are off, so their visibility events no longer
      // fire; the chrome is shown on load and hidden by [_startHideControlsTimer].
      _revealControls();

      if (resumeAt != null) {
        // Until the player reports a position past it, a failure right after
        // this rebuild resumes here again (the new player reports 0 first).
        _recoveryResumeTarget = resumeAt;
        // The player can be replaced during either step; the one that
        // replaced it does its own seek.
        await controller.seekTo(resumeAt);
        if (!mounted || !identical(_betterPlayerController, controller)) return;
        await controller.play();
      }

      if (!_isOfflineMode && _betterPlayerController != null) {
        // A session already answered by this device stays with it: this
        // player is a rebuild inside the same opening.
        final serverCounts =
            !_watchIsLocal &&
            await (_serverWatchReady ?? Future.value(false));
        if (!mounted || _betterPlayerController == null) return;
        // No view left: close the lesson before it plays, instead of letting
        // the part before the point run and waiting for the server to refuse
        // the first report.
        if (serverCounts && _serverWatch!.viewsExhausted) {
          _onServerWatchDenied('view_limit_reached', null);
          return;
        }
        // A lesson is open on another device: the first one keeps playing.
        if (serverCounts && _serverWatch!.playingElsewhere) {
          _onServerWatchDenied(
            'playing_elsewhere',
            'course.playing_elsewhere_busy'.tr(),
          );
          return;
        }
        if (serverCounts && _serverWatch!.tracked) {
          // The server says the lesson is available: its numbers replace the
          // ones from the chapter payload (which may be a cached copy). Only
          // the views still queued on this device are added.
          final session = _serverWatch!;
          final queued = _offlineViewService.getOfflineViewsSync(
            widget.chapterId,
          );
          setState(() {
            _maxViews = normalizedMaxViews(session.limit);
            _currentViews = session.count + queued;
          });
        }
        // A student whose views are counted is asked first, as on the
        // website: "continue where you stopped?" (the session holds the video
        // at the start until the answer). Staff, whose watching is not
        // tracked and who see no view meter, carry on silently as before.
        final askResume =
            serverCounts &&
            resumeAt == null &&
            _serverWatch!.tracked &&
            !_serverResumeApplied;
        // Before the session follows the player: its first report must not
        // save "second 0" over the place the student is about to resume from.
        if (serverCounts && resumeAt == null && !_serverWatch!.tracked) {
          await _resumeWhereStudentStopped(controller);
          if (!mounted || !identical(_betterPlayerController, controller)) {
            return;
          }
        }
        if (serverCounts) {
          _serverWatch!.attach(
            BetterPlayerWatchPlayback(_betterPlayerController!),
          );
          if (askResume) {
            _serverResumeApplied = true;
            if (_serverWatch!.offerResume()) _revealControls();
          }
        } else {
          // The watch endpoints did not answer. The server sent the lesson,
          // so it may be watched; the view is sent to it directly at the
          // same point, and the server refuses it there if none is left.
          await _attachLocalWatch(
            controller,
            count: _currentViews,
            limit: _maxViews,
            enforceLimit: false,
          );
        }
      }

      if (_audioWatermarkService != null &&
          _audioWatermarkService!.isEnabled &&
          _audioWatermarkService!.interval > 0 &&
          _betterPlayerController != null) {
        _audioWatermarkService!.start(_betterPlayerController!);
      }
    } catch (e) {
      // A build that was replaced fails on a player already taken down; that
      // is not a reason to move to the next source.
      if (!_playerBuilds.isCurrent(build)) return;
      _onVideoErrorWithMessage(e.toString());
    }
  }

  /// Opening a lesson from the course list always started at zero: only the
  /// home screen's "continue watching" card passed a position. The server
  /// keeps where the student stopped (also after the app was closed), so the
  /// lesson now carries on from there, as the website does.
  Future<void> _resumeWhereStudentStopped(
    BetterPlayerController controller,
  ) async {
    if (_serverResumeApplied) return;
    _serverResumeApplied = true;
    final target = resumePositionFor(
      savedSeconds: _serverWatch?.resumeSeconds ?? 0,
      durationSeconds: _videoHandler.totalDuration.inSeconds,
      currentSeconds:
          controller.videoPlayerController?.value.position.inSeconds ?? 0,
    );
    if (target == null) return;
    debugPrint('[LectureDetail] Resuming at ${target.inSeconds}s (server)');
    try {
      await controller.seekTo(target);
    } catch (e) {
      debugPrint('[LectureDetail] Resume seek failed: $e');
    }
  }

  /// Takes the player off screen, then releases it: the controller is
  /// really disposed now, so no widget may still be showing it.
  Future<void> _releasePlayer() async {
    if (mounted && !_isVideoLoading) {
      setState(() => _isVideoLoading = true);
      await WidgetsBinding.instance.endOfFrame;
    }
    // Report what was watched while the old player can still be read; the
    // session goes on and attaches to the new player once it is ready.
    _serverWatch?.detach();
    await _videoHandler.dispose();
  }

  Future<bool> _tryNextCandidate() async {
    if (_candidateIndex + 1 < _videoCandidates.length) {
      _candidateIndex++;
      _videoUrl = _videoCandidates[_candidateIndex];
      debugPrint(
        '[LectureDetail] Fallback triggered: switching to candidate #$_candidateIndex/${_videoCandidates.length}: $_videoUrl',
      );
      await _releasePlayer();
      await _initializeVideoPlayer();
      return true;
    }
    return false;
  }

  void _onVideoTimeout() {
    if (!mounted) return;
    _handleVideoTimeout();
  }

  Future<void> _handleVideoTimeout() async {
    if (!mounted) return;
    debugPrint(
      '[LectureDetail] Video Timeout on candidate #$_candidateIndex ($_videoUrl)',
    );

    if (_candidateIndex + 1 < _videoCandidates.length) {
      final switched = await _tryNextCandidate();
      if (switched) return;
    }

    setState(() {
      _isVideoLoading = false;
      _isBuffering = false;
      _hasVideoError = true;
      _videoErrorType = VideoErrorType.network;
      _hasSlowInternet = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('course.video_loading_timeout'.tr()),
        backgroundColor: const Color(0xFFFF4B4B),
        duration: const Duration(seconds: 5),
        action: SnackBarAction(
          label: 'common.retry'.tr(),
          textColor: Colors.white,
          onPressed: _retryVideo,
        ),
      ),
    );
  }

  /// Recovers from a player exception raised *after* the source was playing.
  ///
  /// iOS AVPlayer reports an error for an ordinary stall or a dropped
  /// connection mid-lecture. Running the candidate fallback for that sent the
  /// student to a different (often worse) URL at position zero, which is how a
  /// lecture that had been playing "cut out". The same source is rebuilt at the
  /// position reached instead, a bounded number of times.
  Future<void> _recoverPlaybackError() async {
    if (!mounted) return;
    // A rebuilt player reports 0 before its resume seek lands; taking that as
    // the position sent the next rebuild back to the start of the lesson.
    final reached = _videoHandler.currentPosition;
    final target = _recoveryResumeTarget;
    final resumeAt = target != null && target > reached ? target : reached;
    // Called from the player's own event listener: let it finish before the
    // controller underneath it is torn down.
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;

    final now = DateTime.now();
    final last = _lastPlaybackRecoveryAt;
    if (last != null && now.difference(last) > _playbackRecoveryWindow) {
      _playbackRecoveries = 0;
    }
    // Also when giving up below: "retry" then resumes here, not from zero.
    if (resumeAt > const Duration(seconds: 1)) {
      _pendingResumePosition = resumeAt;
    }

    if (_playbackRecoveries >= _maxPlaybackRecoveries) {
      debugPrint(
        '[LectureDetail] Playback failed again on candidate #$_candidateIndex; giving up after $_playbackRecoveries recoveries',
      );
      setState(() {
        _isVideoLoading = false;
        _isBuffering = false;
        _hasVideoError = true;
        _videoErrorType = VideoErrorType.network;
        _hasSlowInternet = true;
      });
      return;
    }

    _playbackRecoveries++;
    _lastPlaybackRecoveryAt = now;
    debugPrint(
      '[LectureDetail] Playback interrupted; rebuilding the same source at ${resumeAt.inSeconds}s (recovery $_playbackRecoveries)',
    );
    await _releasePlayer();
    if (!mounted) return;
    await _initializeVideoPlayer();
  }

  void _onVideoError() {
    if (!mounted) return;
    final error = _videoController?.value.errorDescription ?? '';
    _onVideoErrorWithMessage(error);
  }

  Future<void> _onVideoErrorWithMessage(String errorMessage) async {
    if (!mounted) return;
    debugPrint(
      '[LectureDetail] Video Error on candidate #$_candidateIndex ($_videoUrl): $errorMessage',
    );

    if (_candidateIndex + 1 < _videoCandidates.length) {
      final switched = await _tryNextCandidate();
      if (switched) return;
    }

    final errorType = VideoErrorMapper.mapError(errorMessage);
    setState(() {
      _isVideoLoading = false;
      _isBuffering = false;
      _hasVideoError = true;
      _videoErrorType = errorType;
      if (errorType == VideoErrorType.network) _hasSlowInternet = true;
    });
  }

  Future<void> _retryVideo() async {
    if (_videoHandler.isRetrying) return;

    if (_retryCount >= _maxRetries) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('course.video_max_retries_reached'.tr()),
            backgroundColor: const Color(0xFFFF4B4B),
            duration: const Duration(seconds: 5),
            action: SnackBarAction(
              label: 'common.try_again'.tr(),
              textColor: Colors.white,
              onPressed: () {
                _retryCount = 0;
                _retryVideo();
              },
            ),
          ),
        );
      }
      return;
    }

    _videoHandler.setRetrying(true);
    // The student asked for it: the stall recoveries start counting again.
    _playbackRecoveries = 0;

    // Reset candidate sequence on explicit retry
    if (_videoCandidates.isNotEmpty) {
      _candidateIndex = 0;
      _videoUrl = _videoCandidates[0];
    }

    setState(() {
      _isRetrying = true;
      _hasVideoError = false;
      _videoErrorType = VideoErrorType.unknown;
      _hasSlowInternet = false;
    });

    final hasInternet = await _videoHandler.checkConnectivity();
    if (!hasInternet && !_isOfflineMode) {
      setState(() {
        _hasVideoError = true;
        _videoErrorType = VideoErrorType.network;
        _isRetrying = false;
      });
      _videoHandler.setRetrying(false);
      return;
    }

    if (_retryCount > 0 && _retryCount <= _retryDelays.length) {
      await Future.delayed(
        Duration(milliseconds: _retryDelays[_retryCount - 1]),
      );
    }

    _videoListenerAdded = false;
    await _releasePlayer();
    await _initializeVideoPlayer();

    if (mounted) {
      setState(() => _isRetrying = false);
      if (!_hasVideoError) {
        _retryCount = 0;
      } else {
        _retryCount++;
      }
    }
    _videoHandler.setRetrying(false);
  }

  String _getVideoErrorMessage() => VideoErrorMapper.getUserMessage(
    _videoErrorType,
    'course.something_went_wrong',
  );

  Future<void> _initializeOfflineVideo() async {
    if (widget.offlineVideoPath == null) return;

    await _encryptedVideoService.loadDownloadedVideos();
    await _ensureOfflineViewInitialized();
    // With a connection, the views this device holds reach the server (and
    // its count comes back) before the lesson is judged.
    await _deliverQueuedViews();
    if (!mounted) return;
    final videoId = '${widget.courseId}_${widget.chapterId}';
    final downloadedVideo = _encryptedVideoService.getDownloadedVideo(videoId);

    final offlineServiceViews = _offlineViewService.getOfflineViewsSync(
      widget.chapterId,
    );
    final downloadedViews = downloadedVideo?.currentViews ?? 0;
    ChapterWatchRules? rules;
    try {
      rules = await _watchRules.read(widget.chapterId);
    } catch (e) {
      debugPrint('[LectureDetail] Watch rules unavailable: $e');
    }
    // The server's last count plus the views still queued here; the numbers
    // saved with the download only when the server's were never kept.
    final offlineState = offlineViewState(
      rules: rules,
      queuedViews: offlineServiceViews,
      downloadedViews: downloadedViews,
      downloadedLimit: downloadedVideo?.maxViews ?? _maxViews,
    );
    final totalOfflineViews = offlineState.used;
    final maxViews = offlineState.limit;

    debugPrint(
      '[LectureDetail] _initializeOfflineVideo - Downloaded views: $downloadedViews, Offline service views: $offlineServiceViews, Rules: $rules, Total: $totalOfflineViews, Max: $maxViews',
    );

    if (totalOfflineViews >= maxViews && maxViews > 0) {
      await _encryptedVideoService.deleteDownloadedVideo(videoId);
      await _offlineViewService.clearOfflineViews(widget.chapterId);
      if (mounted) {
        setState(() {
          _isVideoLoading = false;
          _hasVideoError = true;
          _videoErrorType = VideoErrorType.source;
          _canWatch = false;
          _currentViews = totalOfflineViews;
          _maxViews = maxViews;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('course.maximum_views_reached'.tr()),
            backgroundColor: const Color(0xFFFF4B4B),
            duration: const Duration(seconds: 5),
          ),
        );
      }
      return;
    }

    setState(() {
      _currentViews = totalOfflineViews;
      _maxViews = maxViews;
    });

    setState(() {
      _isVideoLoading = true;
      _hasVideoError = false;
    });

    try {
      final encryptedFile = File(widget.offlineVideoPath!);
      if (!await encryptedFile.exists()) {
        throw Exception('course.offline_video_not_found'.tr());
      }

      // Decryption belongs to EncryptedVideoService, which picks the right
      // scheme from the container itself, streams the file instead of holding
      // it in memory, and rejects anything that fails authentication. This
      // screen used to XOR the bytes inline with a key handed in through the
      // widget, which both duplicated the crypto in the UI layer and could not
      // read an authenticated download at all.
      // A rebuild (retry, stall recovery) plays the copy already prepared
      // for this screen instead of decrypting the whole lesson again.
      final prepared = _offlinePlaybackPath;
      final decryptedPath = prepared != null && await File(prepared).exists()
          ? prepared
          : await _encryptedVideoService.getDecryptedVideoPath(videoId);
      if (decryptedPath == null) {
        throw Exception('course.offline_video_decrypt_failed'.tr());
      }
      _offlinePlaybackPath = decryptedPath;
      final tempFile = File(decryptedPath);

      _videoHandler.onPositionChanged = (position, duration) {
        if (!mounted) return;
        final newTime = _formatDuration(position);
        final newProgress = duration.inSeconds > 0
            ? position.inSeconds / duration.inSeconds
            : 0.0;

        if (newTime != _currentTime || newProgress != _progress) {
          setState(() {
            _currentTime = newTime;
            _totalTime = _formatDuration(duration);
            _progress = newProgress;
          });
        }
      };

      _videoHandler.onPlayingStateChanged = (isPlaying) =>
          setState(() => _isPlaying = isPlaying);
      _videoHandler.onCompleted = () => _saveProgressOnExit();

      final controller = await _videoHandler.initializeFromFile(
        videoFile: tempFile,
        onError: _onVideoError,
        onBufferingStart: () => setState(() => _isBuffering = true),
        onBufferingEnd: () => setState(() => _isBuffering = false),
        onTimeout: _onVideoTimeout,
      );

      if (!mounted) return;
      // Null means the handler already reported why (onTimeout / onError /
      // onPlaybackError, each of which moves on by itself), or this player
      // was replaced while loading. Starting the fallback here as well made
      // every slow start open two new players.
      if (controller == null) return;

      setState(() {
        _isVideoLoading = false;
        _retryCount = 0;
        _totalTime = _formatDuration(_videoHandler.totalDuration);
        _duration = _totalTime;
      });

      // Add direct listener for controls visibility
      controller.addEventsListener((event) {
        if (!mounted) return;
        if (event.betterPlayerEventType ==
            BetterPlayerEventType.controlsVisible) {
          setState(() => _showControls = true);
        } else if (event.betterPlayerEventType ==
            BetterPlayerEventType.controlsHiddenEnd) {
          setState(() => _showControls = false);
        }
      });

      // A rebuilt player goes back to where the lesson had reached.
      final resumeAt = _pendingResumePosition;
      _pendingResumePosition = null;
      if (resumeAt != null && resumeAt > Duration.zero) {
        await _betterPlayerController?.seekTo(resumeAt);
      } else if (widget.initialPosition > 0) {
        await _betterPlayerController!.seekTo(
          Duration(seconds: widget.initialPosition),
        );
      }

      if (_betterPlayerController != null) {
        // The lesson's own minute as last loaded online; the counting point
        // the server last named for it comes first (see [_attachLocalWatch]).
        _viewByMinute =
            _chapterRepository.cachedViewByMinute(widget.chapterId) ?? 0;
        await _attachLocalWatch(
          _betterPlayerController!,
          count: totalOfflineViews,
          limit: maxViews,
          enforceLimit: true,
        );
      }

      if (_audioWatermarkService != null &&
          _audioWatermarkService!.isEnabled &&
          _audioWatermarkService!.interval > 0 &&
          _betterPlayerController != null) {
        _audioWatermarkService!.start(_betterPlayerController!);
      }

      _lastPosition = _videoHandler.currentPosition;
    } catch (e) {
      debugPrint('Error initializing offline video: $e');
      if (mounted) {
        setState(() {
          _isVideoLoading = false;
          _hasVideoError = true;
          _videoErrorType = VideoErrorType.source;
        });
      }
    }
  }

  void _videoListener() {
    if (!mounted || _videoController == null) return;

    final position = _videoController!.value.position;
    final duration = _videoController!.value.duration;
    final isPlaying = _videoController!.value.isPlaying;
    final isBuffering = _videoController!.value.isBuffering;

    _detectSlowInternet(isBuffering, isPlaying);

    _lastPosition = position;
    _wasPlaying = isPlaying;

    final isBufferingChanged = isBuffering != _isBuffering;
    if (isBufferingChanged) {
      setState(() => _isBuffering = isBuffering);
    }
  }

  void _detectSlowInternet(bool isBuffering, bool isPlaying) {
    if (isBuffering && isPlaying) {
      if (_bufferingStartTime == null) {
        _bufferingStartTime = DateTime.now();
        _startBufferingTimer();
      }
    } else {
      _bufferingStartTime = null;
      _bufferingTimer?.cancel();
      if (_hasSlowInternet) setState(() => _hasSlowInternet = false);
    }
  }

  void _startBufferingTimer() {
    _bufferingTimer?.cancel();
    _bufferingTimer = Timer(_slowInternetThreshold, () {
      if (mounted && _bufferingStartTime != null) {
        setState(() => _hasSlowInternet = true);
      }
    });
  }

  bool _isNetworkError(String errorMessage) {
    final keywords = [
      'timeout',
      'connection',
      'socket',
      'network',
      'failed to load',
      'unable to load',
      'internet',
      'unreachable',
      'refused',
      'failed host lookup',
    ];
    final lower = errorMessage.toLowerCase();
    return keywords.any((k) => lower.contains(k));
  }

  /// Total minutes and seconds, as the server writes a lesson's duration
  /// (87:42): dropping the hours showed a 1:27:42 lesson as 27:42.
  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(duration.inMinutes);
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    return '$minutes:$seconds';
  }

  void _togglePlay() {
    if (_betterPlayerController == null) return;
    if (_isPlaying) {
      _betterPlayerController!.pause();
    } else {
      _betterPlayerController!.play();
    }
  }

  void _seekTo(double value) {
    if (_videoController == null) return;
    final duration = _videoController!.value.duration;
    final position = Duration(seconds: (value * duration.inSeconds).round());
    _betterPlayerController!.seekTo(position);
  }

  /// Shows the chrome and restarts the auto-hide countdown.
  void _revealControls() {
    if (!mounted) return;
    setState(() => _showControls = true);
    _startHideControlsTimer();
  }

  void _startHideControlsTimer() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _isPlaying) {
        setState(() => _showControls = false);
      }
    });
  }

  /// The "ask about this moment" affordance, rendered inside the control bar.
  ///
  /// Kept here rather than in [LearnooVideoControls] because the capture and
  /// the composer belong to this screen; the control layer only places it.
  Widget _buildAskMomentAction() {
    return Semantics(
      button: true,
      label: 'course.ask_this_moment'.tr(),
      child: InkResponse(
        onTap: _isCapturingMoment
            ? null
            : () {
                _revealControls();
                _openAskMoment();
                _captureMoment();
              },
        radius: 26,
        child: Container(
          constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: _isCapturingMoment
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(
                  Icons.add_comment_outlined,
                  color: Colors.white,
                  size: 20,
                ),
        ),
      ),
    );
  }

  /// A tap on the video toggles the chrome, the way the web player does.
  void _onVideoTap() {
    if (_showControls) {
      _hideControlsTimer?.cancel();
      setState(() => _showControls = false);
      return;
    }
    _revealControls();
  }

  Future<void> _activateCode({
    required String code,
    required int itemId,
    required String itemType,
  }) async {
    if (code.isEmpty) return;
    final result = await _chapterRepository.activateCode(
      code: code,
      itemId: itemId,
      itemType: itemType,
    );
    if (mounted) {
      if (result['success']) {
        // The repository already dropped the views the code reset.
        setState(() {
          _isLocked = false;
          _canWatch = true;
        });
        _loadChapterDetails();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('course.chapter_unlocked'.tr()),
            backgroundColor: const Color(0xFF2DBC77),
          ),
        );
      } else {
        // A code the server reports as already used may well have unlocked
        // the chapter already (from the website, another screen or an
        // admin), so re-read the chapter instead of keeping the old lock.
        _loadChapterDetails();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result['message'] ?? 'course.invalid_activation_code'.tr(),
            ),
            backgroundColor: const Color(0xFFFF4B4B),
          ),
        );
      }
    }
  }

  void _showActivationCodeDialog() {
    final codeController = TextEditingController();
    String selectedType = 'chapter';
    final courseId = int.tryParse(widget.courseId);

    showGeneralDialog(
      context: context,
      barrierDismissible: false,
      barrierLabel: 'common.dismiss'.tr(),
      barrierColor: Colors.black.withValues(alpha: 0.6),
      transitionDuration: const Duration(milliseconds: 320),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutBack,
        );
        return ScaleTransition(
          scale: curved,
          child: FadeTransition(opacity: animation, child: child),
        );
      },
      pageBuilder: (context, animation, secondaryAnimation) => StatefulBuilder(
        builder: (context, setDialogState) => Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 24),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF3451E5).withValues(alpha: 0.18),
                    blurRadius: 40,
                    offset: const Offset(0, 16),
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xFF3451E5), Color(0xFF6C47FF)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.3),
                              width: 2,
                            ),
                          ),
                          child: const Center(
                            child: FaIcon(
                              FontAwesomeIcons.lock,
                              color: Colors.white,
                              size: 28,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'course.chapter_locked'.tr(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'course.enter_activation_code'.tr(),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.82),
                            fontSize: 13,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 22, 24, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'course.apply_code_to'.tr(),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF374151),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                onTap: () => setDialogState(
                                  () => selectedType = 'chapter',
                                ),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selectedType == 'chapter'
                                        ? const Color(0xFF3451E5)
                                        : const Color(0xFFF3F4F6),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: selectedType == 'chapter'
                                          ? const Color(0xFF3451E5)
                                          : const Color(0xFFE5E7EB),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      FaIcon(
                                        FontAwesomeIcons.book,
                                        size: 13,
                                        color: selectedType == 'chapter'
                                            ? Colors.white
                                            : const Color(0xFF6B7280),
                                      ),
                                      const SizedBox(width: 7),
                                      Text(
                                        'course.this_chapter'.tr(),
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: selectedType == 'chapter'
                                              ? Colors.white
                                              : const Color(0xFF6B7280),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: GestureDetector(
                                onTap: () => setDialogState(
                                  () => selectedType = 'course',
                                ),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selectedType == 'course'
                                        ? const Color(0xFF3451E5)
                                        : const Color(0xFFF3F4F6),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: selectedType == 'course'
                                          ? const Color(0xFF3451E5)
                                          : const Color(0xFFE5E7EB),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      FaIcon(
                                        FontAwesomeIcons.layerGroup,
                                        size: 13,
                                        color: selectedType == 'course'
                                            ? Colors.white
                                            : const Color(0xFF6B7280),
                                      ),
                                      const SizedBox(width: 7),
                                      Text(
                                        'course.full_course'.tr(),
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: selectedType == 'course'
                                              ? Colors.white
                                              : const Color(0xFF6B7280),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Text(
                          'course.activation_code'.tr(),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF374151),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: codeController,
                          textCapitalization: TextCapitalization.characters,
                          keyboardType: TextInputType.visiblePassword,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                            letterSpacing: 1.5,
                            color: Color(0xFF111827),
                          ),
                          decoration: InputDecoration(
                            hintText: 'course.eg_code'.tr(),
                            hintStyle: const TextStyle(
                              letterSpacing: 0.5,
                              color: Color(0xFFD1D5DB),
                              fontWeight: FontWeight.w400,
                            ),
                            prefixIcon: Container(
                              margin: const EdgeInsets.all(10),
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEEF2FF),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const FaIcon(
                                FontAwesomeIcons.key,
                                size: 14,
                                color: Color(0xFF3451E5),
                              ),
                            ),
                            filled: true,
                            fillColor: const Color(0xFFF9FAFB),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                color: Color(0xFFE5E7EB),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                color: Color(0xFFE5E7EB),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                color: Color(0xFF3451E5),
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => Navigator.pop(context),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  side: const BorderSide(
                                    color: Color(0xFFE5E7EB),
                                    width: 1.5,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  foregroundColor: const Color(0xFF6B7280),
                                ),
                                child: Text(
                                  'course.cancel'.tr(),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 2,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    colors: [
                                      Color(0xFF3451E5),
                                      Color(0xFF6C47FF),
                                    ],
                                    begin: Alignment.centerLeft,
                                    end: Alignment.centerRight,
                                  ),
                                  borderRadius: BorderRadius.circular(14),
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(
                                        0xFF3451E5,
                                      ).withValues(alpha: 0.35),
                                      blurRadius: 12,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: ElevatedButton.icon(
                                  onPressed: () {
                                    final code = codeController.text.trim();
                                    if (code.isNotEmpty) {
                                      Navigator.pop(context);
                                      final itemId = selectedType == 'chapter'
                                          ? int.tryParse(widget.chapterId) ?? 0
                                          : courseId ?? 0;
                                      if (itemId > 0) {
                                        _activateCode(
                                          code: code,
                                          itemId: itemId,
                                          itemType: selectedType,
                                        );
                                      }
                                    }
                                  },
                                  icon: const FaIcon(
                                    FontAwesomeIcons.unlockKeyhole,
                                    size: 14,
                                    color: Colors.white,
                                  ),
                                  label: Text(
                                    'course.unlock_now'.tr(),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                      color: Colors.white,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.transparent,
                                    shadowColor: Colors.transparent,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 14,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openAskMoment() => setState(() => _showDiscussionPanel = true);

  /// "All discussions": every question of the lesson to read, nothing to post.
  /// [focusId] opens that question straight away (tapped in the lesson's card).
  void _openAllDiscussions([String? focusId]) => setState(() {
        _discussionBrowse = true;
        _focusDiscussionId = focusId;
        _discussionTab = 'all';
        _showDiscussionPanel = true;
      });
  void _closeDiscussionPanel() => setState(() => _showDiscussionPanel = false);

  @override
  Widget build(BuildContext context) {
    if (_isLoadingChapter) return _buildLoadingScreen();
    // The server's word, or views still held on this device — never the
    // count on screen alone (see [lessonLockedByViews]).
    final bool isViewLimitReached = lessonLockedByViews(
      serverAccessState: _watchAccessState,
      lockedByDeviceViews: _lockedByDeviceViews,
    );
    if (_errorMessage != null && _chapterData == null)
      return _buildErrorScreen();
    if (isViewLimitReached && _errorMessage != null) return _buildErrorScreen();

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) _saveProgressOnExit();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: Stack(
          children: [
            SafeArea(
              child: Column(
                children: [
                  _buildVideoPlayer(),
                  Expanded(
                    child: _selectedPdfUrl != null
                        ? _buildEmbeddedPdfViewer()
                        : SingleChildScrollView(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildAskButton(),
                                  const SizedBox(height: 10),
                                  // The platform's "Lessons / Discussions"
                                  // card; offline (or switched off from the
                                  // server) the discussions button alone.
                                  if (widget.offlineVideoPath == null &&
                                      AppConfigService().config.feature(
                                        'lesson_tabs',
                                      ))
                                    LessonTabsCard(
                                      lectureId: widget.lectureId,
                                      currentChapterId: widget.chapterId,
                                      courseLocked: _courseLocked,
                                      discussions: _discussions,
                                      onOpenDiscussions: _openAllDiscussions,
                                      onOpenDiscussion: _openAllDiscussions,
                                      onOpenLesson: _openSiblingLesson,
                                    )
                                  else
                                    _buildDiscussionsButton(),
                                  const SizedBox(height: 20),
                                  LectureHeader(
                                    lectureTitle: widget.lectureTitle,
                                    chapterTitle: widget.chapterTitle,
                                    currentViews: _currentViews,
                                    maxViews: _maxViews,
                                    duration: _duration,
                                    isLocked: _isLocked,
                                    isActivated: _isActivated,
                                  ),
                                  const SizedBox(height: 24),
                                  AttachmentsList(
                                    attachments: _attachments,
                                    onOpenPdf: _openPdf,
                                    canOpen: _canOpenChapterPdf,
                                    isFreePreview: !isChapterFullyUnlocked(
                                      _chapterData,
                                      courseLocked: _courseLocked,
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  QuizzesList(
                                    quizzes: _quizzes,
                                    onStartQuiz: _startQuiz,
                                  ),
                                  const SizedBox(height: 40),
                                ],
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
            // The lecture has a custom header (the player fills the top of the
            // screen) and therefore no AppBar back button. iOS has no hardware
            // back button either, so the screen needs its own control; it sits
            // over the player's top-start corner, inside the safe area, and
            // pops exactly like the Android back button does.
            PositionedDirectional(
              top: 0,
              start: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: HeaderBackButton(
                    backgroundColor: Colors.black.withValues(alpha: 0.55),
                    borderColor: Colors.white.withValues(alpha: 0.3),
                    padding: const EdgeInsets.all(8),
                    iconSize: 18,
                    borderRadius: 12,
                  ),
                ),
              ),
            ),
            if (_showDiscussionPanel)
              DiscussionPanel(
                // The moment the question is about: the one snapshotted with
                // the frame, not the position the video has played on to.
                currentPositionSeconds:
                    _momentSeconds ?? _videoHandler.currentPosition.inSeconds,
                isLoading: _isLoadingDiscussions,
                discussions: _discussions,
                currentTab: _discussionTab,
                browseOnly: _discussionBrowse,
                focusDiscussionId: _focusDiscussionId,
                isRecording: _isRecording,
                recordDuration: _recordDuration,
                recordedPath: _recordedPath,
                recordedPosition: _recordedPosition,
                recordedTotalDuration: _recordedTotalDuration,
                currentlyPlayingUrl: _currentlyPlayingUrl,
                listAudioPosition: _listAudioPosition,
                listAudioDuration: _listAudioDuration,
                onClose: _closeDiscussionPanel,
                onTabChanged: (tab) => setState(() => _discussionTab = tab),
                commentController: _commentController,
                commentFocusNode: _commentFocusNode,
                onPost: _postDiscussion,
                onStartRecording: _startRecording,
                onStopRecording: _stopRecording,
                onDeleteRecorded: () {
                  setState(() {
                    _recordedPath = null;
                    _recordedPosition.value = Duration.zero;
                    _recordedTotalDuration.value = Duration.zero;
                  });
                  _recordedPlayer.stop();
                },
                onPlayPauseAudio: _playDiscussionAudio,
                onPlayRecorded: _playRecordedAudio,
                onAddReply: () {},
                onPostReply: _postReply,
                momentFrame: _momentFrameDismissed ? null : _momentFrame,
                isCapturingFrame: _isCapturingMoment,
                onDismissFrame: _dismissMomentFrame,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingScreen() {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Shimmer.fromColors(
              baseColor: Colors.grey[300]!,
              highlightColor: Colors.grey[100]!,
              child: Container(
                height: 220,
                width: double.infinity,
                color: Colors.white,
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Shimmer.fromColors(
                  baseColor: Colors.grey[300]!,
                  highlightColor: Colors.grey[100]!,
                  child: Container(height: 20, width: 200, color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorScreen() {
    final errorLower = _errorMessage?.toLowerCase() ?? '';
    final isLockedError =
        !_isNotAvailableYet &&
        (errorLower.contains('locked') == true ||
            _isLocked ||
            errorLower.contains('activate') == true);
    final isMaxViewsError =
        !_isNotAvailableYet &&
        (errorLower.contains('maximum') && errorLower.contains('views') ||
            lessonLockedByViews(
              serverAccessState: _watchAccessState,
              lockedByDeviceViews: _lockedByDeviceViews,
            ));
    final showActivationButton = isLockedError || isMaxViewsError;
    final primaryColor = showActivationButton
        ? const Color(0xFF3451E5)
        : const Color(0xFFFF4B4B);
    final accentColor = showActivationButton
        ? const Color(0xFF6C47FF)
        : const Color(0xFFFF6B6B);

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Stack(
          children: [
            // Locked chapter / view-limit screen: without this the student is
            // stuck here on iOS, where there is no hardware back button.
            if (Navigator.of(context).canPop())
              const PositionedDirectional(
                top: 0,
                start: 0,
                child: Padding(
                  padding: EdgeInsets.all(8),
                  child: HeaderBackButton(
                    iconColor: Color(0xFF1F2937),
                    backgroundColor: Color(0xFFF3F4F6),
                    borderColor: Color(0xFFE5E7EB),
                    padding: EdgeInsets.all(8),
                    iconSize: 18,
                    borderRadius: 12,
                  ),
                ),
              ),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 100,
                      height: 100,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [primaryColor, accentColor],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          BoxShadow(
                            color: primaryColor.withValues(alpha: 0.3),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Center(
                        child: FaIcon(
                          _isNotAvailableYet
                              ? FontAwesomeIcons.clock
                              : showActivationButton
                              ? FontAwesomeIcons.lock
                              : FontAwesomeIcons.circleExclamation,
                          color: Colors.white,
                          size: 40,
                        ),
                      ),
                    ),
                    const SizedBox(height: 32),
                    Text(
                      _isNotAvailableYet
                          ? 'course.chapter_not_available_title'.tr()
                          : isMaxViewsError
                          ? 'course.views_exceeded_title'.tr()
                          : (showActivationButton
                                ? 'course.chapter_locked_title'.tr()
                                : 'course.error_title'.tr()),
                      style: TextStyle(
                        color: const Color(0xFF1F2937),
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _errorMessage ?? 'course.an_error_occurred'.tr(),
                      style: const TextStyle(
                        color: Color(0xFF6B7280),
                        fontSize: 15,
                        height: 1.5,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    if (showActivationButton && _maxViews > 0) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 16,
                        ),
                        decoration: BoxDecoration(
                          color: isMaxViewsError
                              ? const Color(0xFFFFEBEE)
                              : const Color(0xFFF3F4F6),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isMaxViewsError
                                ? const Color(0xFFEF5350).withValues(alpha: 0.3)
                                : const Color(0xFFE5E7EB),
                          ),
                        ),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                FaIcon(
                                  FontAwesomeIcons.eye,
                                  size: 16,
                                  color: isMaxViewsError
                                      ? const Color(0xFFEF5350)
                                      : const Color(0xFF3451E5),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'course.views_usage'.tr(),
                                  style: TextStyle(
                                    color: Colors.grey[600],
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 200,
                                height: 8,
                                child: LinearProgressIndicator(
                                  value: _maxViews > 0
                                      ? (_currentViews / _maxViews).clamp(0.0, 1.0)
                                      : 0,
                                  backgroundColor: Colors.grey[300],
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    isMaxViewsError
                                        ? const Color(0xFFEF5350)
                                        : const Color(0xFF3451E5),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${_currentViews} / ${_maxViews} ${'course.views'.tr()}',
                              style: TextStyle(
                                color: isMaxViewsError
                                    ? const Color(0xFFEF5350)
                                    : const Color(0xFF3451E5),
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (isMaxViewsError) ...[
                              const SizedBox(height: 4),
                              Text(
                                'course.views_exceeded_hint'.tr(),
                                style: TextStyle(
                                  color: Colors.grey[500],
                                  fontSize: 12,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],
                    if (showActivationButton)
                      Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [primaryColor, accentColor],
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                          ),
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: primaryColor.withValues(alpha: 0.35),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: ElevatedButton.icon(
                          onPressed: _showActivationCodeDialog,
                          icon: const FaIcon(
                            FontAwesomeIcons.key,
                            size: 16,
                            color: Colors.white,
                          ),
                          label: Text(
                            'course.enter_activation_code_btn'.tr(),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: Colors.white,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            shadowColor: Colors.transparent,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 14,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      )
                    else
                      ElevatedButton.icon(
                        onPressed: _loadChapterDetails,
                        icon: const FaIcon(FontAwesomeIcons.rotateRight, size: 16),
                        label: Text('course.retry'.tr()),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primaryColor,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 28,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _enterFullScreen() async {
    if (_betterPlayerController == null ||
        !(_betterPlayerController!.isVideoInitialized() ?? false)) {
      return;
    }

    setState(() => _isInFullScreen = true);

    final momentSeconds = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => _FullScreenVideoPlayer(
          sourceController: _betterPlayerController!,
          studentCode: _studentCode,
          phone: _phoneNumber,
          featureManager: _featureManager,
          stillWatchingPrompt: _videoHandler.stillWatchingPrompt,
          stillWatchingPromptDuration:
              _videoHandler.stillWatchingPromptDuration,
          onStillWatching: _videoHandler.stillWatching,
          sleepPauses: _videoHandler.sleepPauses,
          watchSession: _serverWatch,
          onExit: () {
            if (mounted) {
              setState(() => _isInFullScreen = false);
            }
          },
        ),
      ),
    );

    if (mounted) {
      setState(() => _isInFullScreen = false);
      if (momentSeconds != null) {
        _revealControls();
        _openAskMoment();
        _captureMoment(momentSeconds);
      }
    }
  }

  Widget _buildVideoPlayer() {
    final bool isVideoReady =
        _betterPlayerController != null && !_isVideoLoading;

    return Container(
      height: 220,
      width: double.infinity,
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_isInFullScreen) Container(color: Colors.black),
          if (isVideoReady)
            Offstage(
              offstage: _isInFullScreen,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _onVideoTap,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // The boundary is what the capture service rasterises when
                    // native frame extraction is unavailable, so it has to sit
                    // outside the watermark to include it in the snapshot.
                    Positioned.fill(
                      child: RepaintBoundary(
                        key: _playerBoundaryKey,
                        child: WatermarkWrapper(
                          type: WatermarkType.chapters,
                          studentCode: _studentCode,
                          phone: _phoneNumber,
                          featureManager: _featureManager,
                          child: BetterPlayer(
                            controller: _betterPlayerController!,
                            key: ValueKey('video_${widget.chapterId}'),
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: LearnooVideoControls(
                        controller: _betterPlayerController!,
                        visible: _showControls,
                        onInteraction: _revealControls,
                        isBuffering: _isBuffering,
                        onToggleFullScreen: _enterFullScreen,
                        leadingAction: _buildAskMomentAction(),
                      ),
                    ),
                    Positioned.fill(
                      child: StillWatchingPrompt(
                        secondsLeft: _videoHandler.stillWatchingPrompt,
                        total: _videoHandler.stillWatchingPromptDuration,
                        onStillWatching: _videoHandler.stillWatching,
                      ),
                    ),
                    Positioned.fill(
                      child: CaptureBlockedNotice(
                        active: ScreenProtectionService().mediaCaptureActive,
                      ),
                    ),
                    if (_serverWatch != null && !_isInFullScreen)
                      Positioned.fill(
                        child: ViewMeterOverlay(
                          session: _serverWatch!,
                          controlsVisible: _showControls,
                          // The back button follows the reading direction;
                          // the download button stays on the right (right:
                          // 52, 36 wide). In Arabic both are on the start
                          // side, so the badges clear them there instead.
                          badgesStartInset:
                              Directionality.of(context) == ui.TextDirection.rtl
                              ? 100
                              : 56,
                          badgesEndInset:
                              Directionality.of(context) == ui.TextDirection.rtl
                              ? 8
                              : 100,
                        ),
                      ),
                    if (_isEmulator)
                      Positioned(
                        top: 40,
                        left: 0,
                        right: 0,
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 16),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.orange.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.warning_amber_rounded,
                                color: Colors.white,
                                size: 16,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'course.drm_emulator_warning'.tr(),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            )
          else if (_isVideoLoading || _isRetrying)
            Container(
              color: const Color(0xFF1F2937),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 3,
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'course.loading_video'.tr(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'course.please_wait'.tr(),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                    if (_isRetrying) ...[
                      const SizedBox(height: 12),
                      Text(
                        'course.retrying'.tr(
                          args: [
                            _retryCount.toString(),
                            _maxRetries.toString(),
                          ],
                        ),
                        style: const TextStyle(
                          color: Colors.orange,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            )
          else if (_hasVideoError)
            Container(
              color: const Color(0xFF1F2937),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FaIcon(
                      _videoErrorType == VideoErrorType.network
                          ? FontAwesomeIcons.wifi
                          : FontAwesomeIcons.circleExclamation,
                      color: _videoErrorType == VideoErrorType.network
                          ? Colors.orange
                          : const Color(0xFFFF4B4B),
                      size: 48,
                    ),
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        _getVideoErrorMessage(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      onPressed: _retryVideo,
                      icon: _isRetrying
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const FaIcon(
                              FontAwesomeIcons.rotateRight,
                              size: 14,
                            ),
                      label: Text('course.retry'.tr()),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF3451E5),
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (_isLocked)
            Container(
              color: const Color(0xFF1F2937),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const FaIcon(
                      FontAwesomeIcons.lock,
                      color: Colors.white,
                      size: 48,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'course.chapter_locked'.tr(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (_maxViews > 0)
                      Text(
                        'course.views_used'.tr(
                          args: [_currentViews.toString(), _maxViews.toString()],
                        ),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.7),
                          fontSize: 14,
                        ),
                      ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      onPressed: _showActivationCodeDialog,
                      icon: const FaIcon(FontAwesomeIcons.key, size: 14),
                      label: Text('course.unlock_now'.tr()),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF3451E5),
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (_videoUrl.isEmpty)
            Container(
              color: const Color(0xFF1F2937),
              child: const Center(
                child: FaIcon(
                  FontAwesomeIcons.film,
                  color: Colors.white,
                  size: 48,
                ),
              ),
            )
          else if (_errorMessage != null)
            Container(
              color: const Color(0xFF1F2937),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const FaIcon(
                      FontAwesomeIcons.circleExclamation,
                      color: Color(0xFFFF4B4B),
                      size: 48,
                    ),
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      onPressed: _initializeVideoPlayer,
                      icon: const FaIcon(
                        FontAwesomeIcons.rotateRight,
                        size: 14,
                      ),
                      label: Text('course.retry_video'.tr()),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF3451E5),
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (!_canWatch)
            Container(
              color: const Color(0xFF1F2937),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const FaIcon(
                      FontAwesomeIcons.circlePlay,
                      color: Colors.white54,
                      size: 48,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'course.views_exhausted'.tr(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (_maxViews > 0)
                      Text(
                        'course.views_used'.tr(
                          args: [_currentViews.toString(), _maxViews.toString()],
                        ),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.7),
                          fontSize: 14,
                        ),
                      ),
                    const SizedBox(height: 16),
                    Text(
                      'course.max_views_reached'.tr(),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 12,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          else
            Container(
              color: const Color(0xFF1F2937),
              child: Center(
                child: Text(
                  'course.video_unavailable'.tr(),
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ),

          if (_hasSlowInternet && !_isOfflineMode)
            Positioned.fill(
              child: Container(
                color: Colors.black.withValues(alpha: 0.7),
                child: _buildSlowInternetWidget(),
              ),
            ),

          if (_isOfflineMode)
            Positioned(
              top: 12,
              right: 12,
              child: Container(
                height: 36,
                width: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFF2DBC77).withValues(alpha: 0.8),
                  shape: BoxShape.circle,
                ),
                child: const Center(
                  child: FaIcon(
                    FontAwesomeIcons.check,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
              ),
            )
          // Hidden on iOS for now: lectures download as joined HLS (MPEG-TS)
          // segments, which AVPlayer cannot play from a local file, so the
          // download completed but never played. Android plays them.
          else if (_videoUrl.isNotEmpty && !_isLocked && _canWatch && !Platform.isIOS)
            Positioned(
              top: 12,
              right: 52,
              child: AnimatedOpacity(
                opacity: _showControls ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 300),
                child: IgnorePointer(
                  ignoring: !_showControls,
                  child: _buildDownloadButton(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSlowInternetWidget() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            height: 48,
            width: 48,
            child: CircularProgressIndicator(
              color: Colors.white,
              strokeWidth: 3,
            ),
          ),
          const SizedBox(height: 20),
          const FaIcon(FontAwesomeIcons.wifi, color: Colors.orange, size: 32),
          const SizedBox(height: 16),
          Text(
            'course.slow_internet_title'.tr(),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              'course.slow_internet_message'.tr(),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.8),
                fontSize: 14,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 20),

          TextButton.icon(
            onPressed: () {
              setState(() => _hasSlowInternet = false);
              _initializeVideoPlayer();
            },
            icon: const FaIcon(
              FontAwesomeIcons.rotateRight,
              size: 14,
              color: Colors.white70,
            ),
            label: Text(
              'course.retry'.tr(),
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDownloadButton() {
    if (_isDownloading && _downloadProgressNotifier != null) {
      return ValueListenableBuilder<EncryptedDownloadProgress>(
        valueListenable: _downloadProgressNotifier!,
        builder: (context, progress, child) {
          return GestureDetector(
            onTap: _cancelDownload,
            child: Container(
              height: 36,
              width: 36,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.5),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: progress.progress,
                      color: Colors.white,
                      strokeWidth: 2,
                    ),
                    const FaIcon(
                      FontAwesomeIcons.xmark,
                      color: Colors.white,
                      size: 12,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    if (_isDownloaded) {
      return Container(
        height: 36,
        width: 36,
        decoration: BoxDecoration(
          color: const Color(0xFF2DBC77).withValues(alpha: 0.8),
          shape: BoxShape.circle,
        ),
        child: const Center(
          child: FaIcon(FontAwesomeIcons.check, color: Colors.white, size: 16),
        ),
      );
    }

    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _downloadVideo,
        customBorder: const CircleBorder(),
        splashColor: Colors.white.withValues(alpha: 0.3),
        highlightColor: Colors.white.withValues(alpha: 0.1),
        child: Container(
          height: 44,
          width: 44,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.6),
            shape: BoxShape.circle,
          ),
          child: const Center(
            child: FaIcon(
              FontAwesomeIcons.download,
              color: Colors.white,
              size: 18,
            ),
          ),
        ),
      ),
    );
  }

  /// Opens the discussion panel on its own, without snapshotting the video.
  ///
  /// "Ask about this moment" captures the frame and jumps to the composer, so
  /// a student who only wants to read what others asked had no way in. The web
  /// player has the same pair of buttons, with the count on this one.
  /// Opens another lesson of this lecture in place of this one, the same way
  /// the course page opens it (the player here closes first).
  void _openSiblingLesson(dynamic chapter) {
    final attrs = chapterAttributes(chapter);
    final chapterId = chapter is Map ? (chapter['id'] ?? '').toString() : '';
    if (chapterId.isEmpty) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (context) => LectureDetailScreen(
          lectureId: widget.lectureId,
          lectureTitle: widget.lectureTitle,
          chapterId: chapterId,
          chapterTitle: coerceString(attrs['title']) ??
              'course.untitled_chapter'.tr(),
          courseId: attrs['course_id']?.toString() ?? widget.courseId,
          maxViews: int.tryParse(attrs['max_views']?.toString() ?? ''),
          courseLocked: widget.courseLocked,
        ),
      ),
    );
  }

  Widget _buildDiscussionsButton() {
    final count = _discussions.length;

    return GestureDetector(
      onTap: _openAllDiscussions,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFD7DCF5)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const FaIcon(
              FontAwesomeIcons.comments,
              color: Color(0xFF3451E5),
              size: 16,
            ),
            const SizedBox(width: 10),
            Text(
              count > 0
                  ? 'course.discussions_with_count'.tr(args: ['$count'])
                  : 'course.discussions'.tr(),
              style: const TextStyle(
                color: Color(0xFF3451E5),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAskButton() {
    return GestureDetector(
      onTap: () {
        setState(() {
          _discussionBrowse = false;
          _focusDiscussionId = null;
          _discussionTab = 'comment';
        });
        _openAskMoment();
        _captureMoment();
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF3451E5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (_isCapturingMoment)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            else
              const FaIcon(
                FontAwesomeIcons.solidCommentDots,
                color: Colors.white,
                size: 16,
              ),
            const SizedBox(width: 10),
            Text(
              'course.ask_about_moment'.tr(args: [_currentTime]),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // التعديل الأساسي: فتح الـ PDF مع إيقاف الفيديو مؤقتًا
  void _openPdf(String path, String name) async {
    // Check permission before opening
    final canOpen = _canOpenChapterPdf;

    if (!canOpen) {
      // Show locked attachment dialog
      _permissionService.showLockedAttachmentDialog(
        context: context,
        chapterId: int.tryParse(widget.chapterId) ?? 0,
        courseId: widget.courseId.isEmpty ? null : widget.courseId,
        onRefresh: () {
          _loadChapterDetails();
        },
      );
      return;
    }

    String pdfUrl = path.replaceAll('\\', '/');
    if (!pdfUrl.startsWith('http')) {
      if (!pdfUrl.startsWith('/')) pdfUrl = '/$pdfUrl';
      pdfUrl = '${ApiConstants.baseUrl}$pdfUrl';
    }

    // حفظ حالة الفيديو وإيقافه
    _wasVideoPlayingBeforePdf = _isPlaying;
    _betterPlayerController?.pause();

    setState(() {
      _selectedPdfUrl = pdfUrl;
      _selectedPdfTitle = name;
      _isPdfLoading = true;
    });

    try {
      final downloadService = DownloadService();
      final fileName = '${name.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}.pdf';
      // استخدام مجلد دائم للـ PDF لتجنب الحذف المؤقت
      final result = await downloadService.downloadFile(
        url: pdfUrl,
        fileName: fileName,
        subDirectory: 'pdfs',
      );

      if (!mounted) return;

      if (result.status == DownloadStatus.completed &&
          result.localPath != null) {
        String finalPath = result.localPath!;

        // 1. Get watermark text
        final watermark = _watermarkText;
        final watermarkConfig = _featureManager.getWatermarkConfig('files');

        // 2. Apply built-in watermark if enabled
        if (watermark != null && watermarkConfig.enabled) {
          try {
            final watermarkedPath = await PdfWatermarkService().embedWatermark(
              sourcePdfPath: finalPath,
              watermarkText: watermark,
              opacity: watermarkConfig.opacity,
              fontSize: watermarkConfig.fontSize,
              rotationDeg:
                  watermarkConfig.rotation *
                  (180.0 / pi), // Convert radians to degrees
              position: watermarkConfig.position,
              color: watermarkConfig.color,
            );
            finalPath = watermarkedPath;
          } catch (e) {
            debugPrint('Error applying built-in watermark: $e');
            // Fallback to original path if watermarking fails
          }
        }

        final file = File(finalPath);

        if (await file.exists()) {
          setState(() {
            _localPdfPath = finalPath;
            _isPdfLoading = false;
          });
        } else {
          setState(() {
            _isPdfLoading = false;
            _errorMessage = 'course.pdf_file_missing'.tr();
          });
        }
      } else {
        setState(() {
          _isPdfLoading = false;
          _errorMessage = result.errorMessage ?? 'course.failed_load_pdf'.tr();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isPdfLoading = false;
          _errorMessage = 'pdf.error_loading'.tr(args: ['$e']);
        });
      }
    }
  }

  // التعديل: إغلاق الـ PDF مع استئناف الفيديو إن كان يعمل
  void _closePdf() {
    if (_wasVideoPlayingBeforePdf && _betterPlayerController != null) {
      _betterPlayerController!.play();
    }
    // Reset annotation state so the next PDF opens fresh.
    _annotationManager.discardAll();
    _currentStrokePoints.clear();
    setState(() {
      _selectedPdfUrl = null;
      _selectedPdfTitle = null;
      _localPdfPath = null;
      _isPdfLoading = false;
      _showAnnotationToolbar = false;
      _currentAnnotationMode = AnnotationMode.none;
      _pdfCurrentPage = 0;
      _pdfPageCount = 0;
      _pdfZoomLevel = 1.0;
    });
  }

  void _showGoToPageDialog() {
    if (_pdfPageCount <= 1) return;
    final controller = TextEditingController(text: _pdfCurrentPage.toString());
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'انتقال إلى صفحة',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        content: Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: '1 - $_pdfPageCount',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                ),
                onSubmitted: (value) {
                  final page = int.tryParse(value);
                  if (page != null && page >= 1 && page <= _pdfPageCount) {
                    _pdfViewerController.jumpToPage(page);
                    Navigator.pop(context);
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '/ $_pdfPageCount',
              style: const TextStyle(color: Color(0xFF6B7280)),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () {
              final page = int.tryParse(controller.text);
              if (page != null && page >= 1 && page <= _pdfPageCount) {
                _pdfViewerController.jumpToPage(page);
                Navigator.pop(context);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF3451E5),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: const Text('انتقال'),
          ),
        ],
      ),
    );
  }

  // ───────────────── PDF annotation helpers ─────────────────

  void _setPdfAnnotationMode(AnnotationMode mode) {
    setState(() {
      _currentAnnotationMode = mode;
      _currentStrokePoints.clear();
      if (mode == AnnotationMode.pen) {
        _annotationManager.isHighlighterMode = false;
      } else if (mode == AnnotationMode.highlighter) {
        _annotationManager.isHighlighterMode = true;
      }
    });
  }

  void _setPdfAnnotationColor(Color color) {
    setState(() => _annotationManager.currentColor = color);
  }

  void _setPdfStrokeWidth(double width) {
    setState(() => _annotationManager.currentStrokeWidth = width);
  }

  void _erasePdfNearbyPoints(Offset position) {
    final pageNumber = _pdfViewerController.pageNumber;
    if (pageNumber == 0) return;
    final eraseRadius = _annotationManager.currentStrokeWidth * 5;
    final annotations = _annotationManager.getAnnotationsForPage(pageNumber);
    setState(() {
      for (final stroke in annotations) {
        stroke.points.removeWhere(
          (p) => (p.offset - position).distance < eraseRadius,
        );
      }
      annotations.removeWhere((s) => s.points.isEmpty);
    });
  }

  Future<void> _savePdfCurrentStroke() async {
    if (_currentStrokePoints.length < 2) {
      _currentStrokePoints.clear();
      return;
    }
    final pageNumber = _pdfViewerController.pageNumber;
    if (pageNumber == 0) return;
    _annotationManager.addStroke(
      pageNumber,
      InkStroke(
        points: List.from(_currentStrokePoints),
        color: _annotationManager.currentColor,
        strokeWidth: _annotationManager.currentStrokeWidth,
        isHighlighter: _annotationManager.isHighlighterMode,
      ),
    );
    _currentStrokePoints.clear();
    setState(() {});
  }

  void _undoPdfAnnotation() {
    final page = _pdfViewerController.pageNumber;
    if (page == 0) return;
    _annotationManager.undo(page);
    setState(() {});
  }

  void _clearPdfCurrentPage() {
    final page = _pdfViewerController.pageNumber;
    if (page == 0) return;
    _annotationManager.clearPage(page);
    setState(() {});
  }

  // ───────────────── PDF header with annotation actions ─────────────────

  Widget _buildPdfHeader() {
    return Column(
      children: [
        // Title bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFF3F4F6),
            border: Border(bottom: BorderSide(color: Colors.grey[200]!)),
          ),
          child: Row(
            children: [
              const SizedBox(width: 8),
              const FaIcon(
                FontAwesomeIcons.filePdf,
                color: Color(0xFFE74C3C),
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _selectedPdfTitle ?? '',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: Color(0xFF1F2937),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (_isPdfLoading)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: LinearProgressIndicator(
                          backgroundColor: Colors.grey,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            Color(0xFF3451E5),
                          ),
                          minHeight: 2,
                        ),
                      ),
                  ],
                ),
              ),
              // Zoom out
              IconButton(
                icon: const Icon(
                  Icons.zoom_out,
                  size: 20,
                  color: Color(0xFF6B7280),
                ),
                tooltip: 'تصغير',
                onPressed: _pdfZoomLevel > 0.5
                    ? () {
                        setState(() {
                          _pdfZoomLevel = (_pdfZoomLevel - 0.25).clamp(
                            0.5,
                            5.0,
                          );
                          _pdfViewerController.zoomLevel = _pdfZoomLevel;
                        });
                      }
                    : null,
              ),
              // Zoom level indicator
              GestureDetector(
                onTap: () {
                  setState(() {
                    _pdfZoomLevel = 1.0;
                    _pdfViewerController.zoomLevel = 1.0;
                  });
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${(_pdfZoomLevel * 100).round()}%',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF374151),
                    ),
                  ),
                ),
              ),
              // Zoom in
              IconButton(
                icon: const Icon(
                  Icons.zoom_in,
                  size: 20,
                  color: Color(0xFF6B7280),
                ),
                tooltip: 'تكبير',
                onPressed: _pdfZoomLevel < 5.0
                    ? () {
                        setState(() {
                          _pdfZoomLevel = (_pdfZoomLevel + 0.25).clamp(
                            0.5,
                            5.0,
                          );
                          _pdfViewerController.zoomLevel = _pdfZoomLevel;
                        });
                      }
                    : null,
              ),
              // Page number input
              if (_pdfPageCount > 1)
                GestureDetector(
                  onTap: () => _showGoToPageDialog(),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: Text(
                      '$_pdfCurrentPage/$_pdfPageCount',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF374151),
                      ),
                    ),
                  ),
                ),
              // Annotation toolbar toggle
              IconButton(
                icon: FaIcon(
                  _showAnnotationToolbar
                      ? FontAwesomeIcons.penToSquare
                      : FontAwesomeIcons.highlighter,
                  size: 18,
                  color: _showAnnotationToolbar
                      ? const Color(0xFF3451E5)
                      : const Color(0xFF6B7280),
                ),
                tooltip: 'أدوات التعليق',
                onPressed: () {
                  setState(() {
                    _showAnnotationToolbar = !_showAnnotationToolbar;
                    if (!_showAnnotationToolbar) {
                      _currentAnnotationMode = AnnotationMode.none;
                    }
                  });
                },
              ),
              // Undo
              if (_showAnnotationToolbar)
                IconButton(
                  icon: const FaIcon(FontAwesomeIcons.rotateLeft, size: 16),
                  tooltip: 'تراجع',
                  onPressed:
                      _annotationManager.canUndo(
                        _pdfViewerController.pageNumber,
                      )
                      ? _undoPdfAnnotation
                      : null,
                ),
              // Clear page
              if (_showAnnotationToolbar)
                IconButton(
                  icon: const FaIcon(
                    FontAwesomeIcons.trash,
                    size: 16,
                    color: Color(0xFFEF4444),
                  ),
                  tooltip: 'مسح الصفحة',
                  onPressed: _clearPdfCurrentPage,
                ),
              // Close
              IconButton(
                onPressed: _closePdf,
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
        ),
        // Annotation toolbar (shown when toggled)
        if (_showAnnotationToolbar) _buildPdfAnnotationToolbar(),
      ],
    );
  }

  Widget _buildPdfAnnotationToolbar() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Colors.grey[200]!)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Mode buttons + stroke width
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                _buildPdfModeButton(
                  FontAwesomeIcons.pen,
                  'قلم',
                  AnnotationMode.pen,
                  Colors.red,
                ),
                _buildPdfModeButton(
                  FontAwesomeIcons.highlighter,
                  'تحديد',
                  AnnotationMode.highlighter,
                  Colors.amber,
                ),
                _buildPdfModeButton(
                  FontAwesomeIcons.eraser,
                  'ممحاة',
                  AnnotationMode.eraser,
                  Colors.grey,
                ),
                const SizedBox(width: 8),
                Container(height: 36, width: 1, color: Colors.grey[300]),
                const SizedBox(width: 8),
                const Text(
                  'سُمك',
                  style: TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
                ),
                SizedBox(
                  width: 90,
                  child: Slider(
                    value: _annotationManager.currentStrokeWidth,
                    min: 1,
                    max: 10,
                    activeColor: const Color(0xFF3451E5),
                    onChanged: _setPdfStrokeWidth,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          // Color palette
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: _annotationColors.map((color) {
                final isSelected = _annotationManager.currentColor == color;
                return Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: GestureDetector(
                    onTap: () => _setPdfAnnotationColor(color),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: isSelected ? 34 : 28,
                      height: isSelected ? 34 : 28,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected
                              ? Colors.black87
                              : Colors.transparent,
                          width: 2.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.18),
                            blurRadius: 4,
                          ),
                        ],
                      ),
                      child: isSelected
                          ? const Icon(
                              Icons.check,
                              color: Colors.white,
                              size: 16,
                            )
                          : null,
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPdfModeButton(
    FaIconData icon,
    String label,
    AnnotationMode mode,
    Color activeColor,
  ) {
    final isSelected = _currentAnnotationMode == mode;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        onTap: () =>
            _setPdfAnnotationMode(isSelected ? AnnotationMode.none : mode),
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? activeColor.withValues(alpha: 0.15)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected
                  ? activeColor
                  : Colors.grey.withValues(alpha: 0.3),
              width: 1.5,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FaIcon(
                icon,
                size: 18,
                color: isSelected ? activeColor : Colors.grey[600],
              ),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10,
                  color: isSelected ? activeColor : Colors.grey[600],
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ───────────────── Embedded PDF viewer with drawing overlay ─────────────────

  Widget _buildEmbeddedPdfViewer() {
    if (_localPdfPath == null || !File(_localPdfPath!).existsSync()) {
      return SizedBox(
        width: double.infinity,
        child: Container(
          color: Colors.white,
          child: Column(children: [_buildPdfHeader()]),
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      child: Container(
        color: Colors.white,
        child: Column(
          children: [
            _buildPdfHeader(),
            Expanded(
              child: Stack(
                children: [
                  // PDF viewer
                  KeyedSubtree(
                    key: ValueKey(_localPdfPath),
                    child: SfPdfViewer.file(
                      File(_localPdfPath!),
                      controller: _pdfViewerController,
                      key: _pdfViewerKey,
                      enableTextSelection:
                          _currentAnnotationMode == AnnotationMode.none,
                      enableDocumentLinkAnnotation: true,
                      enableHyperlinkNavigation: true,
                      onDocumentLoaded: (details) {
                        setState(() {
                          _pdfPageCount = details.document.pages.count;
                          _pdfCurrentPage = _pdfViewerController.pageNumber;
                        });
                      },
                      onPageChanged: (details) {
                        setState(() {
                          _pdfCurrentPage = details.newPageNumber;
                        });
                      },
                    ),
                  ),
                  // Drawing overlay — active only when a mode is selected
                  if (_showAnnotationToolbar &&
                      _currentAnnotationMode != AnnotationMode.none)
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (d) {
                          if (_currentAnnotationMode == AnnotationMode.eraser) {
                            _erasePdfNearbyPoints(d.localPosition);
                          } else {
                            setState(() {
                              _currentStrokePoints.add(
                                AnnotationPoint(
                                  offset: d.localPosition,
                                  color: _annotationManager.currentColor,
                                  strokeWidth:
                                      _annotationManager.currentStrokeWidth,
                                  isHighlighter:
                                      _annotationManager.isHighlighterMode,
                                ),
                              );
                            });
                          }
                        },
                        onPanUpdate: (d) {
                          if (_currentAnnotationMode == AnnotationMode.eraser) {
                            _erasePdfNearbyPoints(d.localPosition);
                          } else {
                            setState(() {
                              _currentStrokePoints.add(
                                AnnotationPoint(
                                  offset: d.localPosition,
                                  color: _annotationManager.currentColor,
                                  strokeWidth:
                                      _annotationManager.currentStrokeWidth,
                                  isHighlighter:
                                      _annotationManager.isHighlighterMode,
                                ),
                              );
                            });
                          }
                        },
                        onPanEnd: (_) async {
                          if (_currentAnnotationMode != AnnotationMode.eraser) {
                            await _savePdfCurrentStroke();
                          }
                        },
                        child: CustomPaint(
                          size: Size.infinite,
                          painter: _PdfAnnotationPainter(
                            currentStrokePoints: _currentStrokePoints,
                            pageAnnotations: _annotationManager
                                .getAnnotationsForPage(
                                  _pdfViewerController.pageNumber,
                                ),
                          ),
                        ),
                      ),
                    ),
                  // Page navigation bar at bottom
                  if (_pdfPageCount > 1)
                    Positioned(
                      bottom: 12,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Previous page
                              GestureDetector(
                                onTap: _pdfCurrentPage > 1
                                    ? () {
                                        _pdfViewerController.previousPage();
                                      }
                                    : null,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Icon(
                                    Icons.chevron_left,
                                    color: _pdfCurrentPage > 1
                                        ? Colors.white
                                        : Colors.white38,
                                    size: 20,
                                  ),
                                ),
                              ),
                              // Tappable page number to jump
                              GestureDetector(
                                onTap: () => _showGoToPageDialog(),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: Text(
                                    '$_pdfCurrentPage / $_pdfPageCount',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                              // Next page
                              GestureDetector(
                                onTap: _pdfCurrentPage < _pdfPageCount
                                    ? () {
                                        _pdfViewerController.nextPage();
                                      }
                                    : null,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Icon(
                                    Icons.chevron_right,
                                    color: _pdfCurrentPage < _pdfPageCount
                                        ? Colors.white
                                        : Colors.white38,
                                    size: 20,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _startQuiz(int quizId, dynamic quizData) async {
    if (quizId == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('course.invalid_quiz_id'.tr()),
          backgroundColor: const Color(0xFFFF4B4B),
        ),
      );
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(
        child: CircularProgressIndicator(color: Color(0xFF2DBC77)),
      ),
    );

    final examRepository = ExamRepository();
    final attemptResult = await examRepository.startQuizAttempt(quizId);

    if (!mounted) return;
    Navigator.pop(context);

    if (attemptResult['success']) {
      final attempt = attemptResult['data'] as QuizAttempt;
      final quiz = Quiz.fromJson(quizData);
      _betterPlayerController?.pause();
      _audioPlayer.pause();
      _recordedPlayer.pause();

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => QuizScreen(quiz: quiz, attempt: attempt),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            attemptResult['message'] ?? 'course.failed_start_quiz'.tr(),
          ),
          backgroundColor: const Color(0xFFFF4B4B),
        ),
      );
    }
  }

  String _resolveAudioUrl(String url) {
    if (url.startsWith('http://') || url.startsWith('https://')) {
      return url;
    }
    final cleanUrl = url.replaceAll('\\', '/');
    if (cleanUrl.startsWith('/')) {
      return '${ApiConstants.baseUrl}$cleanUrl';
    }
    return '${ApiConstants.baseUrl}/$cleanUrl';
  }
}

class _FullScreenVideoPlayer extends StatefulWidget {
  final BetterPlayerController sourceController;
  final String? studentCode;
  final String? phone;
  final FeatureManager featureManager;
  final VoidCallback? onExit;

  /// The inline player's "still watching?" notice, shown here too while the
  /// lecture is fullscreen — same clock, same button.
  final ValueListenable<int?> stillWatchingPrompt;
  final Duration stillWatchingPromptDuration;
  final VoidCallback onStillWatching;
  final ValueListenable<int> sleepPauses;

  /// The server-side view count, so its badges and "continue or start over"
  /// question show while the lecture is fullscreen too.
  final ServerWatchSession? watchSession;

  const _FullScreenVideoPlayer({
    required this.sourceController,
    required this.studentCode,
    required this.phone,
    required this.featureManager,
    required this.stillWatchingPrompt,
    required this.stillWatchingPromptDuration,
    required this.onStillWatching,
    required this.sleepPauses,
    this.watchSession,
    this.onExit,
  });

  @override
  State<_FullScreenVideoPlayer> createState() => _FullScreenVideoPlayerState();
}

class _FullScreenVideoPlayerState extends State<_FullScreenVideoPlayer> {
  bool _exitCalled = false;
  bool _showControls = true;
  bool _isProcessingAskMoment = false;
  Timer? _hideControlsTimer;

  @override
  void initState() {
    super.initState();
    _enterFullScreenMode();
    // The packaged controls are off, so the chrome is shown on entry and then
    // hidden by the same auto-hide the inline player uses.
    _startHideControlsTimer();
    widget.sleepPauses.addListener(_revealControls);
  }

  @override
  void dispose() {
    widget.sleepPauses.removeListener(_revealControls);
    _hideControlsTimer?.cancel();
    if (!_exitCalled) {
      _exitFullScreenMode();
    }
    super.dispose();
  }

  void _startHideControlsTimer() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
      // A paused video keeps its controls, like the inline player: the exit
      // button lives in that bar, so hiding it on a paused screen leaves the
      // student nothing to leave fullscreen with.
      if (mounted && (widget.sourceController.isPlaying() ?? false)) {
        setState(() => _showControls = false);
      }
    });
  }

  /// Shows the chrome and restarts the auto-hide countdown.
  void _revealControls() {
    if (!mounted) return;
    setState(() => _showControls = true);
    _startHideControlsTimer();
  }

  void _onVideoTap() {
    if (_showControls) {
      _hideControlsTimer?.cancel();
      setState(() => _showControls = false);
      return;
    }
    _revealControls();
  }

  Future<void> _enterFullScreenMode() async {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  Future<void> _exitFullScreenMode({bool resumePlay = true}) async {
    if (_exitCalled) return;
    _exitCalled = true;

    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

    widget.onExit?.call();

    if (resumePlay) {
      try {
        final isInit = widget.sourceController.isVideoInitialized() ?? false;
        if (isInit) {
          await widget.sourceController.play();
        }
      } catch (e) {
        debugPrint('[Fullscreen] Error resuming source: $e');
      }
    }
  }

  void _pop() {
    Navigator.of(context).pop();
  }

  Future<void> _onAskMomentPressed() async {
    if (_isProcessingAskMoment) return;
    setState(() => _isProcessingAskMoment = true);

    try {
      await widget.sourceController.pause();
    } catch (_) {}

    final momentSeconds =
        widget
            .sourceController
            .videoPlayerController
            ?.value
            .position
            .inSeconds ??
        0;

    await _exitFullScreenMode(resumePlay: false);

    if (mounted) {
      Navigator.of(context).pop(momentSeconds);
    }
  }

  Widget _buildAskMomentAction() {
    return Semantics(
      button: true,
      label: 'course.ask_this_moment'.tr(),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _isProcessingAskMoment ? null : _onAskMomentPressed,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            constraints: const BoxConstraints(minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            margin: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.25),
                width: 1,
              ),
            ),
            child: _isProcessingAskMoment
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.add_comment_outlined,
                        color: Colors.white,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'course.ask_this_moment'.tr(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop && !_exitCalled) {
          await _exitFullScreenMode();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              // Opaque: the video surface ignores touches, so a tap anywhere on
              // the screen must still land here to bring the controls back.
              behavior: HitTestBehavior.opaque,
              onTap: _onVideoTap,
              child: WatermarkWrapper(
                type: WatermarkType.chapters,
                studentCode: widget.studentCode,
                phone: widget.phone,
                featureManager: widget.featureManager,
                child: BetterPlayer(controller: widget.sourceController),
              ),
            ),
            Positioned.fill(
              child: LearnooVideoControls(
                controller: widget.sourceController,
                visible: _showControls,
                onInteraction: _revealControls,
                isFullScreen: true,
                onToggleFullScreen: _pop,
                leadingAction: _buildAskMomentAction(),
              ),
            ),
            Positioned.fill(
              child: StillWatchingPrompt(
                secondsLeft: widget.stillWatchingPrompt,
                total: widget.stillWatchingPromptDuration,
                onStillWatching: widget.onStillWatching,
              ),
            ),
            Positioned.fill(
              child: CaptureBlockedNotice(
                active: ScreenProtectionService().mediaCaptureActive,
              ),
            ),
            if (widget.watchSession != null)
              Positioned.fill(
                child: SafeArea(
                  child: ViewMeterOverlay(
                    session: widget.watchSession!,
                    controlsVisible: _showControls,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// CustomPainter that renders the live annotation strokes on top of the PDF.
///
/// Identical in logic to the private `_AnnotationPainter` inside
/// [PdfReviewerScreen] — kept separate so both screens remain self-contained.
class _PdfAnnotationPainter extends CustomPainter {
  final List<AnnotationPoint> currentStrokePoints;
  final List<InkStroke> pageAnnotations;

  const _PdfAnnotationPainter({
    required this.currentStrokePoints,
    required this.pageAnnotations,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in pageAnnotations) {
      _drawStroke(
        canvas,
        stroke.points,
        stroke.color,
        stroke.strokeWidth,
        stroke.isHighlighter,
      );
    }
    if (currentStrokePoints.isNotEmpty) {
      _drawStroke(
        canvas,
        currentStrokePoints,
        currentStrokePoints.first.color,
        currentStrokePoints.first.strokeWidth,
        currentStrokePoints.first.isHighlighter,
      );
    }
  }

  void _drawStroke(
    Canvas canvas,
    List<AnnotationPoint> points,
    Color color,
    double strokeWidth,
    bool isHighlighter,
  ) {
    if (points.isEmpty) return;
    for (int i = 0; i < points.length - 1; i++) {
      final p = points[i];
      final next = points[i + 1];
      if ((p.offset - next.offset).distance > 50) continue;
      final paint = Paint()
        ..color = isHighlighter ? color.withValues(alpha: 0.3) : color
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      canvas.drawLine(p.offset, next.offset, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
