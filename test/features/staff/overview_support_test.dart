import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/staff/discussions/data/staff_discussions_repository.dart';
import 'package:learnoo/features/staff/notifications/data/staff_notify_repository.dart';
import 'package:learnoo/features/staff/overview/data/staff_overview_repository.dart';
import 'package:learnoo/features/staff/support/data/staff_support_repository.dart';

void main() {
  group('StaffOverview', () {
    test('owner overview keeps the keys the server sent, in order', () {
      final o = StaffOverview.fromOwner({
        'period': {'from': '2026-11-14', 'to': '2026-12-13'},
        'currency': 'EGP',
        'kpis': {
          'activations': {'value': 120, 'previous': 100, 'change': 20.0},
          'revenue': {'value': 5400.5, 'previous': 0, 'change': null},
          'average_exam_score': {'value': 71.3, 'previous': 70, 'change': 1.9},
          'unknown_kpi': {'value': 1},
        },
        'totals': {'subjects_active': 12, 'lessons': 300},
        'pending': {'support_issues': 4},
        'top': {
          'subjects': [{'id': 1, 'name': 'Anatomy', 'activations': 40}],
          'lessons': [],
          'exams': [{'id': 2, 'name': 'Quiz 1', 'attempts': 9, 'average': 66.5}],
        },
      });
      expect(o.stats.map((s) => s.key), ['revenue', 'activations', 'average_exam_score']);
      expect(o.stats.firstWhere((s) => s.key == 'revenue').money, isTrue);
      expect(o.stats.firstWhere((s) => s.key == 'activations').change, 20.0);
      expect(o.totals.map((s) => s.key), ['subjects_active', 'lessons']);
      expect(o.pending.single.value, 4);
      expect(o.top.keys, ['subjects', 'exams']);
      expect(o.top['exams']!.single.extra, '66.5%');
      expect(o.from, '2026-11-14');
    });

    test('teacher overview reads the instructor dashboard', () {
      final o = StaffOverview.fromInstructor(
        {
          'students': {'value': 50, 'growth': -10.0},
          'courses': {'value': 3},
          'monthly_revenue': {'value': 900, 'currency': 'EGP', 'growth': 5},
        },
        {'summary': {'pending_discussions': 2}},
        [{'student': 'Ali Hassan', 'course': 'Physiology', 'joined': '2 hours ago'}],
      );
      expect(o.stats.map((s) => s.key), ['students', 'subjects_active', 'monthly_revenue']);
      expect(o.stats.first.change, -10.0);
      expect(o.pending.single.key, 'pending_discussions');
      expect(o.top['enrollments']!.single.extra, 'Physiology • 2 hours ago');
    });
  });

  group('Notifications', () {
    test('options parse courses and departments', () {
      final o = NotifyOptions.fromJson({
        'courses': [
          {'id': 5, 'title': 'Anatomy', 'department_ids': [1], 'sendable': true},
          {'id': '6', 'title': 'Old', 'department_ids': [], 'sendable': false},
        ],
        'departments': [{'id': 1, 'name': 'Uni / Medicine / Year 1'}],
      });
      expect(o.courses.length, 2);
      expect(o.sendable.single.id, 5);
      expect(o.courses.last.id, 6);
      expect(o.departments.single.name, 'Uni / Medicine / Year 1');
    });

    test('pasted phones are split and match results parsed', () {
      expect(StaffNotifyRepository.splitPhones('01001234567\n01101234567, 01001234567 ; x'), ['01001234567', '01101234567']);
      final m = PhoneMatch.fromJson({
        'students': [{'id': 'u1', 'name': 'Mona', 'phone': '01001234567', 'code': 'S1'}],
        'inactive': [],
        'not_found': ['0122'],
        'checked': 2,
      });
      expect(m.students.single.id, 'u1');
      expect(m.notFound, ['0122']);
      expect(m.checked, 2);
    });
  });

  group('SupportIssue', () {
    test('parses a ticket and normalises status and priority', () {
      final list = StaffSupportRepository.parseList({
        'data': [
          {
            'id': 7,
            'category': 'Video',
            'type': 'Bug',
            'priority': null,
            'status': 'opened',
            'description': 'Video stops',
            'attachment': 'https://api.example/v1/issues/7/attachment?signature=x',
            'created_at': '2026-12-01T10:00:00.000000Z',
            'user': {'first_name': 'Sara', 'last_name': 'Adel', 'email': 's@example.com'},
          },
          {'id': 8, 'status': 'completed'},
        ],
      });
      final a = list.first;
      expect(a.id, '7');
      expect(a.status, 'new');
      expect(a.priority, 'medium');
      expect(a.isClosed, isFalse);
      expect(a.userName, 'Sara Adel');
      expect(a.attachment, isNotNull);
      expect(a.attachmentIsVideo, isFalse);
      expect(list.last.isClosed, isTrue);
      expect(a.withStatus('in processing').status, 'in processing');
    });
  });

  group('StaffDiscussion', () {
    test('parses a JSON:API question with its nested thread', () {
      final page = DiscussionPage.fromJson({
        'data': [
          {
            'id': '10',
            'type': 'discussions',
            'attributes': {
              'user': {'data': {'id': 's1', 'attributes': {'first_name': 'Omar', 'last_name': 'Ali', 'role': 'Student'}}},
              'chapter_id': 3,
              'chapter': {'data': {'id': '3', 'attributes': {'title': 'Lesson 1', 'course': {'title': 'Anatomy'}}}},
              'type': 'text',
              'content': 'Why?',
              'moment': 95,
              'parent_id': null,
              'image': 'discussions/a.png',
              'replies': [
                {
                  'id': '11',
                  'attributes': {
                    'user': {'data': {'attributes': {'first_name': 'Dr', 'last_name': 'Hany', 'role': 'Instructor'}}},
                    'parent_id': 10,
                    'type': 'text',
                    'content': 'Because.',
                    'replies': {'data': [{'id': '12', 'attributes': {'parent_id': 11, 'content': 'Thanks', 'user': {'data': {'attributes': {'role': 'Student'}}}}}]},
                  },
                },
              ],
            },
          },
        ],
        'meta': {'current_page': 1, 'last_page': 3},
      });
      expect(page.hasMore, isTrue);
      final d = page.items.single;
      expect(d.id, '10');
      expect(d.authorName, 'Omar Ali');
      expect(d.byStaff, isFalse);
      expect(d.chapterId, 3);
      expect(d.moment, 95);
      expect(d.lessonTitle, 'Lesson 1');
      expect(d.courseTitle, 'Anatomy');
      expect(d.imageUrl, endsWith('/storage/discussions/a.png'));
      expect(d.replies.single.byStaff, isTrue);
      expect(d.replies.single.parentId, '10');
      expect(d.threadCount, 2);
      expect(d.answered, isTrue);
    });
  });
}
