import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/core/services/video_thumbnail_service.dart';

void main() {
  test('lesson HLS routes are never handed to the frame extractor', () {
    expect(VideoThumbnailService.isExtractable('https://api.learnoo.app/hls/chapter/1159/playlist'), isFalse);
    expect(VideoThumbnailService.isExtractable('https://api.learnoo.app/hls/chapter/1159/playlist/playlist_0_1000.m3u8?signature=x'), isFalse);
    expect(VideoThumbnailService.isExtractable('https://cdn.example.com/video.m3u8'), isFalse);
    expect(VideoThumbnailService.isExtractable(''), isFalse);
  });

  test('plain video files still get a thumbnail', () {
    expect(VideoThumbnailService.isExtractable('https://api.learnoo.app/storage/discussions/clip.mp4'), isTrue);
    expect(VideoThumbnailService.isExtractable('https://api.learnoo.app/v1/chapter/12/original-video?expires=1&signature=x'), isTrue);
  });
}
