import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/exams/models/quiz_models.dart';
import 'package:learnoo/features/staff/exams/data/staff_exams_models.dart';
import 'package:learnoo/features/support/data/issue_replies_repository.dart';

void main() {
  test('ticket replies are read from the server rows', () {
    final rows = IssueRepliesRepository.parse({
      'data': [
        {'id': 1, 'from_staff': true, 'mine': false, 'name': 'منى', 'body': 'جرّب تحدّث التطبيق', 'created_at': '2026-12-14T10:00:00Z'},
        {'id': 2, 'from_staff': false, 'mine': true, 'name': 'أحمد', 'body': 'اشتغل', 'created_at': null},
      ],
    });
    expect(rows, hasLength(2));
    expect(rows.first.fromStaff && !rows.first.mine, isTrue);
    expect(rows.last.mine, isTrue);
    expect(rows.last.createdAt, isNull);
  });

  test('a written answer waiting for the teacher has no verdict for the student; a marked one shows the comment', () {
    final waiting = QuizAnswerReview.fromJson({'quiz_question_id': 5, 'answer_text': 'x', 'is_correct': false, 'needs_review': true})!;
    expect(waiting.isCorrect, isNull);
    final marked = QuizAnswerReview.fromJson({
      'quiz_question_id': 5,
      'answer_text': 'x',
      'is_correct': false,
      'needs_review': false,
      'score_earned': 3.5,
      'feedback': null,
      'admin_feedback': 'ناقص مثال',
      'reviewed_at': '2026-12-14T10:00:00Z',
    })!;
    expect(marked.isCorrect, isFalse);
    expect(marked.feedback, 'ناقص مثال');
    expect(marked.scoreEarned, 3.5);
  });

  test('staff see which written answers wait for grading', () {
    final waiting = StaffAnswer({
      'id': 9,
      'answer_text': 'x',
      'is_correct': false,
      'needs_review': true,
      'quiz_question': {'type': 'short_answer', 'score': 5, 'auto_correct': false},
    }, null);
    expect(waiting.awaitingGrading && waiting.isWritten, isTrue);
    final marked = StaffAnswer({
      'id': 9,
      'answer_text': 'x',
      'is_correct': false,
      'needs_review': false,
      'reviewed_at': '2026-12-14',
      'admin_feedback': 'تمام',
      'quiz_question': {'type': 'short_answer', 'score': 5, 'auto_correct': false},
    }, null);
    expect(marked.awaitingGrading, isFalse);
    expect(marked.reviewed && marked.teacherComment == 'تمام', isTrue);
    expect(StaffAttempt({'id': 1, 'attributes': {'pending_review_count': 2}}).pendingReview, 2);
  });
}
