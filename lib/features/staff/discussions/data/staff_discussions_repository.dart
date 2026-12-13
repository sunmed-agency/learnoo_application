import 'package:easy_localization/easy_localization.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/api_exception.dart';

/// A lesson discussion (`DiscussionResource`, JSON:API): a student's question
/// on a lesson, with its whole thread nested in `attributes.replies`.
class StaffDiscussion {
  StaffDiscussion(this.raw);

  final Map<String, dynamic> raw;

  static Map<String, dynamic> _m(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : const {};

  /// `{data: {id, attributes}}` or `{id, attributes}` or plain attributes.
  static Map<String, dynamic> _attrsOf(dynamic v) {
    var m = _m(v);
    if (m['data'] is Map) m = _m(m['data']);
    return m['attributes'] is Map ? _m(m['attributes']) : m;
  }

  Map<String, dynamic> get _a => raw['attributes'] is Map ? _m(raw['attributes']) : raw;
  Map<String, dynamic> get _user => _attrsOf(_a['user']);
  Map<String, dynamic> get _chapter => _attrsOf(_a['chapter']);

  String get id => (raw['id'] ?? _a['id'] ?? '').toString();
  int? get chapterId => int.tryParse('${_a['chapter_id'] ?? ''}');
  String? get parentId {
    final p = _a['parent_id']?.toString().trim();
    return p == null || p.isEmpty ? null : p;
  }

  /// text or voice.
  String get type => (_a['type'] ?? 'text').toString();
  bool get isVoice => type == 'voice';

  /// The text, or for a voice note its full URL.
  String get content => (_a['content'] ?? '').toString();
  int get moment => _a['moment'] is num ? (_a['moment'] as num).toInt() : int.tryParse('${_a['moment'] ?? ''}') ?? 0;

  /// The picture's full URL (the server sends a path under /storage).
  String? get imageUrl {
    final path = _a['image']?.toString().trim() ?? '';
    if (path.isEmpty) return null;
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    final clean = path.replaceAll('\\', '/').replaceAll(RegExp(r'^/+'), '');
    return clean.startsWith('storage/') ? '${ApiConstants.baseUrl}/$clean' : '${ApiConstants.baseUrl}/storage/$clean';
  }

  DateTime? get createdAt => DateTime.tryParse('${_a['created_at'] ?? ''}');

  String get authorName => [_user['first_name'], _user['last_name']]
      .where((p) => p != null && '$p'.trim().isNotEmpty)
      .join(' ');

  /// The author's role as `UserRole::getOne` names it (Student, Instructor, Admin, Support, Super Admin).
  String get authorRole => (_user['role'] ?? '').toString();
  bool get byStaff => const {'instructor', 'admin', 'support', 'superadmin'}.contains(authorRole.toLowerCase().replaceAll(' ', ''));

  String get lessonTitle => (_chapter['title'] ?? '').toString();
  String get lectureTitle => _attrsOf(_chapter['lecture'])['title']?.toString() ?? '';
  String get courseTitle => _attrsOf(_chapter['course'])['title']?.toString() ?? '';

  /// The direct replies, oldest first, each with its own replies.
  List<StaffDiscussion> get replies {
    final r = _a['replies'];
    final list = r is Map ? r['data'] : r;
    return list is List ? list.whereType<Map>().map((e) => StaffDiscussion(_m(e))).toList() : const [];
  }

  /// Every message under this one, at any depth.
  int get threadCount => replies.fold(0, (n, r) => n + 1 + r.threadCount);

  /// Answered when someone from staff replied anywhere in the thread.
  bool get answered => replies.any((r) => r.byStaff || r.answered);
}

class DiscussionPage {
  const DiscussionPage(this.items, {this.page = 1, this.lastPage = 1});

  factory DiscussionPage.fromJson(dynamic body) {
    final data = body is Map ? body['data'] : null;
    final meta = body is Map && body['meta'] is Map ? body['meta'] as Map : const {};
    int n(dynamic v, int d) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? d;
    return DiscussionPage(
      data is List ? data.whereType<Map>().map((e) => StaffDiscussion(Map<String, dynamic>.from(e))).toList() : const [],
      page: n(meta['current_page'], 1),
      lastPage: n(meta['last_page'], 1),
    );
  }

  final List<StaffDiscussion> items;
  final int page;
  final int lastPage;
  bool get hasMore => page < lastPage;
}

/// Lesson discussions for staff, like the website's discussions page
/// (`discussionsApi`): questions with their threads, reply, delete.
class StaffDiscussionsRepository {
  StaffDiscussionsRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;
  static const _base = '/v1/discussion';

  static String messageOf(Object error) =>
      error is ApiException ? error.display('errors.request_failed'.tr()) : 'errors.request_failed'.tr();

  /// `GET /v1/discussion?page=&per_page=&unanswered=1`: questions only (latest
  /// first), each with its whole thread. The server limits a teacher to their subjects.
  Future<DiscussionPage> list({int page = 1, int perPage = 15, bool unanswered = false}) async {
    final body = await _api.get(_base, query: {
      'page': '$page',
      'per_page': '$perPage',
      if (unanswered) 'unanswered': '1',
    });
    return DiscussionPage.fromJson(body);
  }

  /// One question with its thread (`?discussion_id=` finds the top of the thread).
  Future<StaffDiscussion?> thread(String id) async {
    final page = DiscussionPage.fromJson(await _api.get(_base, query: {'discussion_id': id, 'per_page': '1'}));
    return page.items.isEmpty ? null : page.items.first;
  }

  /// A text reply under [parent], on the same lesson and video moment.
  Future<void> reply(StaffDiscussion parent, String text) => _api.post(_base, body: {
        'chapter_id': parent.chapterId,
        'type': 'text',
        'discussion_type': 'text',
        'content': text,
        'moment': parent.moment,
        'parent_id': int.tryParse(parent.id) ?? parent.id,
      });

  Future<void> delete(String id) => _api.delete('$_base/$id');
}
