import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/staff/content/data/staff_content_models.dart';
import 'package:learnoo/features/staff/exams/data/staff_exams_models.dart';

void main() {
  group('StaffCourse', () {
    test('reads a light list row', () {
      final c = StaffCourse({
        'id': '7',
        'type': 'courses',
        'attributes': {
          'title': 'Anatomy',
          'status': 0,
          'approval': 2,
          'reason': 'Missing files',
          'category_id': 3,
          'price': '150.00',
          'stats': {'lectures': 4, 'chapters': 12, 'students': 30},
          'instructor': {
            'id': 'u1',
            'attributes': {'first_name': 'Sara', 'last_name': 'Ali'},
          },
        },
      });
      expect(c.id, '7');
      expect(c.isPublished, isFalse);
      expect(c.isDeclined, isTrue);
      expect(c.reason, 'Missing files');
      expect(c.categoryId, 3);
      expect(c.price, 150);
      expect(c.lecturesCount, 4);
      expect(c.chaptersCount, 12);
      expect(c.studentsCount, 30);
      expect(c.instructorName, 'Sara Ali');
      expect(c.matches('sara'), isTrue);
      expect(c.matches('physics'), isFalse);
    });

    test('reads lectures and lessons of GET /v1/course/{id}, sorted by order', () {
      final c = StaffCourse({
        'data': null,
        'id': 1,
        'attributes': {
          'title': 'Physio',
          'status': '1',
          'approval': 1,
          'lectures': [
            {'id': 20, 'attributes': {'title': 'Second', 'order': 2, 'course_id': 1, 'chapters': []}},
            {
              'id': 10,
              'attributes': {
                'title': 'First',
                'order': 1,
                'course_id': 1,
                'chapters': [
                  {'id': 100, 'attributes': {'title': 'Intro', 'type': 'chapter', 'lecture_id': 10, 'video_status': 'processing', 'conversion_progress': 40}},
                  {'id': 101, 'attributes': {'title': 'Sheet', 'type': 'chapter', 'attachments': [{'id': 1, 'attributes': {'name': 'a.pdf'}}]}},
                  {'id': 102, 'attributes': {'title': 'Live', 'type': 'live'}},
                  {'id': 103, 'attributes': {'title': 'Tip', 'type': 'note'}},
                ],
              },
            },
          ],
        },
      });
      expect(c.isPublished, isTrue);
      expect(c.isApproved, isTrue);
      final lectures = c.lectures;
      expect(lectures.map((l) => l.title), ['First', 'Second']);
      final ch = lectures.first.chapters;
      expect(ch.map((x) => x.kind), [StaffLessonKind.video, StaffLessonKind.pdf, StaffLessonKind.live, StaffLessonKind.note]);
      expect(ch.first.conversionProgress, 40);
      expect(ch.first.lectureId, '10');
      expect(ch[1].attachmentNames, ['a.pdf']);
    });

    test('reads a viewers page', () {
      final p = StaffViewersPage({
        'current_page': 1,
        'last_page': 3,
        'total': 61,
        'max_views': 5,
        'data': [
          {
            'id': 9,
            'user': {'id': 'u', 'first_name': 'Omar', 'last_name': 'H', 'phone': '010', 'student_code': 'S1'},
            'count': 2,
            'extra_views': 1,
            'max_views': 6,
            'remaining_views': 4,
            'updated_at': '2026-12-01T10:00:00+02:00',
          },
        ],
      });
      expect(p.hasMore, isTrue);
      expect(p.maxViews, 5);
      final v = p.rows.single;
      expect(v.name, 'Omar H');
      expect(v.phone, '010');
      expect(v.code, 'S1');
      expect(v.count, 2);
      expect(v.maxViews, 6);
      expect(v.remaining, 4);
      expect(v.lastAt, isNotNull);
    });
  });

  group('exams', () {
    test('reads an exam row and its subjects', () {
      final e = StaffExam({
        'id': '5',
        'attributes': {
          'title': 'Midterm',
          'status': 'draft',
          'type': 'Exam',
          'duration': 60,
          'total_marks': 20,
          'passing_marks': 50,
          'courses_ids': [1, 2],
          'owning_course_ids': [3],
          'course_id': null,
          'course_title': 'Anatomy',
          'questions': [{'id': 1}, {'id': 2}],
        },
      });
      expect(e.isActive, isFalse);
      expect(e.courseIds, {'1', '2', '3'});
      expect(e.questionsCount, 2);
      expect(e.withStatus('active').isActive, isTrue);
      expect(e.withStatus('active').title, 'Midterm');
    });

    test('reads attempts with paging meta', () {
      final p = StaffAttemptsPage({
        'data': [
          {
            'id': '11',
            'attributes': {
              'score': 15,
              'total_score': 20,
              'finished_at': '2026-12-02T09:00:00Z',
              'user': {'id': 'u', 'attributes': {'full_name': 'Mona Adel', 'phone': '011'}},
            },
          },
        ],
        'meta': {'current_page': 1, 'last_page': 1, 'total': 1},
      }, requestedPage: 1);
      expect(p.hasMore, isFalse);
      final a = p.rows.single;
      expect(a.userName, 'Mona Adel');
      expect(a.userPhone, '011');
      expect(a.finished, isTrue);
      expect(a.percentage, 75);
    });

    test('reads a result with chosen options and a written answer awaiting grading', () {
      final r = StaffAttemptResult({
        'data': {
          'quiz': {
            'id': 5,
            'title': 'Midterm',
            'total_marks': 10,
            'passing_marks': 50,
            'questions': [
              {
                'id': '1',
                'attributes': {
                  'text': '2+2?',
                  'type': 'mcq',
                  'score': 5,
                  'auto_correct': true,
                  'answers': [
                    {'id': '7', 'attributes': {'text': '3', 'is_correct': false}},
                    {'id': '8', 'attributes': {'text': '4', 'is_correct': true}},
                  ],
                },
              },
              {'id': '2', 'attributes': {'text': 'Explain', 'type': 'short_answer', 'score': 5, 'auto_correct': false, 'answers': []}},
            ],
          },
          'answers': [
            {'id': 1, 'quiz_question_id': 1, 'answer_text': null, 'score_earned': 5, 'is_correct': 1, 'selected_answer_ids': [8]},
            {
              'id': 2,
              'quiz_question_id': 2,
              'answer_text': 'Because',
              'score_earned': 0,
              'is_correct': null,
              'quiz_question': {'id': 2, 'text': 'Explain', 'type': 'short_answer', 'score': 5, 'auto_correct': false},
            },
          ],
          'attempt': {'id': 11, 'earned_marks': 5, 'percentage': 50, 'passed': true, 'time_taken': 12, 'finished_at': '2026-12-02T09:00:00Z'},
        },
      });
      expect(r.quizTitle, 'Midterm');
      expect(r.earned, 5);
      expect(r.passed, isTrue);
      expect(r.minutes, 12);
      expect(r.answers.length, 2);
      final mcq = r.answers.first;
      expect(mcq.chosenText, '4');
      expect(mcq.correctText, '4');
      expect(mcq.isCorrect, isTrue);
      expect(mcq.awaitingGrading, isFalse);
      final written = r.answers.last;
      expect(written.isWritten, isTrue);
      expect(written.awaitingGrading, isTrue);
      expect(written.chosenText, 'Because');
      expect(r.awaitingCount, 1);
    });
  });
}
