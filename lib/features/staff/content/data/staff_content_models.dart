import 'json_api.dart';

/// A subject (`courses` row of `GET /v1/course` / `GET /v1/course/{id}`).
/// `status`: 0 draft, 1 published. `approval`: 0 pending, 1 approved, 2 declined.
class StaffCourse {
  StaffCourse(Map<String, dynamic> row)
      : id = jsonId(row),
        _a = jsonAttrs(row);

  final String id;
  final Map<String, dynamic> _a;

  String get title => jsonStr(_a['title']);
  String get subTitle => jsonStr(_a['sub_title']);
  String? get thumbnail => _a['thumbnail']?.toString();
  int get status => jsonInt(_a['status']) ?? 0;
  bool get isPublished => status == 1;
  int get approval => jsonInt(_a['approval']) ?? 0;
  bool get isApproved => approval == 1;
  bool get isPending => approval == 0;
  bool get isDeclined => approval == 2;
  String get reason => jsonStr(_a['reason']);
  int? get categoryId => jsonInt(_a['category_id']);
  num get price => jsonDouble(_a['price']) ?? 0;
  String get instructorName => _a['instructor'] == null ? '' : jsonUserName(_a['instructor']);

  Map<String, dynamic> get _stats => jsonMap(_a['stats']);
  int get lecturesCount => jsonInt(_stats['lectures']) ?? lectures.length;
  int get chaptersCount => jsonInt(_stats['chapters']) ?? 0;
  int get examsCount => jsonInt(_stats['exams']) ?? 0;
  int? get studentsCount => jsonInt(_stats['students']);

  /// Only in `GET /v1/course/{id}`: the lectures, sorted by `order` then id.
  List<StaffLecture> get lectures {
    final list = jsonList(_a['lectures']).map(StaffLecture.new).toList();
    list.sort((a, b) {
      final o = a.order.compareTo(b.order);
      return o != 0 ? o : (int.tryParse(a.id) ?? 0).compareTo(int.tryParse(b.id) ?? 0);
    });
    return list;
  }

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return title.toLowerCase().contains(q) || subTitle.toLowerCase().contains(q) || instructorName.toLowerCase().contains(q);
  }
}

/// A lecture (`lectures` row). Lectures have no draft state on the server.
class StaffLecture {
  StaffLecture(Map<String, dynamic> row)
      : id = jsonId(row),
        _a = jsonAttrs(row);

  final String id;
  final Map<String, dynamic> _a;

  String get title => jsonStr(_a['title']);
  String get courseId => jsonStr(_a['course_id']);
  int get order => jsonInt(_a['order']) ?? 0;
  bool get isReleased => jsonBool(_a['is_released']) ?? true;
  List<StaffChapter> get chapters => jsonList(_a['chapters']).map(StaffChapter.new).toList();
}

enum StaffLessonKind { video, pdf, videoPdf, note, live, empty }

/// A lesson (`chapters` row). `type` is chapter | note | live.
class StaffChapter {
  StaffChapter(Map<String, dynamic> row)
      : id = jsonId(row),
        _a = jsonAttrs(row);

  final String id;
  final Map<String, dynamic> _a;

  String get title => jsonStr(_a['title']);
  String get type => jsonStr(_a['type']).isEmpty ? 'chapter' : jsonStr(_a['type']);
  String get lectureId => jsonStr(_a['lecture_id']);
  String get duration => jsonStr(_a['duration']);

  /// Set once a video was uploaded: queued | processing | ready | failed.
  String? get videoStatus => _a['video_status']?.toString();
  int? get conversionProgress => jsonInt(_a['conversion_progress']);
  bool get hasVideo => videoStatus != null || _a['main_video'] != null || _a['video'] != null;
  bool get isReleased => jsonBool(_a['is_released']) ?? true;
  DateTime? get scheduleStart => jsonDate(_a['schedule_start']);
  int get maxViews => jsonInt(_a['max_views']) ?? 0;

  List<String> get attachmentNames =>
      jsonList(_a['attachments']).map((e) => jsonStr(jsonAttrs(e)['name'])).where((n) => n.isNotEmpty).toList();
  /// Lesson files are PDFs (the website uploads PDFs as a lesson's attachments).
  bool get hasPdf => jsonList(_a['attachments']).isNotEmpty;

  StaffLessonKind get kind {
    if (type == 'live') return StaffLessonKind.live;
    if (type == 'note') return StaffLessonKind.note;
    if (hasVideo && hasPdf) return StaffLessonKind.videoPdf;
    if (hasVideo) return StaffLessonKind.video;
    if (hasPdf) return StaffLessonKind.pdf;
    return StaffLessonKind.empty;
  }
}

/// One row of `GET /v1/chapter/{id}/viewers`.
class StaffViewer {
  StaffViewer(Map<String, dynamic> row)
      : name = jsonUserName(row['user']),
        phone = jsonAttrs(row['user'])['phone']?.toString(),
        code = jsonAttrs(row['user'])['student_code']?.toString(),
        count = jsonInt(row['count']) ?? 0,
        maxViews = jsonInt(row['max_views']) ?? 0,
        remaining = jsonInt(row['remaining_views']),
        lastAt = jsonDate(row['updated_at'] ?? row['created_at']);

  final String name;
  final String? phone;
  final String? code;
  final int count;

  /// This student's limit; 0 = unlimited.
  final int maxViews;
  final int? remaining;
  final DateTime? lastAt;
}

/// A page of viewers (Laravel paginator + the lesson's `max_views`).
class StaffViewersPage {
  StaffViewersPage(Map<String, dynamic> body)
      : rows = jsonList(body['data']).map(StaffViewer.new).toList(),
        page = jsonInt(body['current_page']) ?? 1,
        lastPage = jsonInt(body['last_page']) ?? 1,
        total = jsonInt(body['total']),
        maxViews = jsonInt(body['max_views']) ?? 0;

  final List<StaffViewer> rows;
  final int page;
  final int lastPage;
  final int? total;
  final int maxViews;
  bool get hasMore => page < lastPage;
}
