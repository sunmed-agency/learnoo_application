import 'package:easy_localization/easy_localization.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_exception.dart';
import 'staff_content_models.dart';
import 'staff_http.dart';

/// Subjects, lectures and lessons as the website's content manager handles
/// them (`coursesApi`, `lecturesApi`, `chaptersApi`). The server checks the
/// account's role, scope and permissions on every call.
class StaffContentRepository {
  StaffContentRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;

  static String messageOf(Object error) =>
      error is ApiException ? error.display('errors.request_failed'.tr()) : 'errors.request_failed'.tr();

  // ----- subjects -----

  /// `GET /v1/course?light=1`: the subjects this account may list (a teacher: their own).
  Future<List<StaffCourse>> courses() async {
    final body = await _api.get('/v1/course', query: {'light': '1', 'per_page': '500'});
    final data = body is Map ? body['data'] : null;
    if (data is! List) return const [];
    return data.whereType<Map>().map((e) => StaffCourse(Map<String, dynamic>.from(e))).where((c) => c.id.isNotEmpty).toList();
  }

  /// `GET /v1/course/{id}`: the subject with its lectures and their lessons.
  Future<StaffCourse> course(String id) async {
    final body = await _api.get('/v1/course/$id');
    return StaffCourse(Map<String, dynamic>.from((body as Map)['data'] as Map));
  }

  /// `PUT /v1/course/{id}`. The server wants title and status every time, and
  /// from the owner / a supervisor also the subject's category and price; a
  /// teacher may not send those.
  Future<void> updateCourse(StaffCourse course, {String? title, bool? published, required bool isInstructor}) {
    return _api.put('/v1/course/${course.id}', body: {
      'title': title ?? course.title,
      'status': (published ?? course.isPublished) ? 1 : 0,
      if (!isInstructor && course.categoryId != null) 'category_id': course.categoryId,
      if (!isInstructor) 'price': course.price,
    });
  }

  /// `PATCH /v1/course/{id}/approval`: 1 approve, 2 decline (with a reason).
  Future<void> review(String courseId, {required bool approve, String? reason}) =>
      StaffHttp.patch('/v1/course/$courseId/approval', {
        'approval': approve ? 1 : 2,
        if (!approve && reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });

  Future<void> deleteCourse(String id) => _api.delete('/v1/course/$id');

  // ----- lectures -----

  Future<void> createLecture(String courseId, String title) =>
      _api.post('/v1/lecture', body: {'course_id': int.tryParse(courseId) ?? courseId, 'title': title});

  Future<void> renameLecture(StaffLecture lecture, String title) => _api.put('/v1/lecture/${lecture.id}',
      body: {'course_id': int.tryParse(lecture.courseId) ?? lecture.courseId, 'title': title});

  Future<void> deleteLecture(String id) => _api.delete('/v1/lecture/$id');

  // ----- lessons -----

  /// `POST /v1/chapter` (multipart, like the website): a lesson with a PDF
  /// (`attachments[0]`) and / or a video (`video`). The server converts the
  /// video for streaming afterwards.
  Future<void> createChapter({
    required String lectureId,
    required String title,
    String? pdfPath,
    String? videoPath,
    void Function(double progress)? onProgress,
  }) =>
      StaffHttp.upload('/v1/chapter',
          fields: {'lecture_id': lectureId, 'title': title, 'type': 'chapter'},
          files: {
            'attachments[0]': ?pdfPath,
            'video': ?videoPath,
          },
          onProgress: onProgress);

  Future<void> renameChapter(StaffChapter chapter, String title) => _api.put('/v1/chapter/${chapter.id}', body: {
        'title': title,
        if (chapter.lectureId.isNotEmpty) 'lecture_id': int.tryParse(chapter.lectureId) ?? chapter.lectureId,
      });

  Future<void> deleteChapter(String id) => _api.delete('/v1/chapter/$id');

  /// `GET /v1/chapter/{id}/viewers` (30 a page; `search` finds any student by
  /// phone, name or code, watched or not).
  Future<StaffViewersPage> viewers(String chapterId, {int page = 1, String? search}) async {
    final body = await _api.get('/v1/chapter/$chapterId/viewers', query: {
      'page': '$page',
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
    });
    return StaffViewersPage(body is Map ? Map<String, dynamic>.from(body) : const {});
  }
}
