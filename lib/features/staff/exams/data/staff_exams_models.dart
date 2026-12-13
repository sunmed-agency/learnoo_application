import '../../content/data/json_api.dart';

/// An exam (`quizzes` row of `GET /v1/quiz`). `status`: draft | active.
class StaffExam {
  StaffExam(Map<String, dynamic> row)
      : id = jsonId(row),
        _a = jsonAttrs(row);

  final String id;
  final Map<String, dynamic> _a;

  String get title => jsonStr(_a['title']);
  String get status => jsonStr(_a['status']).isEmpty ? 'active' : jsonStr(_a['status']);
  bool get isActive => status == 'active';

  /// Display name from `QuizTypes::getOne` (e.g. Exam, Homework).
  String get type => jsonStr(_a['type']);
  int? get duration => jsonInt(_a['duration']);
  double? get totalMarks => jsonDouble(_a['total_marks']);
  double? get passingMarks => jsonDouble(_a['passing_marks']);
  int get maxAttempts => jsonInt(_a['max_attempts']) ?? 0;
  int get questionsCount => jsonList(_a['questions']).length;
  String get courseTitle => jsonStr(_a['course_title']);
  DateTime? get startTime => jsonDate(_a['start_time']);
  DateTime? get endTime => jsonDate(_a['end_time']);

  /// Every subject the exam belongs to: shared ones (`courses_ids`) and the
  /// subject of its own course or lesson (`owning_course_ids`).
  Set<String> get courseIds {
    final ids = <String>{};
    for (final key in ['courses_ids', 'owning_course_ids']) {
      final v = _a[key];
      if (v is List) ids.addAll(v.where((e) => e != null).map((e) => e.toString()));
    }
    final own = _a['course_id'];
    if (own != null) ids.add(own.toString());
    return ids;
  }

  StaffExam withStatus(String newStatus) {
    final a = Map<String, dynamic>.from(_a)..['status'] = newStatus;
    return StaffExam({'id': id, 'attributes': a});
  }
}

/// A student's attempt (`quiz-attempts` row of `GET /v1/quiz-attempt?quiz_id=`).
class StaffAttempt {
  StaffAttempt(Map<String, dynamic> row)
      : id = jsonId(row),
        _a = jsonAttrs(row);

  final String id;
  final Map<String, dynamic> _a;

  String get userName {
    final n = jsonUserName(_a['user']);
    return n.isNotEmpty ? n : jsonStr(_a['user_id']);
  }

  String? get userPhone => jsonAttrs(_a['user'])['phone']?.toString();
  String? get userCode => jsonAttrs(_a['user'])['student_code']?.toString();
  double get score => jsonDouble(_a['score']) ?? 0;
  double get totalScore => jsonDouble(_a['total_score']) ?? 0;
  DateTime? get startedAt => jsonDate(_a['started_at']);
  DateTime? get finishedAt => jsonDate(_a['finished_at']);
  bool get finished => finishedAt != null;
  double? get percentage => totalScore > 0 ? (score / totalScore * 100) : null;

  /// Written answers still waiting for the teacher's mark.
  int get pendingReview => jsonInt(_a['pending_review_count']) ?? 0;
}

class StaffAttemptsPage {
  StaffAttemptsPage(Map<String, dynamic> body, {required int requestedPage})
      : rows = jsonList(body['data']).map(StaffAttempt.new).toList(),
        page = jsonInt(jsonMap(body['meta'])['current_page']) ?? requestedPage,
        lastPage = jsonInt(jsonMap(body['meta'])['last_page']),
        total = jsonInt(jsonMap(body['meta'])['total']);

  final List<StaffAttempt> rows;
  final int page;
  final int? lastPage;
  final int? total;

  /// Without paging meta, a full page (10) may have a next one.
  bool get hasMore => lastPage != null ? page < lastPage! : rows.length >= 10;
}

/// One option of a question.
class StaffOption {
  StaffOption(Map<String, dynamic> row)
      : id = jsonId(row),
        text = jsonStr(jsonAttrs(row)['text']),
        isCorrect = jsonBool(jsonAttrs(row)['is_correct']) ?? false;

  final String id;
  final String text;
  final bool isCorrect;
}

/// A student's answer with its question, from `GET /v1/quiz-attempts/{id}/result`.
class StaffAnswer {
  StaffAnswer(Map<String, dynamic> answer, Map<String, dynamic>? question)
      : id = jsonStr(answer['id']),
        questionText = jsonStr(jsonMap(answer['quiz_question'])['text']).isNotEmpty
            ? jsonStr(jsonMap(answer['quiz_question'])['text'])
            : jsonStr(jsonAttrs(question)['text']),
        questionType = jsonStr(jsonMap(answer['quiz_question'])['type']).isNotEmpty
            ? jsonStr(jsonMap(answer['quiz_question'])['type'])
            : jsonStr(jsonAttrs(question)['type']),
        questionScore = jsonDouble(jsonMap(answer['quiz_question'])['score']) ?? jsonDouble(jsonAttrs(question)['score']),
        autoCorrect = jsonBool(jsonMap(answer['quiz_question'])['auto_correct']) ?? jsonBool(jsonAttrs(question)['auto_correct']),
        imageUrl = jsonMap(answer['quiz_question'])['image_url']?.toString() ?? jsonAttrs(question)['image']?.toString(),
        answerText = jsonStr(answer['answer_text']),
        scoreEarned = jsonDouble(answer['score_earned']),
        isCorrect = jsonBool(answer['is_correct']),
        feedback = jsonStr(answer['feedback']),
        needsReview = answer['needs_review'] == true,
        teacherComment = jsonStr(answer['admin_feedback']),
        reviewed = answer['reviewed_at'] != null,
        selectedIds = (answer['selected_answer_ids'] is List ? answer['selected_answer_ids'] as List : const [])
            .map((e) => e.toString())
            .toSet(),
        options = jsonList(jsonAttrs(question)['answers']).map(StaffOption.new).toList();

  final String id;
  final String questionText;
  final String questionType;
  final double? questionScore;
  final bool? autoCorrect;
  final String? imageUrl;
  final String answerText;
  final double? scoreEarned;
  final bool? isCorrect;
  final String feedback;
  final bool needsReview;
  final String teacherComment;
  final bool reviewed;
  final Set<String> selectedIds;
  final List<StaffOption> options;

  /// A written answer the teacher still has to grade (as the website shows it).
  bool get awaitingGrading => needsReview || (autoCorrect == false && isCorrect == null && !reviewed);
  bool get isWritten => questionType == 'short_answer' || questionType == 'essay';

  /// What the student chose: the picked options' text, else the typed answer.
  String get chosenText {
    final picked = options.where((o) => selectedIds.contains(o.id)).map((o) => o.text).toList();
    return picked.isNotEmpty ? picked.join('، ') : answerText;
  }

  String get correctText => options.where((o) => o.isCorrect).map((o) => o.text).join('، ');
}

class StaffAttemptResult {
  StaffAttemptResult(Map<String, dynamic> body) : this._(jsonMap(body['data']));

  StaffAttemptResult._(Map<String, dynamic> d)
      : quizTitle = jsonStr(jsonMap(d['quiz'])['title']),
        totalMarks = jsonDouble(jsonMap(d['quiz'])['total_marks']),
        passingMarks = jsonDouble(jsonMap(d['quiz'])['passing_marks']),
        earned = jsonDouble(jsonMap(d['attempt'])['earned_marks']),
        percentage = jsonDouble(jsonMap(d['attempt'])['percentage']),
        passed = jsonBool(jsonMap(d['attempt'])['passed']),
        finishedAt = jsonDate(jsonMap(d['attempt'])['finished_at']),
        minutes = jsonInt(jsonMap(d['attempt'])['time_taken']),
        answers = _answers(d);

  static List<StaffAnswer> _answers(Map<String, dynamic> d) {
    final questions = <String, Map<String, dynamic>>{
      for (final q in jsonList(jsonMap(d['quiz'])['questions'])) jsonId(q): q,
    };
    final list = d['answers'] is List ? d['answers'] as List : jsonList(d['answers']);
    return list.whereType<Map>().map((e) {
      final a = Map<String, dynamic>.from(e);
      return StaffAnswer(a, questions[jsonStr(a['quiz_question_id'])]);
    }).toList();
  }

  final String quizTitle;
  final double? totalMarks;
  final double? passingMarks;
  final double? earned;
  final double? percentage;
  final bool? passed;
  final DateTime? finishedAt;
  final int? minutes;
  final List<StaffAnswer> answers;

  int get awaitingCount => answers.where((a) => a.awaitingGrading).length;
}
