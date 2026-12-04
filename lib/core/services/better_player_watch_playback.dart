import 'package:better_player_plus/better_player_plus.dart';

import 'server_watch_session.dart';

/// Lets [ServerWatchSession] follow the app's lecture player.
class BetterPlayerWatchPlayback implements WatchPlayback {
  BetterPlayerWatchPlayback(this.controller);

  final BetterPlayerController controller;

  @override
  Duration get position =>
      controller.videoPlayerController?.value.position ?? Duration.zero;

  @override
  Duration get duration =>
      controller.videoPlayerController?.value.duration ?? Duration.zero;

  @override
  bool get isPlaying =>
      controller.videoPlayerController?.value.isPlaying ?? false;

  @override
  Future<void> pause() async => controller.pause();

  @override
  Future<void> play() async => controller.play();

  @override
  Future<void> seekTo(Duration position) async => controller.seekTo(position);
}
