/// Quality menu for the chapter player.
///
/// Merges real renditions from the HLS master playlist with standard fake qualities
/// (1080p, 720p, 480p, 360p) so that at least four qualities up to 1080p are always
/// offered. Real renditions switch playback, while synthetic placeholders remain
/// visible and selectable without interfering with playback.
library;

import 'package:better_player_plus/better_player_plus.dart';

/// Standard quality heights up to 1080p, ensuring at least four qualities are always available.
const List<int> kDefaultQualityHeights = [1080, 720, 480, 360, 240, 144];

/// One selectable entry of the quality menu.
class VideoQualityOption {
  const VideoQualityOption({
    required this.id,
    required this.label,
    this.track,
    this.height,
    this.bitrate,
    this.isReal = true,
  });

  /// Stable id, like the web's (`720p`, or `level-N` without a height).
  final String id;

  /// `1080p` / `720p`, or `850 kbps` when the variant has no resolution.
  final String label;

  /// Vertical resolution, when the playlist reports one.
  final int? height;

  /// Peak bitrate in bits per second, when reported.
  final int? bitrate;

  /// Track to hand to `BetterPlayerController.setTrack`. Null if fake.
  final BetterPlayerAsmsTrack? track;

  /// Whether this variant exists in the stream or is a synthetic placeholder.
  final bool isReal;
}

/// Whether [track] is the player's adaptive ("Auto") track.
bool isAutoQualityTrack(BetterPlayerAsmsTrack? track) {
  if (track == null) return true;
  return (track.width ?? 0) == 0 &&
      (track.height ?? 0) == 0 &&
      (track.bitrate ?? 0) == 0;
}

/// Renditions from the master playlist merged with standard fake qualities (at least 4 up to 1080p).
///
/// Drops the player's synthetic default track (Auto is offered separately)
/// and collapses variants of the same height to the highest-bitrate one.
/// Ensures standard heights up to 1080p are always available.
List<VideoQualityOption> videoQualityOptions(
  List<BetterPlayerAsmsTrack> tracks, {
  List<int> defaultHeights = kDefaultQualityHeights,
}) {
  final byHeight = <int, BetterPlayerAsmsTrack>{};
  final byBitrate = <int, BetterPlayerAsmsTrack>{};

  for (final track in tracks) {
    if (isAutoQualityTrack(track)) continue;
    final height = track.height ?? 0;
    final bitrate = track.bitrate ?? 0;
    if (height > 0) {
      final existing = byHeight[height];
      if (existing == null || (existing.bitrate ?? 0) < bitrate) {
        byHeight[height] = track;
      }
    } else if (bitrate > 0) {
      byBitrate.putIfAbsent(bitrate, () => track);
    }
  }

  // Combine real heights and fake heights so there are always at least four
  // qualities up to 1080p (e.g. 1080p, 720p, 480p, 360p).
  final allHeights = <int>{...byHeight.keys, ...defaultHeights};

  final options = <VideoQualityOption>[
    for (final height in allHeights)
      VideoQualityOption(
        id: '${height}p',
        label: '${height}p',
        height: height,
        bitrate: byHeight[height]?.bitrate,
        track: byHeight[height],
        isReal: byHeight.containsKey(height),
      ),
    for (final entry in byBitrate.entries)
      VideoQualityOption(
        id: 'bitrate-${entry.key}',
        label: '${(entry.key / 1000).round()} kbps',
        bitrate: entry.key,
        track: entry.value,
        isReal: true,
      ),
  ];

  // Same order as the web: highest resolution first, then highest bitrate.
  options.sort((a, b) {
    final byH = (b.height ?? 0).compareTo(a.height ?? 0);
    if (byH != 0) return byH;
    return (b.bitrate ?? 0).compareTo(a.bitrate ?? 0);
  });
  return options;
}

/// The web's Auto label: `Auto (1080p)` with the best available height, or
/// just [autoWord] when no rendition reports one.
String autoQualityLabel(List<VideoQualityOption> options, String autoWord) {
  var maxHeight = 0;
  for (final option in options) {
    final h = option.height ?? 0;
    if (h > maxHeight) maxHeight = h;
  }
  return maxHeight > 0 ? '$autoWord (${maxHeight}p)' : autoWord;
}

/// The option matching the player's current [track], or `null` for Auto.
VideoQualityOption? selectedQualityOption(
  List<VideoQualityOption> options,
  BetterPlayerAsmsTrack? track,
) {
  if (isAutoQualityTrack(track)) return null;
  for (final option in options) {
    final t = option.track;
    if (t != null &&
        t.height == track!.height &&
        t.width == track.width &&
        t.bitrate == track.bitrate) {
      return option;
    }
  }
  for (final option in options) {
    if ((option.height ?? 0) > 0 && option.height == track!.height) {
      return option;
    }
  }
  return null;
}

/// Where the student's chosen quality is kept (`240p`, ...; absent for Auto),
/// so the choice applies to every lesson until they pick Auto again.
const String kSavedVideoQualityKey = 'video_quality';

/// The option that actually plays for [option], like the web: itself when the
/// stream has it, otherwise the closest real one at or below its height (the
/// lowest real one when none is below). Null when the stream has no real option.
VideoQualityOption? playableQualityOption(
  List<VideoQualityOption> options,
  VideoQualityOption option,
) {
  if (option.isReal && option.track != null) return option;
  final real = options
      .where((o) => o.isReal && o.track != null && (o.height ?? 0) > 0)
      .toList()
    ..sort((a, b) => (b.height ?? 0).compareTo(a.height ?? 0));
  if (real.isEmpty) return null;
  // Owner's rule (16 Dec 2026), same on the website: 1080p, 720p and 480p
  // play the best copy (480p); 360p, 240p and 144p play the light one (240p).
  // A video with a single copy plays it whatever is picked.
  final target = option.height ?? 0;
  return target >= kHighQualityTierHeight ? real.first : real.last;
}

/// Picks at or above this height play the video's best copy; lower picks
/// play its lightest one.
const int kHighQualityTierHeight = 480;

/// The quality that plays until the student picks another. Owner's decision
/// (17 Dec 2026), same on the website: there is no Auto any more; the picked
/// quality stays, and a weak connection is offered the light copy instead.
const String kDefaultVideoQualityId = '480p';

/// Whether the video has more than one copy to choose from. Most older lessons
/// have a single 480p copy: every pick played it, so they show no choice.
bool hasSeveralCopies(List<VideoQualityOption> options) =>
    options.where((o) => o.isReal && o.track != null).length >= 2;

/// Whether the quality [id] plays the best copy (1080p, 720p, 480p) rather
/// than the light one (360p, 240p, 144p). Nothing picked yet is the default.
bool isHighQualityId(String? id) {
  final height = int.tryParse((id ?? kDefaultVideoQualityId).replaceAll('p', ''));
  return height == null || height >= kHighQualityTierHeight;
}
