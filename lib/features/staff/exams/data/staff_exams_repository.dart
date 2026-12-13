import 'package:easy_localization/easy_localization.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_exception.dart';
import '../../content/data/staff_content_models.dart';
import 'staff_exams_models.dart';

/// Exams and their results, the same endpoints as the website
/// (`quizzesApi`, `quizAttemptsApi`, `quizAttemptResultApi`).
class StaffExamsRepository {
  StaffExamsRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;

  static String messageOf(Object error) =>
      error is ApiException ? error.display('errors.request_failed'.tr()) : 'errors.request_failed'.tr();

  /// `GET /v1/quiz` page by page (the server pages it; a teacher gets their own).
  Future<List<StaffExam>> exams() async {
    final all = <StaffExam>[];
    for (var page = 1; page <= 30; page++) {
      final body = await _api.get('/v1/quiz', query: {'per_page': '100', 'page': '$page'});
      final map = body is Map ? Map<String, dynamic>.from(body) : const <String, dynamic>{};
      final rows = map['data'] is List ? (map['data'] as List).whereType<Map>().map((e) => StaffExam(Map<String, dynamic>.from(e))) : const <StaffExam>[];
      all.addAll(rows);
      final meta = map['meta'] is Map ? map['meta'] as Map : const {};
      final last = int.tryParse('${meta['last_page'] ?? ''}');
      if (last != null ? page >= last : rows.length < 100) break;
    }
    return all;
  }

  /// Subjects for the filter (`GET /v1/course?light=1`).
  Future<List<StaffCourse>> courses() async {
    final body = await _api.get('/v1/course', query: {'light': '1', 'per_page': '500'});
    final data = body is Map ? body['data'] : null;
    if (data is! List) return const [];
    return data.whereType<Map>().map((e) => StaffCourse(Map<String, dynamic>.from(e))).where((c) => c.id.isNotEmpty).toList();
  }

  /// `PUT /v1/quiz/{id}` with `status` only (publish / hide), like the website's list.
  Future<void> setStatus(String examId, bool active) => _api.put('/v1/quiz/$examId', body: {'status': active ? 'active' : 'draft'});

  /// `GET /v1/quiz-attempt?quiz_id=` (10 a page).
  Future<StaffAttemptsPage> attempts(String examId, {int page = 1}) async {
    final body = await _api.get('/v1/quiz-attempt', query: {'quiz_id': examId, 'page': '$page'});
    return StaffAttemptsPage(body is Map ? Map<String, dynamic>.from(body) : const {}, requestedPage: page);
  }

  /// `GET /v1/quiz-attempts/{id}/result`: the student's answers with the questions.
  /// Marks a written answer (`POST quiz-user-answer/{id}/grade`): marks out of the question's, and a comment the student sees.
  Future<void> grade(String answerId, double score, String comment) =>
      _api.post('/v1/quiz-user-answer/$answerId/grade', body: {'score': score, 'feedback': comment.trim().isEmpty ? null : comment.trim()});

  Future<StaffAttemptResult> result(String attemptId) async {
    final body = await _api.get('/v1/quiz-attempts/$attemptId/result');
    return StaffAttemptResult(body is Map ? Map<String, dynamic>.from(body) : const {});
  }
}
