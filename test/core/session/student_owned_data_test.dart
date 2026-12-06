import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnoo/core/local/hive_boxes.dart';
import 'package:learnoo/core/local/hive_service.dart';
import 'package:learnoo/core/local/models/pending_action.dart';
import 'package:learnoo/core/services/chapter_watch_rules.dart';
import 'package:learnoo/core/services/encrypted_video_service.dart';
import 'package:learnoo/core/services/offline_view_service.dart';
import 'package:learnoo/core/session/current_student.dart';
import 'package:learnoo/core/session/session_manager.dart';
import 'package:learnoo/core/sync/offline_queue_service.dart';
import 'package:learnoo/core/sync/sync_processors.dart';
import 'package:learnoo/core/sync/sync_service.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What a student keeps on the phone — the view rules of each lesson, the
/// views counted offline and not delivered yet, the downloads — belongs to
/// the account, not to the phone: a second student who signs in on the same
/// phone starts with nothing of the first, and finds nothing changed of their
/// own when they come back.
class _TempPaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _TempPaths(this.path);
  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

const _downloadsKey = 'learnoo_downloaded_videos';

Future<void> _signIn(String id) async {
  SessionManager().setPendingAuth(token: 'token-$id', user: {'id': id});
  expect(await SessionManager().activateSession(), isTrue);
}

Future<void> _signOut() => SessionManager().clear();

/// The app was closed and opened again, with no network.
Future<void> _restart({required bool tokenStored}) async {
  CurrentStudent().debugSet(signedIn: false);
  await CurrentStudent().load(isSignedIn: () async => tokenStored);
}

DownloadedVideo _download(String videoId, {String? owner}) => DownloadedVideo(
  id: videoId,
  chapterId: videoId.split('_').last,
  chapterTitle: 'Chapter',
  lectureTitle: 'Lecture',
  courseId: videoId.split('_').first,
  originalUrl: 'https://api.learnoo.app/video.mp4',
  encryptedFilePath: '',
  storedFileName: EncryptedVideoService.storageFileNameFor(videoId, owner),
  thumbnailUrl: '',
  fileSize: 1024,
  duration: '10:00',
  downloadDate: DateTime.utc(2026),
  encryptionKey: '',
  encryptionVersion: 2,
  ownerId: owner ?? '',
);

/// A download finished by the signed-in account.
Future<DownloadedVideo> _finishDownload(String videoId) async {
  final owner = CurrentStudent().ownerKey;
  final video = _download(videoId, owner: owner);
  await EncryptedVideoService().debugRecordDownload(owner, video);
  return video;
}

Future<List<String>> _myDownloads() async {
  final service = EncryptedVideoService();
  await service.loadDownloadedVideos();
  return service.getAllDownloadedVideos().map((v) => v.id).toList()..sort();
}

List<String> _myQueuedViews() => OfflineQueueService()
    .getPendingActionsByType(PendingActionTypes.chapterView)
    .map((a) => '${a.payload['view_key']}')
    .toList();

/// Data as a build from before data had an owner left it.
Future<void> _seedOwnerlessData() async {
  SharedPreferences.setMockInitialValues({
    'chapter_watch_rules_809': jsonEncode({'count': 2, 'limit': 3}),
    _downloadsKey: jsonEncode([_download('12_809').toJson()]),
  });
  await Hive.box<dynamic>(HiveBoxes.pendingActions).put(
    'old-view',
    jsonEncode({
      'id': 'old-view',
      'type': PendingActionTypes.chapterView,
      'payload': {'chapter_id': 809, 'view_key': 'old-opening'},
      'createdAt': 1,
      'retryCount': 0,
      'lastError': null,
      'lastAttemptAt': null,
    }),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory documents;
  final defaultAdopters = CurrentStudent.adopters;

  setUpAll(() async {
    documents = await Directory.systemTemp.createTemp('learnoo_owner_test');
    PathProviderPlatform.instance = _TempPaths(documents.path);
    await HiveService().initialize();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    CurrentStudent.adopters = defaultAdopters;
    await SessionManager().clear();
    for (final name in [
      HiveBoxes.pendingActions,
      ...CurrentStudent.responseCacheBoxes,
    ]) {
      await Hive.box<dynamic>(name).clear();
    }
  });

  group('the signed-in account', () {
    test('the id comes with the login answer and is kept on the device',
        () async {
      expect(CurrentStudent().id, isNull);
      expect(CurrentStudent().ownerKey, isNull);

      await _signIn('41');

      expect(CurrentStudent().id, '41');
      expect(CurrentStudent().ownerKey, '41');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(CurrentStudent.idKey), '41');
    });

    test('a start without network reads the id kept at sign-in', () async {
      await _signIn('41');
      await ChapterWatchRulesStore().remember('809', count: 1, limit: 3);
      await _finishDownload('12_809');

      await _restart(tokenStored: true);

      expect(CurrentStudent().id, '41');
      expect((await ChapterWatchRulesStore().read('809'))!.count, 1);
      expect(await _myDownloads(), ['12_809']);
    });

    test('a start with no session knows nobody, whatever was kept', () async {
      await _signIn('41');
      await _finishDownload('12_809');

      await _restart(tokenStored: false);

      expect(CurrentStudent().id, isNull);
      expect(CurrentStudent().ownerKey, isNull);
      expect(await _myDownloads(), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(CurrentStudent.idKey), isNull);
    });

    test('signing out forgets who was signed in', () async {
      await _signIn('41');
      await _signOut();

      expect(CurrentStudent().id, isNull);
      expect(CurrentStudent().ownerKey, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(CurrentStudent.idKey), isNull);
    });

    test('a session whose id is not known learns it from the profile',
        () async {
      await SessionManager().setActiveToken('token');
      expect(CurrentStudent().id, isNull);

      await CurrentStudent().learn(41);

      expect(CurrentStudent().id, '41');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(CurrentStudent.idKey), '41');
    });

    test('a profile answer while nobody is signed in signs nobody in',
        () async {
      await CurrentStudent().learn(41);
      expect(CurrentStudent().id, isNull);
      expect(CurrentStudent().ownerKey, isNull);
    });
  });

  group('two students on one phone', () {
    test('each has their own view rules', () async {
      await _signIn('A');
      await ChapterWatchRulesStore().remember(
        '809',
        count: 2,
        limit: 3,
        thresholdSeconds: 600,
        courseId: '12',
      );

      await _signOut();
      expect(await ChapterWatchRulesStore().read('809'), isNull);

      await _signIn('B');
      expect(await ChapterWatchRulesStore().read('809'), isNull);
      await ChapterWatchRulesStore().remember('809', count: 0, limit: 5);
      // A code for the course resets B's lessons, not A's.
      await ChapterWatchRulesStore().remember('810', count: 4, limit: 5,
          courseId: '12');
      await ChapterWatchRulesStore().resetCountsForCourse('12');
      await ChapterWatchRulesStore().addCountedView('809');

      await _signOut();
      await _signIn('A');
      expect(
        await ChapterWatchRulesStore().read('809'),
        const ChapterWatchRules(
          count: 2,
          limit: 3,
          thresholdSeconds: 600,
          courseId: '12',
        ),
      );
      expect(await ChapterWatchRulesStore().read('810'), isNull);
    });

    test('each has their own queued views, and signing out keeps them',
        () async {
      final views = OfflineViewService();
      await _signIn('A');
      await views.incrementOfflineView('809', viewKey: 'a-1');
      await views.incrementOfflineView('809', viewKey: 'a-2');
      expect(views.getOfflineViewsSync('809'), 2);

      await _signOut();
      expect(views.getOfflineViewsSync('809'), 0);
      expect(OfflineQueueService().getPendingCount(), 0);
      expect(OfflineQueueService().actionsOfEveryAccount(), hasLength(2));

      await _signIn('B');
      expect(views.getOfflineViewsSync('809'), 0);
      expect(OfflineQueueService().hasPendingActions(), isFalse);
      expect(OfflineQueueService().getActionsReadyForRetry(), isEmpty);
      await views.incrementOfflineView('809', viewKey: 'b-1');
      expect(_myQueuedViews(), ['b-1']);
      // A code B redeems discards B's queued views only.
      await views.discardViewsAfterActivation('809');
      expect(_myQueuedViews(), isEmpty);
      await OfflineQueueService().clearAll();
      await OfflineQueueService().deduplicate();

      await _signOut();
      await _signIn('A');
      expect(_myQueuedViews(), ['a-1', 'a-2']);
      expect(views.getOfflineViewsSync('809'), 2);
    });

    test('nothing is queued while nobody is signed in', () async {
      await OfflineViewService().incrementOfflineView('809', viewKey: 'x');
      expect(OfflineQueueService().actionsOfEveryAccount(), isEmpty);
    });

    test('each sees only their own downloads, and signing out keeps them',
        () async {
      await _signIn('A');
      await _finishDownload('12_809');
      await _finishDownload('12_810');
      expect(await _myDownloads(), ['12_809', '12_810']);

      await _signOut();
      expect(await _myDownloads(), isEmpty);
      expect(EncryptedVideoService().isVideoDownloaded('12_809'), isFalse);

      await _signIn('B');
      expect(await _myDownloads(), isEmpty);
      expect(EncryptedVideoService().isVideoDownloaded('12_809'), isFalse);
      expect(EncryptedVideoService().getDownloadedVideo('12_809'), isNull);
      expect(EncryptedVideoService().getTotalStorageUsed(), 0);
      expect(
        await EncryptedVideoService().resolvedEncryptedFilePath('12_809'),
        isNull,
      );
      await _finishDownload('12_900');
      expect(await _myDownloads(), ['12_900']);

      await _signOut();
      await _signIn('A');
      expect(await _myDownloads(), ['12_809', '12_810']);
    });

    test('the list is not shown to the next account before it is read again',
        () async {
      await _signIn('A');
      await _finishDownload('12_809');
      expect(EncryptedVideoService().isVideoDownloaded('12_809'), isTrue);

      // No reload in between: the switch alone hides A's list.
      await _signOut();
      expect(EncryptedVideoService().getAllDownloadedVideos(), isEmpty);
      await _signIn('B');
      expect(EncryptedVideoService().getAllDownloadedVideos(), isEmpty);
      expect(EncryptedVideoService().isVideoDownloaded('12_809'), isFalse);
    });

    test('the same lesson downloaded by both is two files; deleting one '
        'leaves the other', () async {
      final videos = Directory('${documents.path}/.learnoo_videos');
      await videos.create(recursive: true);
      final service = EncryptedVideoService();

      await _signIn('A');
      final mineA = await _finishDownload('12_809');
      final fileA = File('${videos.path}/${mineA.storedFileName}');
      await fileA.writeAsString('a');

      await _signOut();
      await _signIn('B');
      final mineB = await _finishDownload('12_809');
      final fileB = File('${videos.path}/${mineB.storedFileName}');
      await fileB.writeAsString('b');
      expect(fileB.path, isNot(fileA.path));

      expect(await service.deleteDownloadedVideo('12_809'), isTrue);
      expect(await fileB.exists(), isFalse);
      expect(await fileA.exists(), isTrue);
      // "Delete all" is B's all.
      await _finishDownload('12_810');
      expect(await service.deleteAllVideos(), isTrue);
      expect(await fileA.exists(), isTrue);
      expect(await _myDownloads(), isEmpty);

      await _signOut();
      await _signIn('A');
      expect(await _myDownloads(), ['12_809']);
      expect(await service.resolvedEncryptedFilePath('12_809'), isNotNull);
    });

    test('a download that ends after its account signed out is recorded '
        'for that account', () async {
      await _signIn('A');
      final owner = CurrentStudent().ownerKey;
      await _signOut();
      await _signIn('B');
      await _finishDownload('12_900');

      // A's download completes only now.
      await EncryptedVideoService()
          .debugRecordDownload(owner, _download('12_809', owner: owner));

      expect(await _myDownloads(), ['12_900']);
      await _signOut();
      await _signIn('A');
      expect(await _myDownloads(), ['12_809']);
    });

    test('server answers cached for one account are not kept for the next',
        () async {
      final chapters = Hive.box<dynamic>(HiveBoxes.chapters);
      await _signIn('A');
      await chapters.put('chapter_809', 'answer for A');

      await _signOut();
      await _signIn('A');
      expect(chapters.get('chapter_809'), 'answer for A');

      await _signOut();
      await _signIn('B');
      expect(chapters.isEmpty, isTrue);
    });
  });

  group('a queued view is only sent as the student who watched', () {
    late List<http.Request> sent;

    Future<bool> deliver(PendingAction action, {http.Response? answer}) =>
        http.runWithClient(
          () => SyncProcessors.processChapterView(action),
          () => MockClient((request) async {
            sent.add(request);
            return answer ?? http.Response('{}', 200);
          }),
        );

    setUp(() => sent = []);

    test('never with another student\'s token, and it is not dropped',
        () async {
      await _signIn('A');
      await OfflineViewService().incrementOfflineView('809', viewKey: 'a-1');
      final viewOfA = OfflineQueueService().getAllPendingActions().single;
      expect(viewOfA.ownerId, 'A');

      // Nobody signed in.
      await _signOut();
      await expectLater(
        deliver(viewOfA),
        throwsA(isA<QueuedForAnotherAccount>()),
      );

      // Another student signed in.
      await _signIn('B');
      await expectLater(
        deliver(viewOfA),
        throwsA(isA<QueuedForAnotherAccount>()),
      );
      expect(OfflineQueueService().belongsToCurrentAccount(viewOfA), isFalse);
      expect(sent, isEmpty);
      final kept = OfflineQueueService().actionsOfEveryAccount().single;
      expect(kept.id, viewOfA.id);
      expect(kept.retryCount, 0);

      // B's own view goes with B's token.
      await OfflineViewService().incrementOfflineView('809', viewKey: 'b-1');
      final viewOfB = OfflineQueueService().getAllPendingActions().single;
      expect(await deliver(viewOfB), isTrue);
      expect(sent.single.headers['Authorization'], 'Bearer token-B');
      expect(jsonDecode(sent.single.body), {'view_key': 'b-1'});

      // A is back: the view kept for A goes with A's token.
      sent.clear();
      await _signOut();
      await _signIn('A');
      expect(await deliver(viewOfA), isTrue);
      expect(sent.single.headers['Authorization'], 'Bearer token-A');
      expect(jsonDecode(sent.single.body), {'view_key': 'a-1'});
    });

    test('a failed attempt recorded after the account signed out does not '
        'break the queue', () async {
      await _signIn('A');
      await OfflineViewService().incrementOfflineView('809', viewKey: 'a-1');
      final viewOfA = OfflineQueueService().getAllPendingActions().single;
      await _signOut();

      await OfflineQueueService().markFailed(viewOfA.id, 'no network');
      await OfflineQueueService().markFailed('gone', 'no network');

      final kept = OfflineQueueService().actionsOfEveryAccount().single;
      expect(kept.retryCount, 1);
      expect(kept.ownerId, 'A');
    });

    test('the server count it brings back is kept for that student',
        () async {
      await _signIn('A');
      await ChapterWatchRulesStore().remember('809', count: 1, limit: 3);
      await OfflineViewService().incrementOfflineView('809', viewKey: 'a-1');
      final viewOfA = OfflineQueueService().getAllPendingActions().single;

      // A signs out and B signs in while the answer is on its way.
      final done = await http.runWithClient(
        () => SyncProcessors.processChapterView(viewOfA),
        () => MockClient((request) async {
          await _signOut();
          await _signIn('B');
          return http.Response(
            jsonEncode({
              'data': {
                'attributes': {'current_user_views': 2, 'max_views': 3},
              },
            }),
            200,
          );
        }),
      );

      expect(done, isTrue);
      expect(await ChapterWatchRulesStore().read('809'), isNull);
      expect((await ChapterWatchRulesStore.forOwner('A').read('809'))!.count, 2);
    });

    test('the owner survives being stored', () {
      final action = PendingAction(
        id: 'a',
        type: PendingActionTypes.chapterView,
        payload: const {'chapter_id': 809},
        createdAt: 1,
        ownerId: '41',
      );
      final restored = PendingAction.fromJsonString(action.toJsonString());
      expect(restored.ownerId, '41');
      expect(restored.markAttempted('x').ownerId, '41');
      // An action queued before actions had an owner.
      final old = PendingAction.fromJson({
        'id': 'a',
        'type': PendingActionTypes.chapterView,
        'payload': <String, dynamic>{'chapter_id': 809},
        'createdAt': 1,
      });
      expect(old.ownerId, isNull);
      expect(old.toJson().containsKey('owner'), isFalse);
    });
  });

  group('data stored before it had an owner', () {
    test('is not readable while nobody is signed in', () async {
      await _seedOwnerlessData();
      await _restart(tokenStored: false);

      expect(await ChapterWatchRulesStore().read('809'), isNull);
      expect(_myQueuedViews(), isEmpty);
      expect(await _myDownloads(), isEmpty);
    });

    test('goes to the first student who signs in, once', () async {
      await _seedOwnerlessData();

      await _signIn('A');
      expect((await ChapterWatchRulesStore().read('809'))!.count, 2);
      expect(_myQueuedViews(), ['old-opening']);
      expect(await _myDownloads(), ['12_809']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(CurrentStudent.legacyOwnerKey), 'A');
      expect(prefs.getBool(CurrentStudent.legacyAdoptedKey), isTrue);
      expect(prefs.containsKey('chapter_watch_rules_809'), isFalse);
      // The file keeps the name it was written under.
      final adopted = EncryptedVideoService().getDownloadedVideo('12_809')!;
      expect(adopted.ownerId, 'A');
      expect(adopted.storedFileName, 'video_12_809.enc');

      await _signOut();
      await _signIn('B');
      expect(await ChapterWatchRulesStore().read('809'), isNull);
      expect(_myQueuedViews(), isEmpty);
      expect(await _myDownloads(), isEmpty);
      expect(prefs.getString(CurrentStudent.legacyOwnerKey), 'A');

      // Signing in again changes nothing for either.
      await _signOut();
      await _signIn('A');
      expect((await ChapterWatchRulesStore().read('809'))!.count, 2);
      expect(_myQueuedViews(), ['old-opening']);
      expect(await _myDownloads(), ['12_809']);
      expect(
        OfflineQueueService().actionsOfEveryAccount().single.ownerId,
        'A',
      );
    });

    test('a later student never takes over ownerless data', () async {
      await _signIn('A');
      await _signOut();
      // Something without an owner turns up after the takeover was done.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'chapter_watch_rules_809',
        jsonEncode({'count': 2, 'limit': 3}),
      );
      await prefs.setString(
        _downloadsKey,
        jsonEncode([_download('12_809').toJson()]),
      );

      await _signIn('B');

      expect(await ChapterWatchRulesStore().read('809'), isNull);
      expect(await _myDownloads(), isEmpty);
      expect(prefs.getString(CurrentStudent.legacyOwnerKey), 'A');
    });

    test('a takeover that was interrupted is finished for the same student '
        'and nobody else', () async {
      await _seedOwnerlessData();
      // The rules and the downloads move; the queue does not.
      CurrentStudent.adopters = [
        ChapterWatchRulesStore.adoptUnowned,
        (_) async => throw StateError('interrupted'),
        EncryptedVideoService.adoptUnowned,
      ];
      await _signIn('A');
      expect((await ChapterWatchRulesStore().read('809'))!.count, 2);
      expect(_myQueuedViews(), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(CurrentStudent.legacyAdoptedKey), isNot(true));

      CurrentStudent.adopters = defaultAdopters;
      await _signOut();
      await _signIn('B');
      expect(_myQueuedViews(), isEmpty);
      expect(await ChapterWatchRulesStore().read('809'), isNull);

      // A is back: the takeover completes.
      await _signOut();
      await _signIn('A');
      expect(_myQueuedViews(), ['old-opening']);
      expect((await ChapterWatchRulesStore().read('809'))!.count, 2);
      expect(await _myDownloads(), ['12_809']);
      expect(prefs.getBool(CurrentStudent.legacyAdoptedKey), isTrue);
    });

    test('a takeover cut short by the app closing is finished by the next '
        'start, with no network', () async {
      await _seedOwnerlessData();
      CurrentStudent.adopters = [(_) async => throw StateError('killed')];
      await _signIn('A');
      expect(await _myDownloads(), isEmpty);

      CurrentStudent.adopters = defaultAdopters;
      await _restart(tokenStored: true);

      expect((await ChapterWatchRulesStore().read('809'))!.count, 2);
      expect(_myQueuedViews(), ['old-opening']);
      expect(await _myDownloads(), ['12_809']);
    });

    test('a record the student already has is not replaced', () async {
      await ChapterWatchRulesStore.forOwner('A')
          .remember('809', count: 3, limit: 3);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'chapter_watch_rules_809',
        jsonEncode({'count': 0, 'limit': 3}),
      );

      await ChapterWatchRulesStore.adoptUnowned('A');
      await ChapterWatchRulesStore.adoptUnowned('A');

      expect(
        (await ChapterWatchRulesStore.forOwner('A').read('809'))!.count,
        3,
      );
      expect(prefs.containsKey('chapter_watch_rules_809'), isFalse);
    });

    test('a student signed in since before the update keeps using it '
        'offline, and owns it once their id is known', () async {
      await _seedOwnerlessData();
      // Updated while signed in: a token, no id kept, no network yet.
      await _restart(tokenStored: true);

      expect(CurrentStudent().id, isNull);
      expect(CurrentStudent().ownerKey, CurrentStudent.unowned);
      expect((await ChapterWatchRulesStore().read('809'))!.count, 2);
      expect(_myQueuedViews(), ['old-opening']);
      expect(await _myDownloads(), ['12_809']);
      // A view counted offline meanwhile.
      await OfflineViewService().incrementOfflineView('809', viewKey: 'new');

      // The first profile answer names the account.
      await CurrentStudent().learn('A');

      expect(CurrentStudent().ownerKey, 'A');
      expect((await ChapterWatchRulesStore().read('809'))!.count, 2);
      expect(_myQueuedViews(), ['old-opening', 'new']);
      expect(await _myDownloads(), ['12_809']);
      expect(
        OfflineQueueService()
            .actionsOfEveryAccount()
            .every((action) => action.ownerId == 'A'),
        isTrue,
      );
    });

    test('once taken over, a session with no known id reads nothing',
        () async {
      await _seedOwnerlessData();
      await _signIn('A');
      await _signOut();

      await SessionManager().setActiveToken('token-of-unknown');

      expect(CurrentStudent().ownerKey, isNull);
      expect(await ChapterWatchRulesStore().read('809'), isNull);
      expect(await _myDownloads(), isEmpty);
      expect(_myQueuedViews(), isEmpty);
    });
  });

  group('download records', () {
    test('the owner survives being stored; an old record has none', () {
      final restored = DownloadedVideo.fromJson(
        _download('12_809', owner: '41').toJson(),
      );
      expect(restored.ownerId, '41');
      expect(restored.storedFileName, 'video_12_809.o41.enc');

      final old = _download('12_809').toJson();
      expect(old.containsKey('ownerId'), isFalse);
      expect(DownloadedVideo.fromJson(old).ownerId, '');
    });

    test('the file name carries the account and cannot leave the folder', () {
      expect(
        EncryptedVideoService.storageFileNameFor('12_809', null),
        EncryptedVideoService.storageFileName('12_809'),
      );
      expect(
        EncryptedVideoService.storageFileNameFor('12_809', ''),
        'video_12_809.enc',
      );
      expect(
        EncryptedVideoService.storageFileNameFor('12_809', '41'),
        'video_12_809.o41.enc',
      );
      final hostile =
          EncryptedVideoService.storageFileNameFor('12_809', '../../x');
      expect(hostile.contains('/'), isFalse);
      expect(hostile.contains('..'), isFalse);
    });

    test('counting a view on a download keeps its owner', () async {
      await _signIn('A');
      await _finishDownload('12_809');
      expect(await EncryptedVideoService().incrementViewCount('12_809'), 1);

      await _signOut();
      await _signIn('B');
      expect(await EncryptedVideoService().incrementViewCount('12_809'), -1);

      await _signOut();
      await _signIn('A');
      await _myDownloads();
      final mine = EncryptedVideoService().getDownloadedVideo('12_809')!;
      expect(mine.currentViews, 1);
      expect(mine.ownerId, 'A');
    });
  });
}
