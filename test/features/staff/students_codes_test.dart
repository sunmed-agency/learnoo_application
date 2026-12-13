import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/staff/codes/data/staff_codes_repository.dart';
import 'package:learnoo/features/staff/students/data/staff_students_models.dart';

void main() {
  group('StaffStudent', () {
    test('reads a JSON:API student with nested resources', () {
      final s = StaffStudent({
        'id': '42',
        'type': 'users',
        'attributes': {
          'first_name': 'Mona',
          'last_name': 'Ali',
          'full_name': 'Mona Ali',
          'student_code': 'S-100',
          'phone': '01012345678',
          'status': 2,
          'university': {'data': {'id': '1', 'attributes': {'name': 'Cairo'}}},
          'centers': [
            {'id': '3', 'attributes': {'name': 'Center A'}},
          ],
          'enrolled_courses': [
            {'id': '7', 'attributes': {'title': 'Anatomy'}},
            {'id': 8, 'title': 'Physiology'},
          ],
          'created_at': '2026-11-01T10:00:00+02:00',
        },
      });
      expect(s.id, '42');
      expect(s.name, 'Mona Ali');
      expect(s.code, 'S-100');
      expect(s.status, 2);
      expect(s.active, isFalse);
      expect(s.university, 'Cairo');
      expect(s.faculty, isNull);
      expect(s.centers, ['Center A']);
      expect(s.courses.map((c) => '${c.id}:${c.title}'), ['7:Anatomy', '8:Physiology']);
      expect(s.createdAt, isNotNull);
    });

    test('page knows when there is more (simple and full pagination)', () {
      final simple = StaffStudentPage.fromBody({
        'data': [
          {'id': '1', 'attributes': {'first_name': 'A'}},
        ],
        'links': {'next': 'https://x/v1/student?page=2'},
      });
      expect(simple.rows.single.name, 'A');
      expect(simple.hasMore, isTrue);
      final last = StaffStudentPage.fromBody({'data': [], 'meta': {'current_page': 3, 'last_page': 3}});
      expect(last.hasMore, isFalse);
    });
  });

  test('notes, devices and views', () {
    final note = StaffStudentNote({
      'id': 5,
      'body': 'Called the parent',
      'created_at': '2026-12-01T09:00:00Z',
      'author': {'id': '9', 'name': 'Dr. Sara', 'role': 'instructor'},
      'can_delete': true,
    });
    expect(note.id, '5');
    expect(note.authorName, 'Dr. Sara');
    expect(note.authorRole, 'instructor');
    expect(note.canDelete, isTrue);

    final devices = StaffStudentDevices({
      'bound_device': {'device': 'iPhone', 'browser': 'App', 'identifier': 'abc', 'ip': '1.2.3.4', 'at': '2026-12-01T09:00:00Z'},
      'pending_device': null,
      'changes_used': 1,
      'changes_limit': 2,
      'changes_remaining': 1,
    });
    expect(devices.bound?.label, 'iPhone · App');
    expect(devices.pending, isNull);
    expect(devices.changesRemaining, 1);

    final views = StaffStudentViews({
      'total_views': 4,
      'chapters': [
        {'chapter': 'Lesson 1', 'course': 'Anatomy', 'count': 3, 'max_views': 3, 'remaining_views': 0},
        {'chapter': 'Lesson 2', 'count': 1, 'max_views': 0, 'remaining_views': null},
      ],
    });
    expect(views.totalViews, 4);
    expect(views.chapters.first.remaining, 0);
    expect(views.chapters.last.maxViews, 0);
    expect(views.chapters.last.remaining, isNull);
  });

  test('device transfer request', () {
    final t = StaffDeviceTransfer({
      'id': 12,
      'first_name': 'Omar',
      'last_name': 'Hassan',
      'phone': '01100000000',
      'current_device': {'device': 'Android', 'browser': 'App'},
      'requested_device': null,
      'remaining_device_transfers': 0,
    });
    expect(t.id, '12');
    expect(t.name, 'Omar Hassan');
    expect(t.current?.device, 'Android');
    expect(t.requested, isNull);
    expect(t.remaining, 0);
  });

  test('subscription requests page with counts and WhatsApp link', () {
    final page = StaffSubscriptionPage.fromBody({
      'data': [
        {'id': 3, 'name': 'Dr. Ahmed', 'phone': '01012345678', 'status': 'contacted', 'plan_name': 'Pro', 'plan_price': 1500, 'created_at': '2026-12-01 10:00:00'},
      ],
      'current_page': 1,
      'last_page': 2,
      'counts': {'new': 2, 'contacted': 1, 'subscribed': 0, 'rejected': 0},
    });
    expect(page.hasMore, isTrue);
    expect(page.total, 3);
    final r = page.rows.single;
    expect(r.id, '3');
    expect(r.status, 'contacted');
    expect(r.planPrice, 1500);
    expect(r.createdAt, isNotNull);
    expect(r.whatsapp, 'https://wa.me/201012345678');
  });

  group('codes', () {
    test('parses a code row and the page', () {
      final page = StaffCodesRepository.parsePage({
        'data': [
          {
            'id': '77',
            'type': 'codes',
            'attributes': {
              'code': 'AB12CD34',
              'codeable_id': 7,
              'codeable_type': r'App\Models\Course',
              'is_used': true,
              'used_by': {'first_name': 'Mona', 'last_name': 'Ali'},
              'created_at': '2026-12-01T10:00:00+02:00',
            },
          },
        ],
        'meta': {'current_page': 1, 'last_page': 1},
      });
      expect(page.hasMore, isFalse);
      final c = page.rows.single;
      expect(c.id, '77');
      expect(c.code, 'AB12CD34');
      expect(c.isCourse, isTrue);
      expect(c.codeableId, '7');
      expect(c.isUsed, isTrue);
      expect(c.usedBy, 'Mona Ali');
    });

    test('generates unique 8-character codes, at most 100', () {
      final codes = StaffCodesRepository.generate(50);
      expect(codes.length, 50);
      expect(codes.toSet().length, 50);
      expect(codes.every((c) => RegExp(r'^[A-Z0-9]{8}$').hasMatch(c)), isTrue);
      expect(StaffCodesRepository.generate(500).length, 100);
    });
  });
}
