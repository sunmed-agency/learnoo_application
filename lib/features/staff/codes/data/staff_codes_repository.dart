import 'dart:math';

import 'package:easy_localization/easy_localization.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_exception.dart';

/// `codeable_type` values the app makes codes for (the website also offers
/// library items, exams and live sessions).
class StaffCodeType {
  StaffCodeType._();

  static const course = r'App\Models\Course';
  static const chapter = r'App\Models\Chapter';
}

/// An activation code (`GET /v1/code`, `CodeResource`).
class StaffCode {
  StaffCode(Map<String, dynamic> raw)
      : id = (raw['id'] ?? '').toString(),
        _a = raw['attributes'] is Map ? Map<String, dynamic>.from(raw['attributes'] as Map) : raw;

  final String id;
  final Map<String, dynamic> _a;

  String get code => (_a['code'] ?? '').toString();
  String get codeableType => (_a['codeable_type'] ?? '').toString();
  String get codeableId => (_a['codeable_id'] ?? '').toString();
  bool get isUsed => _a['is_used'] == true;
  bool get isCourse => codeableType == StaffCodeType.course;
  bool get isChapter => codeableType == StaffCodeType.chapter;
  DateTime? get createdAt => _a['created_at'] == null ? null : DateTime.tryParse(_a['created_at'].toString());

  /// `used_by` is the student's record as stored.
  String? get usedBy {
    final u = _a['used_by'];
    if (u is! Map) return null;
    final name = [u['first_name'], u['last_name']].where((p) => p != null && p.toString().trim().isNotEmpty).join(' ');
    return name.isNotEmpty ? name : u['phone']?.toString();
  }
}

class StaffCodePage {
  StaffCodePage(this.rows, this.hasMore);
  final List<StaffCode> rows;
  final bool hasMore;
}

/// A subject or a lesson to pick in the form.
class StaffCodeItem {
  const StaffCodeItem(this.id, this.title);
  final String id;
  final String title;
}

/// Activation codes, the same calls as the website's `codesApi`.
class StaffCodesRepository {
  StaffCodesRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;
  static const perPage = 20;

  static String messageOf(Object error) =>
      error is ApiException ? error.display('errors.request_failed'.tr()) : 'errors.request_failed'.tr();

  /// `GET /v1/code`. [search] matches the code; [courseId] keeps one
  /// subject's codes; [used] true / false / null (all).
  Future<StaffCodePage> list({String search = '', String? courseId, bool? used, int page = 1}) async {
    final body = await _api.get('/v1/code', query: {
      'page': '$page',
      'per_page': '$perPage',
      if (search.trim().isNotEmpty) 'search': search.trim(),
      if (courseId != null) 'codeable_type': StaffCodeType.course,
      'codeable_id': ?courseId,
      if (used != null) 'is_used': used ? '1' : '0',
    });
    return parsePage(body);
  }

  static StaffCodePage parsePage(dynamic body) {
    final m = body is Map ? Map<String, dynamic>.from(body) : <String, dynamic>{};
    final data = m['data'];
    final rows = data is List ? data.whereType<Map>().map((e) => StaffCode(Map<String, dynamic>.from(e))).toList() : <StaffCode>[];
    final meta = m['meta'] is Map ? m['meta'] as Map : m;
    final links = m['links'] is Map ? m['links'] as Map : const {};
    final bool more;
    if (meta['current_page'] is num && meta['last_page'] is num) {
      more = (meta['current_page'] as num) < (meta['last_page'] as num);
    } else if (links.containsKey('next')) {
      more = links['next'] != null;
    } else {
      more = rows.length >= perPage;
    }
    return StaffCodePage(rows, more);
  }

  /// `POST /v1/code`: the codes are made here (8 letters / digits, like the
  /// website), at most 100 at a time; the server refuses one already taken.
  Future<List<String>> create({required String type, required String itemId, required int count}) async {
    final codes = generate(count);
    final body = await _api.post('/v1/code', body: {
      'codeable_id': int.tryParse(itemId) ?? itemId,
      'codeable_type': type,
      'codes': codes,
    });
    final data = body is Map ? body['data'] : null;
    if (data is! List) return codes;
    return data.whereType<Map>().map((e) => StaffCode(Map<String, dynamic>.from(e)).code).where((c) => c.isNotEmpty).toList();
  }

  Future<void> delete(String id) => _api.delete('/v1/code/$id');

  static final _random = Random.secure();
  static const _chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

  static List<String> generate(int count) {
    final out = <String>{};
    while (out.length < count.clamp(1, 100)) {
      out.add(List.generate(8, (_) => _chars[_random.nextInt(_chars.length)]).join());
    }
    return out.toList();
  }

  // ----- pickers -----

  static List<StaffCodeItem> _items(dynamic body) {
    final data = body is Map ? body['data'] : null;
    if (data is! List) return const [];
    return data.whereType<Map>().map((e) {
      final a = e['attributes'] is Map ? e['attributes'] as Map : e;
      return StaffCodeItem((e['id'] ?? a['id'] ?? '').toString(), (a['title'] ?? '').toString());
    }).where((c) => c.id.isNotEmpty).toList();
  }

  /// Subjects the account works on (`GET /v1/course?light=1`).
  Future<List<StaffCodeItem>> courses() async =>
      _items(await _api.get('/v1/course', query: {'light': '1', 'per_page': '500'}));

  /// Lessons of a subject, in its lectures or directly under it.
  Future<List<StaffCodeItem>> lessons(String courseId) async =>
      _items(await _api.get('/v1/chapter', query: {'course_id': courseId, 'light': '1'}));
}
