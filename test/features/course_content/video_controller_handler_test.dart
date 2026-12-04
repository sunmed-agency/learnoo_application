import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/course_content/presentation/screens/lecture_detail_screen.dart';

/// The native side of better_player, faked: records every call and lets the
/// test decide when a player finishes loading.
class _FakeNativePlayer {
  final List<String> calls = [];
  final Map<int, MockStreamHandlerEventSink> _events = {};
  int _nextId = 1;

  /// Native players created and not yet released.
  final Set<int> alive = {};

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('better_player_channel'),
      (call) async {
        final args = call.arguments is Map ? call.arguments as Map : const {};
        final id = args['textureId'] as int?;
        calls.add(id == null ? call.method : '${call.method}:$id');
        switch (call.method) {
          case 'create':
            final textureId = _nextId++;
            alive.add(textureId);
            messenger.setMockStreamHandler(
              EventChannel('better_player_channel/videoEvents$textureId'),
              MockStreamHandler.inline(
                onListen: (_, sink) => _events[textureId] = sink,
              ),
            );
            return {'textureId': textureId};
          case 'dispose':
            alive.remove(id);
            return null;
          case 'position':
          case 'absolutePosition':
            return 0;
          default:
            return null;
        }
      },
    );
  }

  /// The player [textureId] finished loading.
  void initialized(int textureId) {
    _events[textureId]?.success({
      'event': 'initialized',
      'duration': 600000,
      'width': 1280.0,
      'height': 720.0,
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeNativePlayer native;
  late VideoControllerHandler handler;
  late int errors;
  late int timeouts;

  setUp(() {
    native = _FakeNativePlayer()..install();
    handler = VideoControllerHandler();
    errors = 0;
    timeouts = 0;
  });

  Future<dynamic> open(String url) => handler.initialize(
    videoUrl: url,
    onError: () => errors++,
    onBufferingStart: () {},
    onBufferingEnd: () {},
    onTimeout: () => timeouts++,
  );

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('releasing the player really frees the native one', () async {
    final opening = open('https://api.example/storage/chapter-1-480.mp4');
    await settle();
    native.initialized(1);
    expect(await opening, isNotNull);
    expect(native.alive, {1});

    await handler.dispose();
    await settle();

    // Before the fix only `pause` reached the native side: with
    // autoDispose off, BetterPlayer's dispose() did nothing.
    expect(native.calls, containsAllInOrder(['pause:1', 'dispose:1']));
    expect(native.alive, isEmpty);
  });

  test(
    'opening again while the first is still loading leaves one player',
    () async {
      final first = open('https://api.example/storage/chapter-1-480.mp4');
      await settle();

      // A slow start: the screen moves on before player 1 has loaded.
      final second = open('https://api.example/storage/chapter-1-480.mp4');
      await settle();

      // The first answer is "replaced", not an error and not a timeout, so
      // nothing starts yet another player.
      expect(await first, isNull);
      expect(errors, 0);
      expect(timeouts, 0);
      expect(native.alive, {2});

      // Player 1 finishing late must not take over (or start playing).
      native.initialized(1);
      native.initialized(2);
      expect(await second, isNotNull);
      expect(native.alive, {2});
      expect(native.calls, isNot(contains('play:1')));
    },
  );

  test('three rebuilds in a row still leave a single player', () async {
    for (var i = 0; i < 3; i++) {
      unawaited(open('https://api.example/storage/chapter-1-480.mp4'));
      await settle();
    }
    final last = open('https://api.example/storage/chapter-1-480.mp4');
    await settle();
    native.initialized(4);
    expect(await last, isNotNull);
    expect(native.alive, {4});
  });
}

