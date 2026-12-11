import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Raised when an encrypted download cannot be trusted.
///
/// Every failure path that could mean tampering, truncation, a wrong key or a
/// file copied from another installation surfaces as this rather than as a
/// generic error, so callers can delete the file instead of retrying.
class OfflineCipherException implements Exception {
  const OfflineCipherException(this.reason);

  final String reason;

  @override
  String toString() => 'OfflineCipherException: $reason';
}

/// Authenticated encryption for downloaded lecture videos.
///
/// ## Format
///
/// A file is a header followed by a sequence of independently authenticated
/// frames:
///
/// ```
///   magic      7  bytes   "LNOOENC"
///   version    1  byte    kFormatVersion
///   salt      16  bytes   random, per file — HKDF salt
///   noncePrefix 8 bytes   random, per file
///   chunkSize  4  bytes   big-endian plaintext chunk size
///   ---- repeated ----
///   frameLen   4  bytes   big-endian length of the frame that follows
///   frame      n  bytes   AES-GCM ciphertext ‖ 128-bit tag
/// ```
///
/// ## Keys
///
/// A 32-byte installation secret is generated with the platform CSPRNG on
/// first use and kept in the platform keystore (Android EncryptedSharedPrefs,
/// iOS Keychain) — never in source, SharedPreferences or a plain file. The key
/// used for one file is
/// `HKDF-SHA256(installSecret, salt: fileSalt, info: "…|<videoId>")`, so every
/// download gets a distinct key and a file copied from another installation
/// derives a different key and fails authentication.
///
/// ## Nonces
///
/// Each frame is sealed under `noncePrefix ‖ frameIndex`. The prefix is random
/// per file and the index is unique within it, so a nonce is never reused under
/// a key. Because the key is itself per-file, reuse across files is impossible
/// too.
///
/// ## Integrity
///
/// Each frame carries its own GCM tag, and the associated data binds the format
/// version, the frame index, a final-frame flag and the video id. That means a
/// modified byte, a reordered frame, a frame lifted from another video, and a
/// truncated file are all rejected: the last frame of a truncated file is not
/// marked final, which [decryptFile] treats as tampering.
class OfflineVideoCipher {
  OfflineVideoCipher({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// Container magic, so a legacy file can never be mistaken for this format.
  static const List<int> kMagic = [0x4C, 0x4E, 0x4F, 0x4F, 0x45, 0x4E, 0x43];

  /// Bumped whenever the container layout or crypto changes.
  static const int kFormatVersion = 2;

  static const int _saltLength = 16;
  static const int _noncePrefixLength = 8;
  static const int _frameIndexLength = 4;
  static const int _macLength = 16;
  static const int _headerLength =
      7 + 1 + _saltLength + _noncePrefixLength + 4;

  /// Plaintext bytes per frame. Large enough that the per-frame tag overhead is
  /// negligible, small enough that only one frame is ever in memory.
  static const int defaultChunkSize = 1 << 20; // 1 MiB

  /// Largest frame accepted while decrypting. Guards against a corrupted length
  /// prefix asking for a multi-gigabyte allocation.
  static const int _maxFrameLength = 16 << 20; // 16 MiB

  static const String _secretStorageKey = 'offline_video_install_secret_v2';
  static const String _hkdfInfoPrefix = 'learnoo-offline-video-v2';

  static final AesGcm _aead = AesGcm.with256bits();

  Uint8List? _cachedSecret;

  // ------------------------------------------------------------------
  // Installation secret
  // ------------------------------------------------------------------

  /// The installation secret, created on first use.
  ///
  /// Generated with [SecretKeyData.random], which draws from the platform
  /// CSPRNG. A reinstall wipes the keystore entry on iOS only if the keychain
  /// item is cleared; on Android the encrypted store is removed with the app.
  /// Either way a new secret is generated and old downloads stop decrypting,
  /// which is the correct outcome — the plaintext was never meant to outlive
  /// the install.
  Future<Uint8List> installSecret() async {
    final cached = _cachedSecret;
    if (cached != null) return cached;

    final existing = await _storage.read(key: _secretStorageKey);
    if (existing != null && existing.isNotEmpty) {
      try {
        final bytes = Uint8List.fromList(base64Decode(existing));
        if (bytes.length == 32) {
          _cachedSecret = bytes;
          return bytes;
        }
      } catch (_) {
        // Unreadable entry — fall through and mint a new one.
      }
    }

    // `SecretKeyData.random` draws from the platform CSPRNG.
    final generated =
        Uint8List.fromList(SecretKeyData.random(length: 32).bytes);
    await _storage.write(
      key: _secretStorageKey,
      value: base64Encode(generated),
    );
    _cachedSecret = generated;
    return generated;
  }

  /// Drops the in-memory copy of the secret. Used by tests and on logout.
  void forgetCachedSecret() => _cachedSecret = null;

  /// Per-file key: HKDF over the installation secret, salted with this file's
  /// own salt and bound to the video id.
  Future<SecretKey> _fileKey(Uint8List salt, String videoId) async {
    final secret = await installSecret();
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    return hkdf.deriveKey(
      secretKey: SecretKey(secret),
      nonce: salt,
      info: utf8.encode('$_hkdfInfoPrefix|$videoId'),
    );
  }

  // ------------------------------------------------------------------
  // Framing helpers
  // ------------------------------------------------------------------

  static Uint8List _uint32be(int value) {
    final out = Uint8List(4);
    ByteData.view(out.buffer).setUint32(0, value, Endian.big);
    return out;
  }

  static int _readUint32be(List<int> bytes, int offset) {
    return ByteData.view(Uint8List.fromList(bytes).buffer)
        .getUint32(offset, Endian.big);
  }

  /// Nonce for frame [index]: the file's random prefix followed by the index.
  static Uint8List _frameNonce(Uint8List noncePrefix, int index) {
    final nonce = Uint8List(_noncePrefixLength + _frameIndexLength);
    nonce.setRange(0, _noncePrefixLength, noncePrefix);
    nonce.setRange(_noncePrefixLength, nonce.length, _uint32be(index));
    return nonce;
  }

  /// Associated data for frame [index].
  ///
  /// Binding the version, index, final-frame flag and video id is what makes
  /// reordering, splicing between files and truncation detectable.
  static Uint8List _frameAad({
    required int index,
    required bool isFinal,
    required String videoId,
  }) {
    final id = utf8.encode(videoId);
    final aad = BytesBuilder(copy: false)
      ..addByte(kFormatVersion)
      ..add(_uint32be(index))
      ..addByte(isFinal ? 1 : 0)
      ..add(id);
    return aad.toBytes();
  }

  // ------------------------------------------------------------------
  // Encrypt
  // ------------------------------------------------------------------

  /// Encrypts [source] into [destination].
  ///
  /// The output is written to a sibling `.part` file and renamed only once the
  /// final frame is on disk, so an interrupted encryption never leaves a file
  /// that looks complete.
  Future<void> encryptFile({
    required File source,
    required File destination,
    required String videoId,
    int chunkSize = defaultChunkSize,
    void Function(int processed, int total)? onProgress,
  }) async {
    if (chunkSize <= 0) {
      throw ArgumentError.value(chunkSize, 'chunkSize', 'must be positive');
    }

    final salt =
        Uint8List.fromList(SecretKeyData.random(length: _saltLength).bytes);
    final noncePrefix = Uint8List.fromList(
      SecretKeyData.random(length: _noncePrefixLength).bytes,
    );
    final key = await _fileKey(salt, videoId);

    final total = await source.length();
    final partial = File('${destination.path}.part');

    final input = await source.open();
    final output = await partial.open(mode: FileMode.write);

    try {
      await output.writeFrom(kMagic);
      await output.writeFrom([kFormatVersion]);
      await output.writeFrom(salt);
      await output.writeFrom(noncePrefix);
      await output.writeFrom(_uint32be(chunkSize));

      var offset = 0;
      var index = 0;

      // An empty source still gets one final frame, so a zero-length file is a
      // valid container rather than a header with nothing to authenticate.
      do {
        final remaining = total - offset;
        final take = remaining > chunkSize ? chunkSize : remaining;
        final plain = take > 0 ? await input.read(take) : const <int>[];
        final isFinal = offset + plain.length >= total;

        final box = await _aead.encrypt(
          plain,
          secretKey: key,
          nonce: _frameNonce(noncePrefix, index),
          aad: _frameAad(index: index, isFinal: isFinal, videoId: videoId),
        );

        final frame = BytesBuilder(copy: false)
          ..add(box.cipherText)
          ..add(box.mac.bytes);
        final frameBytes = frame.toBytes();

        await output.writeFrom(_uint32be(frameBytes.length));
        await output.writeFrom(frameBytes);

        offset += plain.length;
        index++;
        onProgress?.call(offset, total);

        if (isFinal) break;
      } while (offset < total);
    } finally {
      await input.close();
      await output.close();
    }

    if (await destination.exists()) {
      await destination.delete();
    }
    await partial.rename(destination.path);
  }

  // ------------------------------------------------------------------
  // Decrypt
  // ------------------------------------------------------------------

  /// True when [file] is a container written by this class.
  ///
  /// Used to keep legacy downloads out of the authenticated path: a file
  /// without the magic is never treated as securely encrypted.
  Future<bool> isSecureContainer(File file) async {
    try {
      if (!await file.exists()) return false;
      if (await file.length() < _headerLength) return false;
      final handle = await file.open();
      try {
        final head = await handle.read(kMagic.length);
        for (var i = 0; i < kMagic.length; i++) {
          if (head[i] != kMagic[i]) return false;
        }
        return true;
      } finally {
        await handle.close();
      }
    } catch (_) {
      return false;
    }
  }

  /// Decrypts [source] into [destination], verifying every frame.
  ///
  /// Throws [OfflineCipherException] when the file is not a container, was
  /// written by a different installation, has been altered, or is truncated.
  /// The partially written plaintext is removed on failure so a rejected file
  /// can never be played.
  Future<void> decryptFile({
    required File source,
    required File destination,
    required String videoId,
    void Function(int processed, int total)? onProgress,
  }) async {
    final totalCipherBytes = await source.length();
    if (totalCipherBytes < _headerLength) {
      throw const OfflineCipherException('file too short to be a container');
    }

    try {
      final header = await _readHeader(source);
      // The key comes from the platform keystore, which only this isolate can
      // reach; the frames are then opened on a background isolate so a long
      // lecture does not freeze the screen while it is prepared.
      final key = await _fileKey(header.salt, videoId);
      final keyBytes = await key.extractBytes();
      final produced = await Isolate.run(
        () => _decryptFrames(
          sourcePath: source.path,
          destinationPath: destination.path,
          keyBytes: keyBytes,
          noncePrefix: header.noncePrefix,
          videoId: videoId,
        ),
      );
      onProgress?.call(produced, produced);
    } catch (_) {
      if (await destination.exists()) {
        try {
          await destination.delete();
        } catch (_) {
          // Nothing useful to do; the caller treats the file as unusable.
        }
      }
      rethrow;
    }
  }

  /// The salt and nonce prefix of the container [file], checked for the magic,
  /// the version and a plausible chunk size.
  static Future<({Uint8List salt, Uint8List noncePrefix})> _readHeader(
    File file,
  ) async {
    final input = await file.open();
    try {
      final header = await input.read(_headerLength);
      if (header.length < _headerLength) {
        throw const OfflineCipherException('file too short to be a container');
      }
      for (var i = 0; i < kMagic.length; i++) {
        if (header[i] != kMagic[i]) {
          throw const OfflineCipherException('missing container magic');
        }
      }

      final version = header[kMagic.length];
      if (version != kFormatVersion) {
        throw OfflineCipherException('unsupported format version $version');
      }

      var cursor = kMagic.length + 1;
      final salt =
          Uint8List.fromList(header.sublist(cursor, cursor + _saltLength));
      cursor += _saltLength;
      final noncePrefix = Uint8List.fromList(
        header.sublist(cursor, cursor + _noncePrefixLength),
      );
      cursor += _noncePrefixLength;
      final chunkSize = _readUint32be(header, cursor);
      if (chunkSize <= 0 || chunkSize > _maxFrameLength) {
        throw const OfflineCipherException('implausible chunk size');
      }
      return (salt: salt, noncePrefix: noncePrefix);
    } finally {
      await input.close();
    }
  }

  /// Opens every frame of [sourcePath] into [destinationPath]; the number of
  /// plaintext bytes written. Runs on a background isolate, so it touches
  /// nothing but its arguments.
  static Future<int> _decryptFrames({
    required String sourcePath,
    required String destinationPath,
    required List<int> keyBytes,
    required Uint8List noncePrefix,
    required String videoId,
  }) async {
    final source = File(sourcePath);
    final totalCipherBytes = await source.length();
    final key = SecretKey(keyBytes);
    final input = await source.open();
    RandomAccessFile? output;

    try {
      await input.setPosition(_headerLength);
      output = await File(destinationPath).open(mode: FileMode.write);

      var index = 0;
      var produced = 0;
      var sawFinal = false;
      var position = _headerLength;

      while (position < totalCipherBytes) {
        final lengthBytes = await input.read(4);
        if (lengthBytes.length < 4) {
          throw const OfflineCipherException('truncated frame length');
        }
        position += 4;

        final frameLength = _readUint32be(lengthBytes, 0);
        if (frameLength < _macLength || frameLength > _maxFrameLength) {
          throw const OfflineCipherException('implausible frame length');
        }

        final frame = await input.read(frameLength);
        if (frame.length < frameLength) {
          throw const OfflineCipherException('truncated frame');
        }
        position += frameLength;

        final isFinal = position >= totalCipherBytes;
        final cipherText = frame.sublist(0, frame.length - _macLength);
        final mac = Mac(frame.sublist(frame.length - _macLength));

        final List<int> plain;
        try {
          plain = await _aead.decrypt(
            SecretBox(
              cipherText,
              nonce: _frameNonce(noncePrefix, index),
              mac: mac,
            ),
            secretKey: key,
            aad: _frameAad(index: index, isFinal: isFinal, videoId: videoId),
          );
        } on SecretBoxAuthenticationError {
          throw const OfflineCipherException('authentication failed');
        }

        await output.writeFrom(plain);
        produced += plain.length;
        index++;
        if (isFinal) sawFinal = true;
      }

      if (!sawFinal) {
        throw const OfflineCipherException('no final frame');
      }
      return produced;
    } finally {
      await input.close();
      await output?.close();
    }
  }

  /// Best-effort cleanup of a `.part` file left by an interrupted encryption.
  Future<void> discardPartial(File destination) async {
    final partial = File('${destination.path}.part');
    try {
      if (await partial.exists()) await partial.delete();
    } catch (error) {
      // Not fatal — the next download overwrites it.
      debugPrint('[OfflineVideoCipher] could not remove partial file');
    }
  }
}

/// Where an interrupted download stopped: [done] of [total] pieces (HLS
/// segments, or plaintext bytes of a direct file) are sealed in the first
/// [length] bytes of the `.part` file, as [frames] frames.
///
/// Holds no secret: the salt and nonce prefix sit in the container header and
/// the key is derived from the keystore, exactly as for a finished download.
class OfflineDownloadCheckpoint {
  const OfflineDownloadCheckpoint({
    required this.videoId,
    required this.done,
    required this.total,
    required this.length,
    required this.frames,
  });

  final String videoId;
  final int done;
  final int total;
  final int length;
  final int frames;

  Map<String, Object> toJson() => {
    'v': 1,
    'videoId': videoId,
    'done': done,
    'total': total,
    'length': length,
    'frames': frames,
  };

  static OfflineDownloadCheckpoint? tryParse(String text) {
    try {
      final json = jsonDecode(text);
      if (json is! Map || json['v'] != 1) return null;
      final done = json['done'], total = json['total'];
      final length = json['length'], frames = json['frames'];
      if (done is! int || total is! int || length is! int || frames is! int) {
        return null;
      }
      if (done < 0 || frames < 0 || length < OfflineVideoCipher._headerLength) {
        return null;
      }
      return OfflineDownloadCheckpoint(
        videoId: (json['videoId'] ?? '').toString(),
        done: done,
        total: total,
        length: length,
        frames: frames,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Writes a version-2 container while the download arrives, so the lecture is
/// encrypted piece by piece and no plain copy of it is ever written to disk.
///
/// The output goes to `<destination>.part`, renamed only by [finish]; after
/// each piece [checkpoint] records how far it got, so a download that was
/// interrupted (connection lost, app closed, phone restarted) carries on from
/// there instead of starting over. The file reads exactly like one written by
/// [OfflineVideoCipher.encryptFile].
class OfflineVideoWriter {
  OfflineVideoWriter._({
    required this.destination,
    required this.videoId,
    required SecretKey key,
    required Uint8List noncePrefix,
    required RandomAccessFile output,
    required int frames,
    required int length,
  }) : _key = key,
       _noncePrefix = noncePrefix,
       _output = output,
       _frames = frames,
       _length = length;

  final File destination;
  final String videoId;
  final SecretKey _key;
  final Uint8List _noncePrefix;
  final RandomAccessFile _output;
  int _frames;
  int _length;
  bool _sealed = false;
  bool _closed = false;

  static File partFileFor(File destination) => File('${destination.path}.part');
  static File stateFileFor(File destination) =>
      File('${destination.path}.part.state');

  /// The checkpoint of an interrupted download of [videoId] into
  /// [destination], or null when there is none worth resuming.
  static Future<OfflineDownloadCheckpoint?> readCheckpoint(
    File destination,
    String videoId,
  ) async {
    try {
      final state = stateFileFor(destination);
      final part = partFileFor(destination);
      if (!await state.exists() || !await part.exists()) return null;
      final checkpoint = OfflineDownloadCheckpoint.tryParse(
        await state.readAsString(),
      );
      if (checkpoint == null || checkpoint.videoId != videoId) return null;
      if (await part.length() < checkpoint.length) return null;
      return checkpoint;
    } catch (_) {
      return null;
    }
  }

  /// Starts the container, or carries on from [resume] (from
  /// [readCheckpoint]); anything past the checkpoint is cut off.
  static Future<OfflineVideoWriter> open({
    required OfflineVideoCipher cipher,
    required File destination,
    required String videoId,
    OfflineDownloadCheckpoint? resume,
  }) async {
    final part = partFileFor(destination);
    if (resume != null) {
      try {
        final header = await OfflineVideoCipher._readHeader(part);
        final key = await cipher._fileKey(header.salt, videoId);
        final output = await part.open(mode: FileMode.append);
        await output.truncate(resume.length);
        await output.setPosition(resume.length);
        return OfflineVideoWriter._(
          destination: destination,
          videoId: videoId,
          key: key,
          noncePrefix: header.noncePrefix,
          output: output,
          frames: resume.frames,
          length: resume.length,
        );
      } catch (_) {
        // Unreadable: written by another install, or damaged. Start over.
      }
    }

    final salt = Uint8List.fromList(
      SecretKeyData.random(length: OfflineVideoCipher._saltLength).bytes,
    );
    final noncePrefix = Uint8List.fromList(
      SecretKeyData.random(length: OfflineVideoCipher._noncePrefixLength).bytes,
    );
    final key = await cipher._fileKey(salt, videoId);
    final output = await part.open(mode: FileMode.write);
    final header = BytesBuilder(copy: false)
      ..add(OfflineVideoCipher.kMagic)
      ..addByte(OfflineVideoCipher.kFormatVersion)
      ..add(salt)
      ..add(noncePrefix)
      ..add(OfflineVideoCipher._uint32be(OfflineVideoCipher.defaultChunkSize));
    await output.writeFrom(header.toBytes());
    final writer = OfflineVideoWriter._(
      destination: destination,
      videoId: videoId,
      key: key,
      noncePrefix: noncePrefix,
      output: output,
      frames: 0,
      length: OfflineVideoCipher._headerLength,
    );
    try {
      final state = stateFileFor(destination);
      if (await state.exists()) await state.delete();
    } catch (_) {}
    return writer;
  }

  /// Sealed frames so far.
  int get frames => _frames;

  /// Bytes of the `.part` file so far.
  int get length => _length;

  /// Seals [plain] into one or more frames. With [isFinal] its last frame
  /// closes the container (an empty [plain] still writes that final frame).
  Future<void> add(List<int> plain, {bool isFinal = false}) async {
    if (_sealed || _closed) throw StateError('container already closed');
    const chunk = OfflineVideoCipher.defaultChunkSize;
    if (plain.isEmpty) {
      if (isFinal) await _frame(const <int>[], isFinal: true);
      return;
    }
    for (var offset = 0; offset < plain.length; offset += chunk) {
      final end = offset + chunk < plain.length ? offset + chunk : plain.length;
      final piece = offset == 0 && end == plain.length
          ? plain
          : plain.sublist(offset, end);
      await _frame(piece, isFinal: isFinal && end == plain.length);
    }
  }

  Future<void> _frame(List<int> plain, {required bool isFinal}) async {
    final box = await OfflineVideoCipher._aead.encrypt(
      plain,
      secretKey: _key,
      nonce: OfflineVideoCipher._frameNonce(_noncePrefix, _frames),
      aad: OfflineVideoCipher._frameAad(
        index: _frames,
        isFinal: isFinal,
        videoId: videoId,
      ),
    );
    final frameLength = box.cipherText.length + box.mac.bytes.length;
    final bytes = BytesBuilder(copy: false)
      ..add(OfflineVideoCipher._uint32be(frameLength))
      ..add(box.cipherText)
      ..add(box.mac.bytes);
    await _output.writeFrom(bytes.toBytes());
    _length += 4 + frameLength;
    _frames++;
    if (isFinal) _sealed = true;
  }

  /// Records that [done] of [total] pieces are on disk.
  Future<void> checkpoint(int done, int total) async {
    await _output.flush();
    final state = stateFileFor(destination);
    final temp = File('${state.path}.tmp');
    await temp.writeAsString(
      jsonEncode(
        OfflineDownloadCheckpoint(
          videoId: videoId,
          done: done,
          total: total,
          length: _length,
          frames: _frames,
        ).toJson(),
      ),
      flush: true,
    );
    await temp.rename(state.path);
  }

  /// Closes the `.part` file and keeps it with its checkpoint for a resume.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _output.close();
  }

  /// Completes the container: it becomes [destination]. Its size.
  Future<int> finish() async {
    if (!_sealed) throw StateError('no final frame written');
    await close();
    if (await destination.exists()) await destination.delete();
    await partFileFor(destination).rename(destination.path);
    try {
      final state = stateFileFor(destination);
      if (await state.exists()) await state.delete();
    } catch (_) {}
    return _length;
  }

  /// Removes an unfinished download of [destination] and its checkpoint.
  static Future<void> discard(File destination) async {
    for (final file in [
      partFileFor(destination),
      stateFileFor(destination),
      File('${stateFileFor(destination).path}.tmp'),
    ]) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }
}
