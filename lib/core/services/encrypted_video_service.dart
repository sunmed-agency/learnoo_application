import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cryptography/cryptography.dart' hide Hmac;
import '../session/current_student.dart';
import 'app_config_service.dart';
import 'notification_service.dart';
import 'offline_video_cipher.dart';

/// Status for encrypted video download
enum EncryptedDownloadStatus {
  idle,
  downloading,
  encrypting,
  completed,
  failed,
  cancelled,
}

/// Model for downloaded video metadata
class DownloadedVideo {
  final String id;
  final String chapterId;
  final String chapterTitle;
  final String lectureTitle;
  final String courseId;
  final String originalUrl;

  /// The absolute path recorded when the file was written.
  ///
  /// Kept only so metadata written by older builds still resolves, and so an
  /// older build can still read metadata written by this one. Never read
  /// directly to open the file: on iOS the app container is a different random
  /// directory after every install and update, which makes a stored absolute
  /// path dangle. [storedFileName] plus the current video directory is what
  /// [EncryptedVideoService.resolveEncryptedFile] uses instead.
  final String encryptedFilePath;

  /// The file's own name inside the app's video directory, resolved against
  /// that directory at read time so it survives a container path change.
  final String storedFileName;

  final String thumbnailUrl;
  final int fileSize;
  final String duration;
  final DateTime downloadDate;
  /// Key material for the superseded schemes only. Version 2 keeps no key in
  /// the metadata: it is derived from the keystore secret at read time.
  final String encryptionKey;

  /// Nonce for the superseded version-1 keystream. Unused from version 2 on,
  /// where the nonce lives in the container header.
  final String encryptionNonce;

  /// Which encryption scheme wrote this file.
  ///
  /// `0` — the original XOR pad. `1` — the HMAC counter-mode keystream.
  /// Neither is authenticated, so both are treated as legacy and are never
  /// mistaken for a version-2 container. [OfflineVideoCipher.kFormatVersion]
  /// is what new downloads record.
  final int encryptionVersion;

  final int currentViews;
  final int maxViews;

  /// The account that downloaded the lesson (the server's user id); empty
  /// for a download recorded before downloads had an owner. Only that
  /// account sees, plays or deletes it.
  final String ownerId;

  DownloadedVideo({
    required this.id,
    required this.chapterId,
    required this.chapterTitle,
    required this.lectureTitle,
    required this.courseId,
    required this.originalUrl,
    required this.encryptedFilePath,
    required this.thumbnailUrl,
    required this.fileSize,
    required this.duration,
    required this.downloadDate,
    required this.encryptionKey,
    this.encryptionNonce = '',
    this.encryptionVersion = 0,
    this.currentViews = 0,
    // 0 = unlimited. A lesson without a limit used to be recorded as 5.
    this.maxViews = 0,
    this.ownerId = '',
    String? storedFileName,
  }) : storedFileName = (storedFileName == null || storedFileName.isEmpty)
            ? fileNameFromPath(encryptedFilePath)
            : storedFileName;

  /// The last segment of [path], accepting either separator.
  ///
  /// Metadata written on Android holds `/`-separated paths, metadata written in
  /// a desktop test can hold `\`, and either has to reduce to the same name so
  /// the file is found after the app container moves.
  static String fileNameFromPath(String path) {
    if (path.isEmpty) return '';
    var end = path.length;
    while (end > 0 && (path[end - 1] == '/' || path[end - 1] == '\\')) {
      end--;
    }
    if (end == 0) return '';
    var start = end;
    while (start > 0 && path[start - 1] != '/' && path[start - 1] != '\\') {
      start--;
    }
    return path.substring(start, end);
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'chapterId': chapterId,
      'chapterTitle': chapterTitle,
      'lectureTitle': lectureTitle,
      'courseId': courseId,
      'originalUrl': originalUrl,
      'encryptedFilePath': encryptedFilePath,
      'fileName': storedFileName,
      'thumbnailUrl': thumbnailUrl,
      'fileSize': fileSize,
      'duration': duration,
      'downloadDate': downloadDate.toIso8601String(),
      'encryptionKey': encryptionKey,
      'encryptionNonce': encryptionNonce,
      'encryptionVersion': encryptionVersion,
      'currentViews': currentViews,
      'maxViews': maxViews,
      if (ownerId.isNotEmpty) 'ownerId': ownerId,
    };
  }

  factory DownloadedVideo.fromJson(Map<String, dynamic> json) {
    return DownloadedVideo(
      id: json['id'] ?? '',
      chapterId: json['chapterId'] ?? '',
      chapterTitle: json['chapterTitle'] ?? '',
      lectureTitle: json['lectureTitle'] ?? '',
      courseId: json['courseId'] ?? '',
      originalUrl: json['originalUrl'] ?? '',
      encryptedFilePath: json['encryptedFilePath'] ?? '',
      // Older entries only recorded the absolute path; its last segment is the
      // name to resolve against the current video directory.
      storedFileName: (json['fileName'] ?? '').toString(),
      thumbnailUrl: json['thumbnailUrl'] ?? '',
      fileSize: json['fileSize'] ?? 0,
      duration: json['duration'] ?? '',
      downloadDate: DateTime.parse(json['downloadDate'] ?? DateTime.now().toIso8601String()),
      encryptionKey: json['encryptionKey'] ?? '',
      encryptionNonce: json['encryptionNonce'] ?? '',
      // Entries written before versioning are version 0 or 1; the nonce tells
      // them apart and neither is authenticated.
      encryptionVersion: json['encryptionVersion'] is int
          ? json['encryptionVersion'] as int
          : ((json['encryptionNonce'] ?? '').toString().isEmpty ? 0 : 1),
      currentViews: json['currentViews'] ?? 0,
      maxViews: json['maxViews'] is num ? (json['maxViews'] as num).toInt() : 0,
      ownerId: (json['ownerId'] ?? '').toString(),
    );
  }

  String get formattedSize {
    if (fileSize <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB'];
    var i = 0;
    double size = fileSize.toDouble();
    while (size >= 1024 && i < suffixes.length - 1) {
      size /= 1024;
      i++;
    }
    return '${size.toStringAsFixed(1)} ${suffixes[i]}';
  }
}

/// Progress tracking for encrypted downloads
class EncryptedDownloadProgress {
  final String url;
  final String fileName;
  final EncryptedDownloadStatus status;
  final double progress;
  final String? errorMessage;
  final int receivedBytes;
  final int totalBytes;
  final DownloadedVideo? downloadedVideo;

  EncryptedDownloadProgress({
    required this.url,
    required this.fileName,
    this.status = EncryptedDownloadStatus.idle,
    this.progress = 0.0,
    this.errorMessage,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.downloadedVideo,
  });

  EncryptedDownloadProgress copyWith({
    EncryptedDownloadStatus? status,
    double? progress,
    String? errorMessage,
    int? receivedBytes,
    int? totalBytes,
    DownloadedVideo? downloadedVideo,
  }) {
    return EncryptedDownloadProgress(
      url: url,
      fileName: fileName,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      errorMessage: errorMessage ?? this.errorMessage,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      downloadedVideo: downloadedVideo ?? this.downloadedVideo,
    );
  }

  String get formattedProgress {
    if (totalBytes <= 0) return '0%';
    return '${(progress * 100).toStringAsFixed(0)}%';
  }
}

/// Service for managing encrypted video downloads
class EncryptedVideoService {
  static final EncryptedVideoService _instance = EncryptedVideoService._internal();
  factory EncryptedVideoService() => _instance;
  EncryptedVideoService._internal() {
    // Another account signed in (or this one out): its own list is read.
    CurrentStudent().changes.addListener(loadDownloadedVideos);
  }

  final Dio _dio = Dio();
  final Map<String, CancelToken> _cancelTokens = {};
  final Map<String, ValueNotifier<EncryptedDownloadProgress>> _progressNotifiers = {};
  final NotificationService _notificationService = NotificationService();

  // ---------------------------------------------------------------------------
  // Whose downloads these are
  // ---------------------------------------------------------------------------

  final Map<String, DownloadedVideo> _videos = {};

  /// The account [_videos] was filled for.
  String? _videosOwner;

  /// Whether that account's stored records have been read into [_videos].
  bool _videosLoaded = false;

  /// The signed-in account's downloads, by video id.
  ///
  /// Every read and write of the list goes through here, so a download is
  /// only ever seen, played or deleted by the account that made it: the
  /// moment the account changes the list is emptied (and read again for the
  /// new one), and with nobody signed in it stays empty.
  Map<String, DownloadedVideo> get _downloadedVideos {
    final owner = CurrentStudent().ownerKey;
    if (owner != _videosOwner || owner == null) {
      _videos.clear();
      _videosOwner = owner;
      _videosLoaded = false;
    }
    return _videos;
  }

  static List<Map<String, dynamic>> _storedRecords(SharedPreferences prefs) {
    final jsonString = prefs.getString(_storageKey);
    if (jsonString == null) return [];
    final decoded = json.decode(jsonString);
    if (decoded is! List) return [];
    return [
      for (final item in decoded)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  static String _ownerOf(Map<String, dynamic> record) =>
      (record['ownerId'] ?? '').toString();

  /// The stored downloads of the account [owner] (empty: no owner yet).
  static Future<List<DownloadedVideo>> _readRecords(String owner) async {
    final prefs = await SharedPreferences.getInstance();
    return [
      for (final record in _storedRecords(prefs))
        if (_ownerOf(record) == owner) DownloadedVideo.fromJson(record),
    ];
  }

  /// Replaces the stored downloads of [owner] with [videos]. The records of
  /// every other account are written back exactly as they were.
  static Future<void> _writeRecords(
    String owner,
    Iterable<DownloadedVideo> videos,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final records = [
      for (final record in _storedRecords(prefs))
        if (_ownerOf(record) != owner) record,
      for (final video in videos)
        video.toJson()
          ..remove('ownerId')
          ..addAll({if (owner.isNotEmpty) 'ownerId': owner}),
    ];
    await prefs.setString(_storageKey, json.encode(records));
  }

  /// Gives the downloads recorded before downloads had an owner to the
  /// account [id]. Files are not touched; records that have an owner are
  /// left alone.
  static Future<void> adoptUnowned(String id) async {
    if (id.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final records = _storedRecords(prefs);
    var changed = false;
    for (final record in records) {
      if (_ownerOf(record).isNotEmpty) continue;
      record['ownerId'] = id;
      changed = true;
    }
    if (changed) await prefs.setString(_storageKey, json.encode(records));
  }

  /// Records a finished download for [owner], the account it was made for.
  Future<void> _recordDownload(String? owner, DownloadedVideo video) async {
    if (CurrentStudent().ownerKey == owner) {
      _downloadedVideos[video.id] = video;
      await _saveDownloadedVideos();
    } else if (owner != null) {
      // The account signed out while the lesson was downloading: it is
      // recorded for that account, not for whoever is signed in now.
      await _writeRecords(owner, [
        for (final other in await _readRecords(owner))
          if (other.id != video.id) other,
        video,
      ]);
    }
  }

  /// Records [video] as a download finished by the account [owner], the
  /// way [downloadVideo] does once the file is written.
  @visibleForTesting
  Future<void> debugRecordDownload(String? owner, DownloadedVideo video) =>
      _recordDownload(owner, video);

  /// The on-disk name of a download made by the account [ownerId].
  ///
  /// The account is part of the name, so two students who download the same
  /// lesson on one phone each have their own file: neither download nor
  /// deletion by one touches the other's. Without an owner this is
  /// [storageFileName], the name every earlier download has.
  static String storageFileNameFor(String videoId, String? ownerId) {
    final base = storageFileName(videoId);
    if (ownerId == null || ownerId.isEmpty) return base;
    final owner = ownerId.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '_');
    final capped = owner.length > 40 ? owner.substring(0, 40) : owner;
    return '${base.substring(0, base.length - '.enc'.length)}.o$capped.enc';
  }

  static const String _storageKey = 'learnoo_downloaded_videos';

  /// Key base for the superseded XOR scheme. Kept only so videos downloaded
  /// before the change still play; nothing new is encrypted with it.
  static const String _legacyEncryptionKeyBase = 'learnoo_video_key_v1';

  final OfflineVideoCipher _cipher = OfflineVideoCipher();

  /// Overridden by tests; production always reads the real platform.
  @visibleForTesting
  static bool? debugIsIOSOverride;

  static bool get _isIOS => debugIsIOSOverride ?? Platform.isIOS;

  // ---------------------------------------------------------------------------
  // Naming and URL hardening (pure, so they are unit-tested directly)
  // ---------------------------------------------------------------------------

  /// The on-disk name for [videoId].
  ///
  /// The id is built from backend ids, which are not guaranteed to be bare
  /// numbers. Anything that is not a letter, digit, dash or underscore becomes
  /// an underscore, so a value carrying `/`, `:` or a path traversal can never
  /// escape the video directory or produce a name a file system rejects. The id
  /// itself is left untouched: it is bound into the container's associated
  /// data, so changing it would stop existing downloads decrypting.
  static String storageFileName(String videoId) {
    final sanitized = videoId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final trimmed = sanitized.isEmpty ? 'unknown' : sanitized;
    // Keep well inside the 255-byte limit every supported file system has.
    final capped =
        trimmed.length > 120 ? trimmed.substring(0, 120) : trimmed;
    return 'video_$capped.enc';
  }

  /// The URL to fetch a lecture from.
  ///
  /// iOS App Transport Security refuses plain `http://` requests, and the
  /// Android manifest permits cleartext explicitly — which is why a lecture
  /// served over `http` downloads on Android and fails on iOS with nothing to
  /// show the student. Upgrading the scheme on iOS never weakens anything: it
  /// only asks for the same resource over TLS. Android is left exactly as it
  /// is so the working path does not change.
  static String secureVideoUrl(String url, {bool? isIOS}) {
    if (!(isIOS ?? _isIOS)) return url;
    if (!url.startsWith('http://')) return url;
    return 'https://${url.substring('http://'.length)}';
  }

  /// True when [url] is a cleartext URL that iOS will not load at all.
  static bool isBlockedOnIOS(String url, {bool? isIOS}) {
    return (isIOS ?? _isIOS) && url.startsWith('http://');
  }

  /// Runs a notification call so it can never abort a download.
  ///
  /// The progress notification is cosmetic. On iOS the student may have
  /// refused notification permission, and the plugin can then reject the call;
  /// before this guard that exception propagated out of [downloadVideo] and the
  /// download failed before a single byte was fetched.
  Future<void> _notify(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      // Never surfaced to the student: the download itself is unaffected.
      debugPrint('[EncryptedVideo] download notification unavailable');
    }
  }

  /// The encrypted file for [video], resolved against the video directory as
  /// it exists right now.
  ///
  /// On iOS the app container is a new random directory after every install and
  /// update, so the absolute path recorded at download time dangles and the
  /// download looks lost. Resolving the recorded file name against the current
  /// directory is what makes a download survive an app update. The recorded
  /// absolute path is still honoured as a fallback for metadata that predates
  /// the file name field.
  Future<File> resolveEncryptedFile(DownloadedVideo video) async {
    if (video.storedFileName.isNotEmpty) {
      final videoDir = await _getVideoDirectory();
      final resolved = File('${videoDir.path}/${video.storedFileName}');
      if (await resolved.exists()) return resolved;
    }
    if (video.encryptedFilePath.isNotEmpty) {
      final recorded = File(video.encryptedFilePath);
      if (await recorded.exists()) return recorded;
    }
    // Nothing on disk: return the place it should be, so callers report a
    // missing file rather than a dangling one.
    final videoDir = await _getVideoDirectory();
    return File(
      '${videoDir.path}/'
      '${video.storedFileName.isNotEmpty ? video.storedFileName : storageFileName(video.id)}',
    );
  }

  /// The path a screen should hand to the player, or null when the file is no
  /// longer on disk.
  Future<String?> resolvedEncryptedFilePath(String videoId) async {
    final video = _downloadedVideos[videoId];
    if (video == null) return null;
    final file = await resolveEncryptedFile(video);
    return await file.exists() ? file.path : null;
  }

  /// Get or create progress notifier for a URL
  ValueNotifier<EncryptedDownloadProgress> getProgressNotifier(String url, String fileName) {
    if (!_progressNotifiers.containsKey(url)) {
      _progressNotifiers[url] = ValueNotifier(
        EncryptedDownloadProgress(url: url, fileName: fileName),
      );
    }
    return _progressNotifiers[url]!;
  }

  /// Legacy key derivation, for files downloaded before the cipher change.
  String _legacyEncryptionKey(String videoId) {
    final keyData = '$_legacyEncryptionKeyBase:$videoId';
    final hash = sha256.convert(utf8.encode(keyData));
    return base64.encode(hash.bytes);
  }

  /// The superseded repeating-pad XOR. Decrypt-only.
  Uint8List _legacyXor(Uint8List data, String key) {
    final keyBytes = base64.decode(key);
    final out = Uint8List(data.length);
    for (var i = 0; i < data.length; i++) {
      out[i] = data[i] ^ keyBytes[i % keyBytes.length];
    }
    return out;
  }

  /// The superseded version-1 HMAC counter-mode keystream. Decrypt-only.
  Uint8List _legacyKeystream(Uint8List data, String key, String nonce) {
    const blockSize = 32;
    final keyBytes = base64.decode(key);
    final nonceBytes = base64.decode(nonce);
    final out = Uint8List(data.length);

    Uint8List blockAt(int index) {
      final input = Uint8List(nonceBytes.length + 8);
      input.setRange(0, nonceBytes.length, nonceBytes);
      for (var i = 0; i < 8; i++) {
        input[nonceBytes.length + 7 - i] = (index >> (8 * i)) & 0xFF;
      }
      return Uint8List.fromList(Hmac(sha256, keyBytes).convert(input).bytes);
    }

    var blockIndex = 0;
    var block = blockAt(0);
    var posInBlock = 0;
    for (var i = 0; i < data.length; i++) {
      if (posInBlock == blockSize) {
        blockIndex++;
        block = blockAt(blockIndex);
        posInBlock = 0;
      }
      out[i] = data[i] ^ block[posInBlock];
      posInBlock++;
    }
    return out;
  }

  /// Decrypts a download written by a superseded scheme.
  ///
  /// Neither scheme is authenticated, so a tampered legacy file cannot be
  /// detected. They are kept only so a student does not lose material they
  /// already downloaded; every new download uses the version-2 container.
  Future<String?> _decryptLegacy({
    required DownloadedVideo video,
    required String videoId,
    required File encryptedFile,
    required File destination,
  }) async {
    final encryptedData = await encryptedFile.readAsBytes();

    final Uint8List plain;
    if (video.encryptionVersion == 1 && video.encryptionNonce.isNotEmpty) {
      plain = _legacyKeystream(
        encryptedData,
        video.encryptionKey,
        video.encryptionNonce,
      );
    } else {
      final key = video.encryptionKey.isEmpty
          ? _legacyEncryptionKey(videoId)
          : video.encryptionKey;
      plain = _legacyXor(encryptedData, key);
    }

    await destination.writeAsBytes(plain);
    return destination.path;
  }

  /// The app-private directory encrypted downloads live in.
  ///
  /// Its absolute path is not stable on iOS — the container is a new random
  /// directory after every install and update — so it is resolved on every use
  /// and never recorded in a download's metadata.
  Future<Directory> _getVideoDirectory() async {
    final appDir = await getApplicationDocumentsDirectory();
    final videoDir = Directory('${appDir.path}/.learnoo_videos');
    if (!await videoDir.exists()) {
      await videoDir.create(recursive: true);
    }
    // `.nomedia` keeps the Android media scanner out of the folder. iOS has no
    // equivalent and the directory is already outside any shared container, so
    // the marker is written on Android only.
    if (Platform.isAndroid) {
      final nomediaFile = File('${videoDir.path}/.nomedia');
      if (!await nomediaFile.exists()) {
        await nomediaFile.writeAsString('');
      }
    }
    return videoDir;
  }

  /// Load downloaded videos from storage
  Future<void> loadDownloadedVideos() async {
    try {
      while (true) {
        // A change being written is read back, never overtaken.
        final pending = _lastSave;
        await pending;
        if (!identical(pending, _lastSave)) continue;
        final owner = CurrentStudent().ownerKey;
        final version = _videosVersion;
        final stored = owner == null
            ? const <DownloadedVideo>[]
            : await _readRecords(owner);
        // The account changed while reading: its own load follows.
        if (CurrentStudent().ownerKey != owner) return;
        // The list changed while reading: what was read is already old.
        if (version != _videosVersion) continue;
        final mine = _downloadedVideos..clear();
        for (final video in stored) {
          mine[video.id] = video;
        }
        _videosLoaded = owner != null;
        return;
      }
    } catch (e) {
      debugPrint('Error loading downloaded videos: $e');
    }
  }

  /// Bumped by every change to the list, so a read that began before the
  /// change does not put the older list back.
  int _videosVersion = 0;
  Future<void> _lastSave = Future<void>.value();

  /// Save downloaded videos to storage.
  ///
  /// Called right after the list changed. The account and the list are
  /// taken as they are at that moment — signing out before the write runs
  /// neither loses the change nor writes it under another account — and
  /// writes run one after the other.
  Future<void> _saveDownloadedVideos() {
    final owner = CurrentStudent().ownerKey;
    // Nobody is signed in: there is no list to save.
    if (owner == null) return Future<void>.value();
    final snapshot = Map<String, DownloadedVideo>.of(_downloadedVideos);
    final wasLoaded = _videosLoaded;
    _videosVersion++;

    Future<void> write() async {
      try {
        if (!wasLoaded) {
          // The list was not read for this account yet; what it already
          // has stored must not be replaced by the little held in memory.
          final stored = await _readRecords(owner);
          for (final video in stored) {
            snapshot.putIfAbsent(video.id, () => video);
          }
          if (CurrentStudent().ownerKey == owner && !_videosLoaded) {
            final mine = _downloadedVideos;
            for (final video in stored) {
              mine.putIfAbsent(video.id, () => video);
            }
            _videosLoaded = true;
          }
        }
        await _writeRecords(owner, snapshot.values);
      } catch (e) {
        debugPrint('Error saving downloaded videos: $e');
      }
    }

    return _lastSave = _lastSave.then((_) => write());
  }

  bool _isHlsUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains('.m3u8') ||
        lower.contains('/hls/') ||
        lower.endsWith('/playlist') ||
        lower.contains('/playlist?');
  }

  /// Reads the HLS playlist at [playlistUrl] (following a master playlist to
  /// its first variant) into its segments and their AES-128 keys.
  ///
  /// Fetched again when a signed segment URL has expired part-way through a
  /// long download, so the download carries on with fresh links.
  Future<_HlsPlan> _loadHlsPlan({
    required String playlistUrl,
    required CancelToken cancelToken,
    Map<String, String>? headers,
  }) async {
    final dioHeaders = <String, String>{
      if (headers != null) ...headers,
    };
    Options textOptions() => Options(
      headers: dioHeaders.isNotEmpty ? dioHeaders : null,
      responseType: ResponseType.plain,
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 30),
    );

    // 1. Fetch playlist
    final playlistResp = await _dio.get<String>(
      playlistUrl,
      options: textOptions(),
      cancelToken: cancelToken,
    );

    String playlistData = playlistResp.data ?? '';
    Uri currentUri = Uri.parse(playlistUrl);

    // 2. Handle master playlist variants
    if (playlistData.contains('#EXT-X-STREAM-INF')) {
      final lines = playlistData.split('\n');
      String? variantPath;
      for (int i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.startsWith('#EXT-X-STREAM-INF')) {
          for (int j = i + 1; j < lines.length; j++) {
            final nextLine = lines[j].trim();
            if (nextLine.isNotEmpty && !nextLine.startsWith('#')) {
              variantPath = nextLine;
              break;
            }
          }
          if (variantPath != null) break;
        }
      }

      if (variantPath != null) {
        currentUri = Uri.parse(
          secureVideoUrl(currentUri.resolve(variantPath).toString()),
        );
        final mediaResp = await _dio.get<String>(
          currentUri.toString(),
          options: textOptions(),
          cancelToken: cancelToken,
        );
        playlistData = mediaResp.data ?? '';
      }
    }

    // 3. Parse segments, tracking active key and IV per segment
    final lines = playlistData.split('\n');
    final segments = <_HlsSegment>[];
    String? currentKeyUriStr;
    Uint8List? currentIv;
    int mediaSeq = 0;

    final seqMatch = RegExp(r'#EXT-X-MEDIA-SEQUENCE:(\d+)').firstMatch(playlistData);
    if (seqMatch != null) {
      mediaSeq = int.tryParse(seqMatch.group(1)!) ?? 0;
    }

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.startsWith('#EXT-X-KEY')) {
        if (line.contains('METHOD=NONE')) {
          currentKeyUriStr = null;
          currentIv = null;
        } else if (line.contains('METHOD=AES-128')) {
          final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
          if (uriMatch != null) {
            currentKeyUriStr = secureVideoUrl(
              currentUri.resolve(uriMatch.group(1)!).toString(),
            );
          }
          final ivMatch = RegExp(r'IV=0x([0-9a-fA-F]+)').firstMatch(line);
          if (ivMatch != null) {
            final hex = ivMatch.group(1)!.padLeft(32, '0');
            currentIv = Uint8List.fromList([
              for (int h = 0; h < 32; h += 2) int.parse(hex.substring(h, h + 2), radix: 16)
            ]);
          } else {
            currentIv = null;
          }
        }
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        final segUri = currentUri.resolve(line);
        final segIndex = segments.length;
        Uint8List iv;
        if (currentIv != null) {
          iv = currentIv;
        } else {
          final seq = mediaSeq + segIndex;
          iv = Uint8List(16);
          for (int b = 0; b < 8; b++) {
            iv[15 - b] = (seq >> (8 * b)) & 0xFF;
          }
        }
        segments.add(_HlsSegment(
          // A playlist may name segments with absolute cleartext URLs even
          // when the playlist itself came over TLS; iOS would refuse those.
          url: secureVideoUrl(segUri.toString()),
          keyUri: currentKeyUriStr,
          iv: iv,
        ));
      }
    }

    if (segments.isEmpty) {
      throw Exception('downloads.no_segments'.tr());
    }

    // 4. Pre-fetch and cache all required encryption keys
    final keyCache = <String, Uint8List>{};
    for (final seg in segments) {
      if (seg.keyUri != null && !keyCache.containsKey(seg.keyUri!)) {
        final keyResp = await _dio.get<List<int>>(
          seg.keyUri!,
          options: Options(
            headers: dioHeaders.isNotEmpty ? dioHeaders : null,
            responseType: ResponseType.bytes,
            receiveTimeout: const Duration(seconds: 30),
          ),
          cancelToken: cancelToken,
        );
        if (keyResp.data != null && keyResp.data!.isNotEmpty) {
          keyCache[seg.keyUri!] = Uint8List.fromList(keyResp.data!);
        }
      }
    }

    return _HlsPlan(segments, keyCache);
  }

  /// How long to wait before retry [attempt] (0-based) of a failed request.
  static Duration _retryDelay(int attempt) =>
      Duration(seconds: attempt < 4 ? 1 << attempt : 15);

  /// Requests a download may retry: the connection dropped or timed out, or
  /// the server was briefly unavailable.
  static bool _isTransient(DioException e) {
    final code = e.response?.statusCode;
    if (code == null) return true;
    return code == 408 || code == 425 || code == 429 || code >= 500;
  }

  /// Downloads the HLS lecture at [playlistUrl] straight into the encrypted
  /// container [destination].
  ///
  /// Each segment is sealed as it arrives, so the lecture never exists as a
  /// plain file on the phone, and a checkpoint after every segment lets an
  /// interrupted download carry on from where it stopped. Returns the
  /// container's size, or 0 when nothing arrived or it was cancelled.
  Future<int> _downloadHlsEncrypted({
    required String playlistUrl,
    required File destination,
    required String videoId,
    required String url,
    required String fileName,
    required String lectureTitle,
    required CancelToken cancelToken,
    Map<String, String>? headers,
  }) async {
    final dioHeaders = <String, String>{
      if (headers != null) ...headers,
    };

    var plan = await _loadHlsPlan(
      playlistUrl: playlistUrl,
      cancelToken: cancelToken,
      headers: headers,
    );
    final total = plan.segments.length;

    // Carry on from an interrupted download of the same lecture, as long as
    // the lecture still has the same segments.
    final checkpoint = await OfflineVideoWriter.readCheckpoint(
      destination,
      videoId,
    );
    final resume = checkpoint != null &&
            checkpoint.total == total &&
            checkpoint.done < total
        ? checkpoint
        : null;
    final writer = await OfflineVideoWriter.open(
      cipher: _cipher,
      destination: destination,
      videoId: videoId,
      resume: resume,
    );
    final start = resume?.done ?? 0;

    var plainBytes = 0;
    DateTime lastNotificationTime = DateTime.fromMillisecondsSinceEpoch(0);
    final aesCbc = AesCbc.with128bits(macAlgorithm: MacAlgorithm.empty);

    try {
      for (int s = start; s < total; s++) {
        if (cancelToken.isCancelled) {
          await writer.close();
          return 0;
        }

        List<int>? segData;
        var refreshed = false;
        for (int attempt = 0; ; attempt++) {
          final seg = plan.segments[s];
          try {
            final segResp = await _dio.get<List<int>>(
              seg.url,
              options: Options(
                headers: dioHeaders.isNotEmpty ? dioHeaders : null,
                responseType: ResponseType.bytes,
                sendTimeout: const Duration(seconds: 30),
                receiveTimeout: const Duration(seconds: 60),
              ),
              cancelToken: cancelToken,
            );
            segData = segResp.data;
            break;
          } on DioException catch (e) {
            if (CancelToken.isCancel(e) || cancelToken.isCancelled) rethrow;
            final code = e.response?.statusCode;
            // Signed segment links expire; a long download fetches the
            // playlist again for fresh ones, once per segment.
            if (!refreshed && (code == 401 || code == 403 || code == 410)) {
              refreshed = true;
              final fresh = await _loadHlsPlan(
                playlistUrl: playlistUrl,
                cancelToken: cancelToken,
                headers: headers,
              );
              if (fresh.segments.length != total) rethrow;
              plan = fresh;
              continue;
            }
            if (!_isTransient(e) || attempt >= 5) rethrow;
            await Future.delayed(_retryDelay(attempt));
          }
        }

        final seg = plan.segments[s];
        List<int> chunk = segData ?? const <int>[];
        if (chunk.isNotEmpty &&
            seg.keyUri != null &&
            plan.keys.containsKey(seg.keyUri!)) {
          final secretKey = SecretKey(plan.keys[seg.keyUri!]!);
          final box = SecretBox(chunk, nonce: seg.iv, mac: Mac.empty);
          chunk = await aesCbc.decrypt(box, secretKey: secretKey);
        }
        final isLast = s == total - 1;
        if (isLast && plainBytes == 0 && start == 0 && chunk.isEmpty) {
          // Not one byte of the lecture arrived.
          await writer.close();
          await OfflineVideoWriter.discard(destination);
          return 0;
        }
        await writer.add(chunk, isFinal: isLast);
        plainBytes += chunk.length;
        if (!isLast) await writer.checkpoint(s + 1, total);

        final done = s + 1;
        final progress = done / total;
        // The lecture's size is not known up front: estimated from what has
        // arrived so far, for the notification.
        final estimatedTotal = done > start
            ? (writer.length * total / done).round()
            : writer.length;
        _updateProgress(
          url,
          fileName,
          EncryptedDownloadStatus.downloading,
          progress,
          receivedBytes: writer.length,
          totalBytes: estimatedTotal,
        );

        final now = DateTime.now();
        if (now.difference(lastNotificationTime).inSeconds >= 1) {
          lastNotificationTime = now;
          await _notify(() => _notificationService.showDownloadProgress(
                url: url,
                title: 'downloads.notif_downloading_video'.tr(),
                body: lectureTitle,
                progress: progress,
                receivedBytes: writer.length,
                totalBytes: estimatedTotal,
              ));
        }
      }
      return await writer.finish();
    } catch (_) {
      // What is sealed so far stays, with its checkpoint, for a resume.
      await writer.close();
      rethrow;
    }
  }

  /// Streams the file at [fetchUrl] straight into the encrypted container
  /// [destination], sealing a frame per megabyte; an interrupted download
  /// carries on with a range request from its last sealed frame.
  ///
  /// [notifierUrl] is the URL the caller is listening on, which can differ from
  /// the one actually fetched (an iOS cleartext upgrade), so progress still
  /// reaches the screen that started the download.
  Future<int> _downloadDirectEncrypted({
    required String fetchUrl,
    required String notifierUrl,
    required File destination,
    required String videoId,
    required String fileName,
    required String lectureTitle,
    required CancelToken cancelToken,
    Map<String, String>? headers,
  }) async {
    final url = notifierUrl;
    const frameSize = OfflineVideoCipher.defaultChunkSize;

    final checkpoint = await OfflineVideoWriter.readCheckpoint(
      destination,
      videoId,
    );
    var writer = await OfflineVideoWriter.open(
      cipher: _cipher,
      destination: destination,
      videoId: videoId,
      resume: checkpoint,
    );
    // Plaintext bytes sealed so far; the next request starts there.
    var sealed = checkpoint != null && writer.frames == checkpoint.frames
        ? checkpoint.done
        : 0;
    var totalFileSize = checkpoint?.total ?? 0;
    DateTime lastNotificationTime = DateTime.fromMillisecondsSinceEpoch(0);

    try {
      for (int attempt = 0; ; attempt++) {
        final pending = BytesBuilder(copy: false);
        try {
          final requestHeaders = <String, String>{
            if (headers != null) ...headers,
            if (sealed > 0) 'Range': 'bytes=$sealed-',
          };

          final response = await _dio.get(
            fetchUrl,
            options: Options(
              responseType: ResponseType.stream,
              headers: requestHeaders.isNotEmpty ? requestHeaders : null,
              sendTimeout: const Duration(seconds: 30),
              receiveTimeout: const Duration(seconds: 60),
            ),
            cancelToken: cancelToken,
          );

          final isRange = response.statusCode == 206;
          if (sealed > 0 && !isRange) {
            // The server sent the whole file again: start the container over.
            await writer.close();
            await OfflineVideoWriter.discard(destination);
            writer = await OfflineVideoWriter.open(
              cipher: _cipher,
              destination: destination,
              videoId: videoId,
            );
            sealed = 0;
          }

          final contentLength = int.tryParse(
                response.headers.value(HttpHeaders.contentLengthHeader) ?? '',
              ) ??
              -1;
          if (contentLength > 0) {
            totalFileSize = isRange ? sealed + contentLength : contentLength;
          }

          await for (final List<int> data in response.data.stream) {
            if (cancelToken.isCancelled) {
              await writer.close();
              return 0;
            }
            pending.add(data);
            while (pending.length > frameSize) {
              final bytes = pending.takeBytes();
              await writer.add(bytes.sublist(0, frameSize));
              sealed += frameSize;
              await writer.checkpoint(sealed, totalFileSize);
              pending.add(bytes.sublist(frameSize));
            }

            final received = sealed + pending.length;
            if (totalFileSize > 0) {
              final progress = received / totalFileSize;
              _updateProgress(
                url,
                fileName,
                EncryptedDownloadStatus.downloading,
                progress,
                receivedBytes: received,
                totalBytes: totalFileSize,
              );

              final now = DateTime.now();
              if (now.difference(lastNotificationTime).inSeconds >= 1) {
                lastNotificationTime = now;
                await _notify(
                  () => _notificationService.showDownloadProgress(
                    url: url,
                    title: 'downloads.notif_downloading_video'.tr(),
                    body: lectureTitle,
                    progress: progress,
                    receivedBytes: received,
                    totalBytes: totalFileSize,
                  ),
                );
              }
            }
          }

          if (cancelToken.isCancelled) {
            await writer.close();
            return 0;
          }
          final tail = pending.takeBytes();
          if (sealed + tail.length == 0) {
            await writer.close();
            await OfflineVideoWriter.discard(destination);
            return 0;
          }
          // A connection that closed early is not the end of the lecture.
          if (totalFileSize > 0 && sealed + tail.length < totalFileSize) {
            throw DioException(
              requestOptions: response.requestOptions,
              type: DioExceptionType.connectionError,
            );
          }
          await writer.add(tail, isFinal: true);
          return await writer.finish();
        } on DioException catch (e) {
          if (CancelToken.isCancel(e) || cancelToken.isCancelled) {
            await writer.close();
            return 0;
          }
          if (!_isTransient(e) || attempt >= 5) rethrow;
          // The bytes not yet sealed are fetched again from [sealed].
          await Future.delayed(_retryDelay(attempt));
        }
      }
    } catch (_) {
      await writer.close();
      rethrow;
    }
  }

  /// Lessons downloading right now, by video id, with the URL each is keyed
  /// on, so leaving the lesson screen and coming back finds the running
  /// download instead of starting a second one into the same file.
  final Map<String, String> _activeDownloads = {};

  /// The containers being written right now.
  final Set<String> _activeFiles = {};

  /// The URL of the download of [videoId] that is running now, if any.
  String? activeDownloadUrl(String videoId) => _activeDownloads[videoId];

  /// Download and encrypt a video
  Future<EncryptedDownloadProgress> downloadVideo({
    required String url,
    required String chapterId,
    required String chapterTitle,
    required String lectureTitle,
    required String courseId,
    required String duration,
    String thumbnailUrl = '',
    int currentViews = 0,
    int maxViews = 0,
    Map<String, String>? headers,
  }) async {
    final videoId = '${courseId}_$chapterId';
    // The account the download is made for and recorded under.
    final owner = CurrentStudent().ownerKey;
    final fileName = storageFileNameFor(videoId, owner);

    // Already downloading: the running download is the answer.
    final runningUrl = _activeDownloads[videoId];
    if (runningUrl != null) {
      return _progressNotifiers[runningUrl]?.value ??
          EncryptedDownloadProgress(
            url: runningUrl,
            fileName: fileName,
            status: EncryptedDownloadStatus.downloading,
          );
    }

    // iOS blocks cleartext requests outright, so the lecture is fetched over
    // TLS there. The notifier stays keyed on the URL the caller gave us.
    final fetchUrl = secureVideoUrl(url);

    final cancelToken = CancelToken();
    _cancelTokens[url] = cancelToken;
    _activeDownloads[videoId] = url;

    File? destinationForCleanup;
    var keepAlive = false;

    try {
      final videoDir = await _getVideoDirectory();
      final filePath = '${videoDir.path}/$fileName';
      final encryptedFile = File(filePath);
      destinationForCleanup = encryptedFile;
      _activeFiles.add(filePath);

      // Check if already downloaded
      if (_downloadedVideos.containsKey(videoId)) {
        final existingVideo = _downloadedVideos[videoId]!;
        final file = await resolveEncryptedFile(existingVideo);
        if (await file.exists()) {
          final completedProgress = EncryptedDownloadProgress(
            url: url,
            fileName: fileName,
            status: EncryptedDownloadStatus.completed,
            progress: 1.0,
            totalBytes: existingVideo.fileSize,
            receivedBytes: existingVideo.fileSize,
            downloadedVideo: existingVideo,
          );
          _updateNotifier(url, completedProgress);
          return completedProgress;
        }
      }

      // Start download
      _updateProgress(url, fileName, EncryptedDownloadStatus.downloading, 0.0);

      // Keeps the app working while the student leaves it or the screen
      // turns off (switchable from the dashboard).
      keepAlive = AppConfigService().config.feature('background_downloads');
      if (keepAlive) {
        await _notify(() => _notificationService.beginDownloadKeepAlive(
              body: '$lectureTitle - $chapterTitle',
            ));
      }

      // Show download started notification. Guarded: a notification the
      // platform refuses must never stop the download.
      await _notify(() => _notificationService.showDownloadStarted(
            url: url,
            title: 'downloads.notif_downloading_video'.tr(),
            body: '$lectureTitle - $chapterTitle',
          ));

      final int encryptedSize;
      if (_isHlsUrl(fetchUrl)) {
        encryptedSize = await _downloadHlsEncrypted(
          playlistUrl: fetchUrl,
          destination: encryptedFile,
          videoId: videoId,
          url: url,
          fileName: fileName,
          lectureTitle: lectureTitle,
          cancelToken: cancelToken,
          headers: headers,
        );
      } else {
        encryptedSize = await _downloadDirectEncrypted(
          fetchUrl: fetchUrl,
          notifierUrl: url,
          destination: encryptedFile,
          videoId: videoId,
          fileName: fileName,
          lectureTitle: lectureTitle,
          cancelToken: cancelToken,
          headers: headers,
        );
      }

      if (cancelToken.isCancelled) {
        await OfflineVideoWriter.discard(encryptedFile);
        return _handleCancellation(url, fileName);
      }

      // Nothing arrived: a stalled or refused request that produced no bytes
      // must not look like a finished lecture that would not play.
      if (encryptedSize <= 0) {
        await OfflineVideoWriter.discard(encryptedFile);
        throw const _EmptyDownloadException();
      }

      // Create metadata
      final downloadedVideo = DownloadedVideo(
        id: videoId,
        chapterId: chapterId,
        chapterTitle: chapterTitle,
        lectureTitle: lectureTitle,
        courseId: courseId,
        originalUrl: url,
        encryptedFilePath: filePath,
        // The name is what survives an app update; the absolute path above is
        // recorded only for builds that predate this field.
        storedFileName: fileName,
        thumbnailUrl: thumbnailUrl,
        fileSize: encryptedSize,
        duration: duration,
        downloadDate: DateTime.now(),
        // Version 2 derives its key from the keystore; nothing secret is kept
        // in the metadata file.
        encryptionKey: '',
        encryptionNonce: '',
        encryptionVersion: OfflineVideoCipher.kFormatVersion,
        currentViews: currentViews,
        maxViews: maxViews,
        ownerId: owner ?? '',
      );

      // Save to storage
      await _recordDownload(owner, downloadedVideo);

      // Complete
      final completedProgress = EncryptedDownloadProgress(
        url: url,
        fileName: fileName,
        status: EncryptedDownloadStatus.completed,
        progress: 1.0,
        totalBytes: encryptedSize,
        receivedBytes: encryptedSize,
        downloadedVideo: downloadedVideo,
      );
      _updateNotifier(url, completedProgress);

      // Show completed notification
      await _notify(() => _notificationService.showDownloadCompleted(
            url: url,
            title: 'downloads.notif_complete'.tr(),
            body: 'downloads.notif_ready_offline'.tr(args: [lectureTitle]),
          ));

      return completedProgress;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        if (destinationForCleanup != null) {
          await OfflineVideoWriter.discard(destinationForCleanup);
        }
        await _notify(() => _notificationService.showDownloadCancelled(
              url: url,
              title: 'downloads.notif_cancelled'.tr(),
              body: lectureTitle,
            ));
        return _handleCancellation(url, fileName);
      }
      final message = describeDownloadFailure(e, sourceUrl: url);
      await _notify(() => _notificationService.showDownloadFailed(
            url: url,
            title: 'downloads.notif_failed'.tr(),
            body: '$lectureTitle - $message',
          ));
      // Only the transport kind is logged, never the URL or the token headers.
      debugPrint('[EncryptedVideo] download failed (${e.type.name})');
      return _handleError(url, fileName, message);
    } catch (e) {
      final message = describeDownloadFailure(e, sourceUrl: url);
      await _notify(() => _notificationService.showDownloadFailed(
            url: url,
            title: 'downloads.notif_failed'.tr(),
            body: '$lectureTitle - $message',
          ));
      debugPrint('[EncryptedVideo] download failed (${e.runtimeType})');
      return _handleError(url, fileName, message);
    } finally {
      _cancelTokens.remove(url);
      _activeDownloads.remove(videoId);
      if (destinationForCleanup != null) {
        _activeFiles.remove(destinationForCleanup.path);
      }
      if (keepAlive) {
        await _notify(() => _notificationService.endDownloadKeepAlive());
      }
      // A failed download keeps its sealed part for a resume; a part left by
      // the old whole-file encryption (no checkpoint) is of no use.
      if (destinationForCleanup != null &&
          await OfflineVideoWriter.readCheckpoint(
                destinationForCleanup,
                videoId,
              ) ==
              null) {
        await _cipher.discardPartial(destinationForCleanup);
      }
    }
  }

  /// Run once per app start (from `main`), in the background:
  ///
  /// * removes plain copies earlier builds left in the cache — the unencrypted
  ///   download assembled before encryption — so none outlives a crash or a
  ///   killed app;
  /// * moves the signed-in account's downloads still under a superseded
  ///   weak scheme to the authenticated container, without writing a plain
  ///   copy of them anywhere;
  /// * drops unfinished downloads nobody resumed in two weeks.
  Future<void> secureStoredDownloads() async {
    if (_securedThisRun) return;
    _securedThisRun = true;
    try {
      final tempDir = await getTemporaryDirectory();
      if (await tempDir.exists()) {
        await for (final entity in tempDir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = DownloadedVideo.fileNameFromPath(entity.path);
          // The playback copy is left to [deletePlaybackCopies], which runs
          // around playback itself: a lesson may be opening right now.
          if (name.startsWith('temp_video_')) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {
      debugPrint('[EncryptedVideo] could not clear cached copies');
    }

    try {
      final videoDir = await _getVideoDirectory();
      final stale = DateTime.now().subtract(const Duration(days: 14));
      await for (final entity in videoDir.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.part')) continue;
        final destination = File(
          entity.path.substring(0, entity.path.length - '.part'.length),
        );
        if (_activeFiles.contains(destination.path)) continue;
        final modified = await entity.lastModified();
        if (modified.isBefore(stale)) {
          await OfflineVideoWriter.discard(destination);
        }
      }
    } catch (_) {
      debugPrint('[EncryptedVideo] could not check unfinished downloads');
    }

    await loadDownloadedVideos();
    for (final video in List.of(_downloadedVideos.values)) {
      if (video.encryptionVersion >= OfflineVideoCipher.kFormatVersion) continue;
      await _upgradeLegacy(video);
    }
  }

  bool _securedThisRun = false;

  /// Re-encrypts a download made under a superseded scheme into the
  /// authenticated container. The plain bytes exist only in memory (as they
  /// already did to play it); on any failure the download is left as it was.
  Future<void> _upgradeLegacy(DownloadedVideo video) async {
    try {
      final file = await resolveEncryptedFile(video);
      if (!await file.exists()) return;
      if (!await _cipher.isSecureContainer(file)) {
        final encrypted = await file.readAsBytes();
        final Uint8List plain;
        if (video.encryptionVersion == 1 && video.encryptionNonce.isNotEmpty) {
          plain = _legacyKeystream(
            encrypted,
            video.encryptionKey,
            video.encryptionNonce,
          );
        } else {
          plain = _legacyXor(
            encrypted,
            video.encryptionKey.isEmpty
                ? _legacyEncryptionKey(video.id)
                : video.encryptionKey,
          );
        }
        final writer = await OfflineVideoWriter.open(
          cipher: _cipher,
          destination: file,
          videoId: video.id,
        );
        try {
          await writer.add(plain, isFinal: true);
          await writer.finish();
        } catch (_) {
          await writer.close();
          await OfflineVideoWriter.discard(file);
          rethrow;
        }
      }
      final upgraded = DownloadedVideo.fromJson({
        ...video.toJson(),
        'encryptionKey': '',
        'encryptionNonce': '',
        'encryptionVersion': OfflineVideoCipher.kFormatVersion,
        'fileSize': await file.length(),
      });
      if (_downloadedVideos.containsKey(video.id)) {
        _downloadedVideos[video.id] = upgraded;
        await _saveDownloadedVideos();
      }
    } catch (_) {
      debugPrint('[EncryptedVideo] could not upgrade an older download');
    }
  }

  /// A translated, student-readable reason for a failed download.
  ///
  /// Every failure used to reach the student as `Download failed: <raw Dart
  /// exception>` — on iOS usually an opaque transport error that said nothing
  /// about what to do. The cases a student or support can act on are separated
  /// out; anything else falls back to a plain "try again".
  static String describeDownloadFailure(Object error, {String sourceUrl = ''}) {
    if (error is _EmptyDownloadException) {
      return 'downloads.failed_empty'.tr();
    }
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.badResponse:
          // The server answered, so the transport is fine; what it answered is
          // the thing to report.
          final code = error.response?.statusCode;
          if (code == 401 || code == 403) {
            return 'downloads.failed_not_allowed'.tr();
          }
          return 'downloads.failed_connection'.tr();
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.connectionError:
          // Nothing reached the host. On iOS a cleartext lecture never can:
          // App Transport Security refuses the request before it is sent, and
          // the TLS upgrade only works if the host serves HTTPS at all.
          if (isBlockedOnIOS(sourceUrl)) {
            return 'downloads.failed_insecure_source'.tr();
          }
          return 'downloads.failed_connection'.tr();
        default:
          break;
      }
    }
    if (error is FileSystemException) {
      return 'downloads.failed_storage'.tr();
    }
    if (error is OfflineCipherException) {
      return 'downloads.failed_encrypting'.tr();
    }
    if (isBlockedOnIOS(sourceUrl)) {
      return 'downloads.failed_insecure_source'.tr();
    }
    return 'downloads.failed_generic'.tr();
  }

  EncryptedDownloadProgress _handleCancellation(String url, String fileName) {
    final progress = EncryptedDownloadProgress(
      url: url,
      fileName: fileName,
      status: EncryptedDownloadStatus.cancelled,
    );
    _updateNotifier(url, progress);
    return progress;
  }

  EncryptedDownloadProgress _handleError(String url, String fileName, String error) {
    final progress = EncryptedDownloadProgress(
      url: url,
      fileName: fileName,
      status: EncryptedDownloadStatus.failed,
      errorMessage: error,
    );
    _updateNotifier(url, progress);
    return progress;
  }

  void _updateProgress(
    String url,
    String fileName,
    EncryptedDownloadStatus status,
    double progress, {
    int receivedBytes = 0,
    int totalBytes = 0,
  }) {
    final downloadProgress = EncryptedDownloadProgress(
      url: url,
      fileName: fileName,
      status: status,
      progress: progress,
      receivedBytes: receivedBytes,
      totalBytes: totalBytes,
    );
    _updateNotifier(url, downloadProgress);
  }

  void _updateNotifier(String url, EncryptedDownloadProgress progress) {
    final notifier = _progressNotifiers[url];
    if (notifier != null) {
      notifier.value = progress;
    }
  }

  /// Cancel an ongoing download
  void cancelDownload(String url) {
    final cancelToken = _cancelTokens[url];
    if (cancelToken != null && !cancelToken.isCancelled) {
      cancelToken.cancel('downloads.cancelled_by_user'.tr());
    }
  }

  /// Deletes every decrypted playback copy. A downloaded lecture is stored
  /// encrypted; the plain copy made to play it must not outlive the lecture
  /// screen, or it stays on the device readable outside the app.
  Future<void> deletePlaybackCopies() async {
    try {
      final tempDir = await getTemporaryDirectory();
      await for (final entity in tempDir.list(followLinks: false)) {
        final name = entity.uri.pathSegments.isEmpty ? '' : entity.uri.pathSegments.last;
        if (entity is File && name.startsWith('temp_playback_')) {
          await entity.delete();
        }
      }
    } catch (e) {
      debugPrint('[EncryptedVideo] Could not clear playback copies: $e');
    }
  }

  /// Decrypt and get temp file path for playback
  Future<String?> getDecryptedVideoPath(String videoId) async {
    try {
      final video = _downloadedVideos[videoId];
      if (video == null) {
        debugPrint('[EncryptedVideo] no download recorded for this lecture');
        return null;
      }

      // Resolved against the current app container, not the path recorded at
      // download time, which an iOS app update invalidates.
      final encryptedFile = await resolveEncryptedFile(video);
      if (!await encryptedFile.exists()) {
        debugPrint('[EncryptedVideo] downloaded file is no longer on disk');
        return null;
      }

      // At most one plain copy exists at a time: whatever an earlier session
      // left behind (a crash, or the app killed mid-lecture) goes first.
      await deletePlaybackCopies();
      final tempDir = await getTemporaryDirectory();
      final tempFilePath =
          '${tempDir.path}/temp_playback_${storageFileName(videoId)}.mp4';
      final tempFile = File(tempFilePath);

      // The magic decides, not the metadata: a legacy file can never take the
      // authenticated path, and a version-2 container can never take the
      // unauthenticated one.
      if (await _cipher.isSecureContainer(encryptedFile)) {
        await _cipher.decryptFile(
          source: encryptedFile,
          destination: tempFile,
          videoId: videoId,
        );
        return tempFilePath;
      }

      if (video.encryptionVersion >= OfflineVideoCipher.kFormatVersion) {
        // Metadata claims the secure format but the file is not one — it was
        // swapped or truncated. Refuse rather than fall back.
        throw const OfflineCipherException(
          'metadata claims an authenticated container but the file is not one',
        );
      }

      // Downloaded under a superseded scheme. These are unauthenticated, so
      // they are decrypted only to let a student finish material they already
      // have; nothing new is written this way.
      return await _decryptLegacy(
        video: video,
        videoId: videoId,
        encryptedFile: encryptedFile,
        destination: tempFile,
      );
    } on OfflineCipherException catch (error) {
      // The file failed authentication: altered on disk, truncated, or copied
      // from another installation. It can never become playable, so it is
      // dropped and the student can download it again. The reason is logged;
      // no key material or file path is.
      debugPrint('[EncryptedVideo] rejected download: ${error.reason}');
      await deleteDownloadedVideo(videoId);
      return null;
    } catch (_) {
      debugPrint('[EncryptedVideo] could not decrypt download');
      return null;
    }
  }

  /// Check if video is downloaded
  bool isVideoDownloaded(String videoId) {
    return _downloadedVideos.containsKey(videoId);
  }

  /// Get downloaded video
  DownloadedVideo? getDownloadedVideo(String videoId) {
    return _downloadedVideos[videoId];
  }

  /// Get all downloaded videos
  List<DownloadedVideo> getAllDownloadedVideos() {
    return _downloadedVideos.values.toList()
      ..sort((a, b) => b.downloadDate.compareTo(a.downloadDate));
  }

  /// Delete a downloaded video
  Future<bool> deleteDownloadedVideo(String videoId) async {
    try {
      final video = _downloadedVideos[videoId];
      if (video == null) return false;

      // Delete encrypted file
      final file = await resolveEncryptedFile(video);
      if (await file.exists()) {
        await file.delete();
      }

      // Remove from storage
      _downloadedVideos.remove(videoId);
      await _saveDownloadedVideos();

      return true;
    } catch (e) {
      debugPrint('Error deleting video: $e');
      return false;
    }
  }

  /// Delete all downloaded videos
  Future<bool> deleteAllVideos() async {
    try {
      for (final video in _downloadedVideos.values) {
        final file = await resolveEncryptedFile(video);
        if (await file.exists()) {
          await file.delete();
        }
      }

      _downloadedVideos.clear();
      await _saveDownloadedVideos();

      return true;
    } catch (e) {
      debugPrint('Error deleting all videos: $e');
      return false;
    }
  }

  /// Get total storage used by downloaded videos
  int getTotalStorageUsed() {
    return _downloadedVideos.values.fold(0, (sum, video) => sum + video.fileSize);
  }

  /// Increment view count for a downloaded video
  /// Returns the updated view count or -1 if video not found
  Future<int> incrementViewCount(String videoId) async {
    try {
      final video = _downloadedVideos[videoId];
      if (video == null) return -1;

      final newViewCount = video.currentViews + 1;
      final updatedVideo = DownloadedVideo(
        id: video.id,
        chapterId: video.chapterId,
        chapterTitle: video.chapterTitle,
        lectureTitle: video.lectureTitle,
        courseId: video.courseId,
        originalUrl: video.originalUrl,
        encryptedFilePath: video.encryptedFilePath,
        storedFileName: video.storedFileName,
        thumbnailUrl: video.thumbnailUrl,
        fileSize: video.fileSize,
        duration: video.duration,
        downloadDate: video.downloadDate,
        encryptionKey: video.encryptionKey,
        encryptionNonce: video.encryptionNonce,
        encryptionVersion: video.encryptionVersion,
        currentViews: newViewCount,
        maxViews: video.maxViews,
        ownerId: video.ownerId,
      );

      _downloadedVideos[videoId] = updatedVideo;
      await _saveDownloadedVideos();

      return newViewCount;
    } catch (e) {
      debugPrint('Error incrementing view count: $e');
      return -1;
    }
  }

  /// Check if video has exhausted its views
  bool hasExhaustedViews(String videoId) {
    final video = _downloadedVideos[videoId];
    if (video == null) return true;
    // A limit of 0 means the lesson has none.
    return video.maxViews > 0 && video.currentViews >= video.maxViews;
  }

  /// Delete video if views are exhausted
  Future<bool> deleteIfViewsExhausted(String videoId) async {
    if (hasExhaustedViews(videoId)) {
      return await deleteDownloadedVideo(videoId);
    }
    return false;
  }

  /// Dispose notifier for a URL
  void disposeNotifier(String url) {
    _progressNotifiers.remove(url);
  }
}

/// A download that completed without producing a single byte.
///
/// Treated as a failure rather than encrypted into an empty container that
/// would look like a finished lecture.
class _EmptyDownloadException implements Exception {
  const _EmptyDownloadException();
}

class _HlsPlan {
  _HlsPlan(this.segments, this.keys);

  final List<_HlsSegment> segments;
  final Map<String, Uint8List> keys;
}

class _HlsSegment {
  final String url;
  final String? keyUri;
  final Uint8List iv;

  _HlsSegment({
    required this.url,
    required this.keyUri,
    required this.iv,
  });
}

