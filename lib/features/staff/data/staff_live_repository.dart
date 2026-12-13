import 'package:easy_localization/easy_localization.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';

/// A live session as staff see it (`GET /v1/live-room`, JSON:API rows).
class StaffLiveRoom {
  StaffLiveRoom(this.raw);

  final Map<String, dynamic> raw;

  Map<String, dynamic> get _a =>
      raw['attributes'] is Map ? Map<String, dynamic>.from(raw['attributes'] as Map) : raw;

  String get id => (raw['id'] ?? _a['id'] ?? '').toString();
  String get title => (_a['title'] ?? '').toString();
  String get description => (_a['description'] ?? '').toString();
  String get publicationStatus => (_a['publication_status'] ?? 'active').toString();
  bool get isDraft => publicationStatus == 'draft';
  bool get waitingRoom => _a['waiting_room'] == true;
  bool get enableChat => _a['enable_chat'] != false;
  DateTime? get startedAt => _date(_a['started_at']);
  DateTime? get endedAt => _date(_a['ended_at']);

  /// Running now: the teacher pressed start and has not ended it.
  bool get live => _a['host_started_at'] != null && _a['host_ended_at'] == null;
  bool get finished => _a['host_ended_at'] != null || (endedAt != null && endedAt!.isBefore(DateTime.now()));

  List<Map<String, dynamic>> get courses {
    final c = _a['courses'];
    final list = c is Map ? c['data'] : c;
    if (list is! List) return const [];
    return list.whereType<Map>().map((e) {
      final m = Map<String, dynamic>.from(e);
      final at = m['attributes'] is Map ? Map<String, dynamic>.from(m['attributes'] as Map) : m;
      return {'id': (m['id'] ?? at['id']).toString(), 'title': (at['title'] ?? '').toString()};
    }).toList();
  }

  List<String> get courseIds => courses.map((c) => c['id'] as String).toList();
  String get courseTitles => courses.map((c) => c['title']).where((t) => (t as String).isNotEmpty).join('، ');

  /// `attributes.lesson`: the session's lesson in the curriculum.
  String? get lessonLectureId {
    final l = _a['lesson'];
    return l is Map ? l['lecture_id']?.toString() : null;
  }

  static DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse(v.toString().replaceFirst(' ', 'T'));
}

/// What the teacher's controls need from the session (`data` of start / end /
/// settings / recording calls).
class StaffLiveState {
  StaffLiveState(Map<String, dynamic> d)
      : started = d['started'] == true,
        ended = d['ended'] == true,
        recording = d['recording'] == true,
        recordingPaused = d['recording_paused'] == true,
        enableChat = d['enable_chat'] != false,
        waitingRoom = d['waiting_room'] == true;

  final bool started;
  final bool ended;
  final bool recording;
  final bool recordingPaused;
  final bool enableChat;
  final bool waitingRoom;
}

class StaffAttendee {
  StaffAttendee(Map<String, dynamic> d)
      : userId = (d['user_id'] ?? '').toString(),
        name = (d['name'] ?? '').toString(),
        phone = d['phone']?.toString(),
        code = d['student_code']?.toString(),
        host = d['host'] == true,
        inRoom = d['in_room'] == true,
        blocked = d['blocked'] == true,
        canSpeak = d['can_speak'] == true,
        admitted = d['admitted'] == true,
        seconds = (d['seconds'] is num) ? (d['seconds'] as num).toInt() : 0;

  final String userId;
  final String name;
  final String? phone;
  final String? code;
  final bool host;
  final bool inRoom;
  final bool blocked;
  final bool canSpeak;
  final bool admitted;
  final int seconds;
}

/// Everything the staff side of the app asks the server about live sessions.
/// Same endpoints as the website (`liveRoomsApi` / `liveSessionApi`); the
/// server checks the account's role, scope and permissions on each call.
class StaffLiveRepository {
  StaffLiveRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;
  static const _base = '/v1/live-room';

  static String messageOf(Object error) =>
      error is ApiException ? error.display('errors.request_failed'.tr()) : 'errors.request_failed'.tr();

  Future<List<StaffLiveRoom>> list() async {
    final body = await _api.get(_base, query: {'per_page': '100'});
    final data = body is Map ? body['data'] : null;
    final rows = data is List ? data.whereType<Map>().map((e) => StaffLiveRoom(Map<String, dynamic>.from(e))).toList() : <StaffLiveRoom>[];
    // Running first, then the next ones, then the past (latest first).
    int rank(StaffLiveRoom r) => r.live ? 0 : (r.finished ? 2 : 1);
    rows.sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      if (byRank != 0) return byRank;
      final sa = a.startedAt ?? DateTime(2000), sb = b.startedAt ?? DateTime(2000);
      return rank(a) == 2 ? sb.compareTo(sa) : sa.compareTo(sb);
    });
    return rows;
  }

  Future<StaffLiveRoom> show(String id) async {
    final body = await _api.get('$_base/$id');
    return StaffLiveRoom(Map<String, dynamic>.from((body as Map)['data'] as Map));
  }

  /// `POST /v1/live-room` (new) or `PUT /v1/live-room/{id}`.
  Future<StaffLiveRoom> save(Map<String, dynamic> payload, {String? id}) async {
    final body = id == null ? await _api.post(_base, body: payload) : await _api.put('$_base/$id', body: payload);
    final data = body is Map ? body['data'] : null;
    return StaffLiveRoom(data is Map ? Map<String, dynamic>.from(data) : const {});
  }

  Future<void> delete(String id) => _api.delete('$_base/$id');

  /// Subjects the account may schedule for (`GET /v1/course?light=1`).
  Future<List<Map<String, String>>> courses() async {
    final body = await _api.get('/v1/course', query: {'light': '1', 'per_page': '500'});
    final data = body is Map ? body['data'] : null;
    if (data is! List) return const [];
    return data.whereType<Map>().map((e) {
      final a = e['attributes'] is Map ? e['attributes'] as Map : e;
      return {'id': (e['id'] ?? a['id']).toString(), 'title': (a['title'] ?? '').toString()};
    }).where((c) => c['id']!.isNotEmpty).toList();
  }

  /// Lectures of a subject, for "put the session in this lecture".
  Future<List<Map<String, String>>> lectures(String courseId) async {
    final body = await _api.get('/v1/course/$courseId');
    final data = body is Map ? body['data'] : null;
    final a = data is Map && data['attributes'] is Map ? data['attributes'] as Map : const {};
    final raw = a['lectures'];
    final list = raw is Map ? raw['data'] : raw;
    if (list is! List) return const [];
    return list.whereType<Map>().map((e) {
      final at = e['attributes'] is Map ? e['attributes'] as Map : e;
      return {'id': (e['id'] ?? at['id']).toString(), 'title': (at['title'] ?? '').toString()};
    }).toList();
  }

  // ----- running a session -----

  Future<StaffLiveState?> _state(String id, String path, [Map<String, dynamic>? payload]) async {
    final body = await _api.post('$_base/$id/$path', body: payload);
    final data = body is Map ? body['data'] : null;
    return data is Map && data.containsKey('started') ? StaffLiveState(Map<String, dynamic>.from(data)) : null;
  }

  Future<StaffLiveState?> start(String id) => _state(id, 'start');
  Future<StaffLiveState?> end(String id) => _state(id, 'end');
  Future<StaffLiveState?> settings(String id, {bool? chat, bool? waitingRoom}) =>
      _state(id, 'settings', {if (chat != null) 'enable_chat': chat, if (waitingRoom != null) 'waiting_room': waitingRoom});
  Future<StaffLiveState?> recordingStart(String id) => _state(id, 'recording/start');
  Future<StaffLiveState?> recordingStop(String id, {bool pause = false}) => _state(id, 'recording/stop', {'pause': pause});

  Future<void> speak(String id, String userId, bool allow) => _api.post('$_base/$id/participants/$userId/speak', body: {'allow': allow});
  Future<void> admit(String id, String userId) => _api.post('$_base/$id/participants/$userId/admit');
  Future<void> admitAll(String id) => _api.post('$_base/$id/admit-all');
  Future<void> muteAll(String id) => _api.post('$_base/$id/mute-all');
  Future<void> remove(String id, String userId, {bool block = false}) =>
      _api.post('$_base/$id/participants/$userId/remove', body: {'block': block});

  Future<List<StaffAttendee>> attendance(String id) async {
    final body = await _api.get('$_base/$id/attendance');
    final data = body is Map ? body['data'] : null;
    return data is List ? data.whereType<Map>().map((e) => StaffAttendee(Map<String, dynamic>.from(e))).toList() : const [];
  }
}
