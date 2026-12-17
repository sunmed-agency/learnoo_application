import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/course_content/domain/video_quality.dart';

BetterPlayerAsmsTrack track(int w, int h, int bitrate) =>
    BetterPlayerAsmsTrack('', w, h, bitrate, 0, '', '');

void main() {
  test('lists real and fake renditions, highest first, ensuring at least four qualities', () {
    final options = videoQualityOptions([
      BetterPlayerAsmsTrack.defaultTrack(),
      track(854, 480, 1200000),
      track(1920, 1080, 5000000),
      track(1280, 720, 2800000),
    ]);
    expect(options.map((o) => o.label), ['1080p', '720p', '480p', '360p', '240p', '144p']);
    expect(options.firstWhere((o) => o.id == '1080p').isReal, isTrue);
    expect(options.firstWhere((o) => o.id == '720p').isReal, isTrue);
    expect(options.firstWhere((o) => o.id == '480p').isReal, isTrue);
    expect(options.firstWhere((o) => o.id == '360p').isReal, isFalse);
    expect(autoQualityLabel(options, 'Auto'), 'Auto (1080p)');
  });

  test('a single-rendition stream offers at least four qualities up to 1080p (plus Auto)', () {
    final options = videoQualityOptions([
      BetterPlayerAsmsTrack.defaultTrack(),
      track(854, 480, 1200000),
    ]);
    expect(options.map((o) => o.label), ['1080p', '720p', '480p', '360p', '240p', '144p']);
    expect(options.firstWhere((o) => o.id == '480p').isReal, isTrue);
    expect(options.firstWhere((o) => o.id == '1080p').isReal, isFalse);
    expect(options.firstWhere((o) => o.id == '720p').isReal, isFalse);
    expect(options.firstWhere((o) => o.id == '360p').isReal, isFalse);
    expect(autoQualityLabel(options, 'Auto'), 'Auto (1080p)');
  });

  test('progressive stream always offers at least four fake qualities up to 1080p', () {
    final options = videoQualityOptions(const []);
    expect(options.map((o) => o.label), ['1080p', '720p', '480p', '360p', '240p', '144p']);
    expect(options.every((o) => !o.isReal), isTrue);
    expect(autoQualityLabel(options, 'Auto'), 'Auto (1080p)');
  });

  test('same height collapses to the highest bitrate', () {
    final options = videoQualityOptions([
      track(1280, 720, 2000000),
      track(1280, 720, 3000000),
    ]);
    final opt720 = options.firstWhere((o) => o.id == '720p');
    expect(opt720.bitrate, 3000000);
    expect(opt720.isReal, isTrue);
    expect(options.map((o) => o.label), ['1080p', '720p', '480p', '360p', '240p', '144p']);
  });

  test('a variant without resolution is labelled by bitrate', () {
    final options = videoQualityOptions([track(0, 0, 850000)]);
    expect(options.any((o) => o.label == '850 kbps' && o.isReal), isTrue);
  });

  test('selection follows the player track; default means Auto', () {
    final options = videoQualityOptions([
      track(1280, 720, 2800000),
      track(854, 480, 1200000),
    ]);
    expect(selectedQualityOption(options, null), isNull);
    expect(
      selectedQualityOption(options, BetterPlayerAsmsTrack.defaultTrack()),
      isNull,
    );
    expect(
      selectedQualityOption(options, track(854, 480, 1200000))?.label,
      '480p',
    );
    expect(isAutoQualityTrack(BetterPlayerAsmsTrack.defaultTrack()), isTrue);
  });

  test('a quality the video lacks plays the closest one at or below it', () {
    final options = videoQualityOptions([
      BetterPlayerAsmsTrack.defaultTrack(),
      track(854, 480, 620000),
      track(426, 240, 185000),
    ]);
    VideoQualityOption pick(String id) => options.firstWhere((o) => o.id == id);
    expect(pick('240p').isReal, isTrue);
    expect(playableQualityOption(options, pick('360p'))!.id, '240p');
    expect(playableQualityOption(options, pick('1080p'))!.id, '480p');
    expect(playableQualityOption(options, pick('240p'))!.id, '240p');
    // Owner's tiers: 1080/720/480 → 480p, 360/240/144 → 240p.
    expect(playableQualityOption(options, pick('720p'))!.id, '480p');
    expect(playableQualityOption(options, pick('144p'))!.id, '240p');
  });

  test('a copy with an odd height still follows the tiers', () {
    // A 4:3 source scaled to 854 wide comes out taller than 480.
    final options = videoQualityOptions([
      track(854, 640, 620000),
      track(320, 240, 185000),
    ]);
    VideoQualityOption pick(String id) => options.firstWhere((o) => o.id == id);
    expect(playableQualityOption(options, pick('480p'))!.id, '640p');
    expect(playableQualityOption(options, pick('1080p'))!.id, '640p');
    expect(playableQualityOption(options, pick('360p'))!.id, '240p');
  });

  test('an old video with only 480p plays 480p whatever is picked', () {
    final options = videoQualityOptions([track(854, 480, 1240800)]);
    final low = options.firstWhere((o) => o.id == '240p');
    expect(low.isReal, isFalse);
    expect(playableQualityOption(options, low)!.id, '480p');
    expect(playableQualityOption(videoQualityOptions(const []), low), isNull);
  });
  test('no Auto: 480p until another pick; a single copy shows no choice', () {
    expect(kDefaultVideoQualityId, '480p');
    expect(isHighQualityId(null), isTrue);
    expect(isHighQualityId('1080p'), isTrue);
    expect(isHighQualityId('480p'), isTrue);
    expect(isHighQualityId('360p'), isFalse);
    expect(isHighQualityId('144p'), isFalse);
    expect(hasSeveralCopies(videoQualityOptions([track(854, 480, 290400)])), isFalse);
    expect(
      hasSeveralCopies(videoQualityOptions([track(854, 480, 290400), track(426, 240, 140800)])),
      isTrue,
    );
  });
}
