import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../local/hive_boxes.dart';
import '../services/chapter_watch_rules.dart';
import '../services/encrypted_video_service.dart';
import '../sync/offline_queue_service.dart';
import 'session_manager.dart';

/// Who is signed in on this device, known without the network.
///
/// What a student keeps on the phone — downloads, views counted offline and
/// not delivered yet, the view rules of each lesson — belongs to the account,
/// not to the phone. Every such store is keyed by [ownerKey], so a second
/// student who signs in on the same phone starts with nothing of the first.
///
/// The id is the server's user id. It is written to the device when the
/// session is activated (it comes with the login answer) and read back by
/// [load] at startup, so a student who opens the app offline is still known.
class CurrentStudent {
  CurrentStudent._internal();
  static final CurrentStudent _instance = CurrentStudent._internal();
  factory CurrentStudent() => _instance;

  /// The signed-in account's id, kept across restarts.
  static const String idKey = 'current_student_id';

  /// The account that took over what was stored before data had an owner.
  static const String legacyOwnerKey = 'offline_legacy_owner';

  /// Set once that takeover has completed in every store.
  static const String legacyAdoptedKey = 'offline_legacy_adopted';

  /// The account the cached server answers (courses, lessons, progress,
  /// comments) were fetched for.
  static const String cacheOwnerKey = 'response_cache_owner';

  /// The [ownerKey] of data that has no owner yet.
  static const String unowned = '';

  /// Boxes holding server answers given to one account.
  static const List<String> responseCacheBoxes = [
    HiveBoxes.courses,
    HiveBoxes.chapters,
    HiveBoxes.lectures,
    HiveBoxes.progress,
    HiveBoxes.comments,
  ];

  /// Moves ownerless data of each store to the account given. Each one only
  /// touches what has no owner, so running it again changes nothing.
  @visibleForTesting
  static List<Future<void> Function(String id)> adopters = [
    ChapterWatchRulesStore.adoptUnowned,
    (id) => OfflineQueueService().adoptUnowned(id),
    EncryptedVideoService.adoptUnowned,
  ];

  String? _id;
  bool _signedIn = false;
  bool _legacyClaimed = false;

  /// Bumped whenever the signed-in account changes.
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  /// The signed-in account's id; `null` when nobody is signed in or the id
  /// has not been learnt yet.
  String? get id => _signedIn ? _id : null;

  bool get isSignedIn => _signedIn;

  /// The key owner-scoped stores read and write under.
  ///
  ///  * `null` — nobody is signed in: nothing is readable.
  ///  * the account id — the usual case.
  ///  * [unowned] — a session that began before ids were kept (the app was
  ///    updated while signed in) and has not reached the server since: it
  ///    still works on the ownerless data, which becomes its own as soon as
  ///    its id is learnt. Never once that data has been taken over.
  String? get ownerKey {
    if (!_signedIn) return null;
    final id = _id;
    if (id != null) return id;
    return _legacyClaimed ? null : unowned;
  }

  /// Whether data recorded for [ownerId] (`null`/empty: no owner) is the
  /// signed-in account's.
  bool owns(String? ownerId) {
    final key = ownerKey;
    if (key == null) return false;
    return (ownerId ?? unowned) == key;
  }

  static String? _normalize(Object? id) {
    final value = id?.toString().trim() ?? '';
    return value.isEmpty || value == 'null' ? null : value;
  }

  /// Reads the persisted account at startup. No network.
  ///
  /// [isSignedIn] says whether a verified token is stored.
  Future<void> load({Future<bool> Function()? isSignedIn}) async {
    final prefs = await SharedPreferences.getInstance();
    final signedIn = await (isSignedIn ?? () => SessionManager().isSignedIn)();
    _legacyClaimed = prefs.getString(legacyOwnerKey) != null;
    if (!signedIn) {
      _signedIn = false;
      _id = null;
      if (prefs.containsKey(idKey)) await prefs.remove(idKey);
      return;
    }
    final id = _normalize(prefs.getString(idKey));
    _signedIn = true;
    _id = id;
    // Finishes a takeover the last run did not complete.
    if (id != null) await _become(id, prefs);
  }

  /// A session was activated for the account [id] (from the login answer).
  Future<void> signedIn(Object? id) async {
    final known = _normalize(id);
    _signedIn = true;
    _id = known;
    try {
      final prefs = await SharedPreferences.getInstance();
      _legacyClaimed = prefs.getString(legacyOwnerKey) != null;
      if (known != null) {
        await _become(known, prefs);
        return;
      }
      // An account whose id is not known yet: nothing cached for a known
      // account may be shown to it.
      await prefs.remove(idKey);
      if (prefs.getString(cacheOwnerKey) != null) {
        await _clearResponseCaches();
        await prefs.remove(cacheOwnerKey);
      }
    } catch (e) {
      debugPrint('[CurrentStudent] sign-in bookkeeping failed: $e');
    } finally {
      changes.value++;
    }
  }

  /// The server named the signed-in account (`GET /v1/auth/me`).
  Future<void> learn(Object? id) async {
    final known = _normalize(id);
    if (!_signedIn || known == null || known == _id) return;
    _id = known;
    try {
      await _become(known, await SharedPreferences.getInstance());
    } catch (e) {
      debugPrint('[CurrentStudent] could not keep the account id: $e');
    } finally {
      changes.value++;
    }
  }

  /// The session ended. Nothing the account owns is deleted.
  Future<void> signedOut() async {
    final changed = _signedIn;
    _signedIn = false;
    _id = null;
    if (changed) changes.value++;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(idKey);
    } catch (e) {
      debugPrint('[CurrentStudent] could not forget the account id: $e');
    }
  }

  Future<void> _become(String id, SharedPreferences prefs) async {
    _id = id;
    _signedIn = true;
    if (prefs.getString(idKey) != id) await prefs.setString(idKey, id);

    // Data stored before it had an owner goes to the first account that
    // signs in — claimed before anything moves, so an interrupted takeover
    // is finished for that account and never by another.
    var legacyOwner = prefs.getString(legacyOwnerKey);
    if (legacyOwner == null) {
      await prefs.setString(legacyOwnerKey, id);
      legacyOwner = id;
    }
    _legacyClaimed = true;
    if (legacyOwner == id && prefs.getBool(legacyAdoptedKey) != true) {
      var complete = true;
      for (final adopt in adopters) {
        try {
          await adopt(id);
        } catch (e) {
          complete = false;
          debugPrint('[CurrentStudent] takeover of stored data incomplete: $e');
        }
      }
      if (complete) await prefs.setBool(legacyAdoptedKey, true);
    }

    final cacheOwner = prefs.getString(cacheOwnerKey);
    if (cacheOwner != id) {
      // Answers cached for another account; a cache with no owner recorded
      // goes with the ownerless data to the account that took it over.
      if (cacheOwner != null || legacyOwner != id) {
        await _clearResponseCaches();
      }
      await prefs.setString(cacheOwnerKey, id);
    }
  }

  Future<void> _clearResponseCaches() async {
    for (final name in responseCacheBoxes) {
      try {
        if (Hive.isBoxOpen(name)) await Hive.box<dynamic>(name).clear();
      } catch (e) {
        debugPrint('[CurrentStudent] could not clear cache "$name": $e');
      }
    }
  }

  /// Puts the accessor in a known state without touching storage.
  @visibleForTesting
  void debugSet({String? id, bool signedIn = true, bool legacyClaimed = false}) {
    _signedIn = signedIn;
    _id = signedIn ? id : null;
    _legacyClaimed = legacyClaimed;
  }
}
