import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/core/services/offline_video_cipher.dart';

Uint8List _bytes(int length, {int seed = 3}) {
  final random = Random(seed);
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

/// A download is sealed piece by piece while it arrives (no plain file on
/// disk), and an interrupted one carries on from its checkpoint; either way
/// the result opens exactly like a container from `encryptFile`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late OfflineVideoCipher cipher;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('offline_writer_test');
    cipher = OfflineVideoCipher();
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  File file(String name) => File('${tempDir.path}/$name');

  Future<Uint8List> open(File container, String videoId) async {
    final out = file('out.mp4');
    await cipher.decryptFile(
      source: container,
      destination: out,
      videoId: videoId,
    );
    return out.readAsBytes();
  }

  test('pieces sealed as they arrive read back as the whole lecture', () async {
    const id = 'c1_ch1';
    final pieces = [_bytes(5000, seed: 1), _bytes(0), _bytes(2 << 20, seed: 2), _bytes(77, seed: 4)];
    final dest = file('video.enc');
    final writer = await OfflineVideoWriter.open(cipher: cipher, destination: dest, videoId: id);
    for (var i = 0; i < pieces.length; i++) {
      await writer.add(pieces[i], isFinal: i == pieces.length - 1);
      await writer.checkpoint(i + 1, pieces.length);
    }
    final size = await writer.finish();

    expect(await dest.length(), size);
    expect(await OfflineVideoWriter.partFileFor(dest).exists(), isFalse);
    expect(await OfflineVideoWriter.stateFileFor(dest).exists(), isFalse);
    expect(await open(dest, id), [for (final p in pieces) ...p]);
  });

  test('an interrupted download resumes from its checkpoint', () async {
    const id = 'c1_ch2';
    final pieces = [for (var i = 0; i < 6; i++) _bytes(30000 + i, seed: i + 10)];
    final dest = file('video.enc');

    var writer = await OfflineVideoWriter.open(cipher: cipher, destination: dest, videoId: id);
    for (var i = 0; i < 3; i++) {
      await writer.add(pieces[i]);
      await writer.checkpoint(i + 1, pieces.length);
    }
    // A piece written after the last checkpoint (the app died mid-way) is cut.
    await writer.add(_bytes(999, seed: 99));
    await writer.close();

    final checkpoint = await OfflineVideoWriter.readCheckpoint(dest, id);
    expect(checkpoint?.done, 3);
    expect(await OfflineVideoWriter.readCheckpoint(dest, 'other'), isNull);

    writer = await OfflineVideoWriter.open(cipher: cipher, destination: dest, videoId: id, resume: checkpoint);
    for (var i = checkpoint!.done; i < pieces.length; i++) {
      await writer.add(pieces[i], isFinal: i == pieces.length - 1);
    }
    await writer.finish();

    expect(await open(dest, id), [for (final p in pieces) ...p]);
  });

  test('an unfinished container never opens, and discard removes it', () async {
    const id = 'c1_ch3';
    final dest = file('video.enc');
    final writer = await OfflineVideoWriter.open(cipher: cipher, destination: dest, videoId: id);
    await writer.add(_bytes(4000));
    await writer.checkpoint(1, 2);
    await writer.close();

    final part = OfflineVideoWriter.partFileFor(dest);
    await expectLater(
      cipher.decryptFile(source: part, destination: file('x.mp4'), videoId: id),
      throwsA(isA<OfflineCipherException>()),
    );
    expect(await file('x.mp4').exists(), isFalse);

    await OfflineVideoWriter.discard(dest);
    expect(await part.exists(), isFalse);
    expect(await OfflineVideoWriter.stateFileFor(dest).exists(), isFalse);
  });

  test('a container is bound to its lesson', () async {
    final dest = file('video.enc');
    final writer = await OfflineVideoWriter.open(cipher: cipher, destination: dest, videoId: 'c1_ch4');
    await writer.add(_bytes(100), isFinal: true);
    await writer.finish();
    await expectLater(open(dest, 'c1_ch5'), throwsA(isA<OfflineCipherException>()));
  });
}
