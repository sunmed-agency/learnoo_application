import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/auth/domain/splash_router.dart';
import 'package:learnoo/features/staff/domain/staff_access.dart';

void main() {
  group('StaffAccess', () {
    test('staff roles are the teacher, supervisor, support and owner', () {
      for (final role in ['Instructor', 'Admin', 'Support', 'Super Admin']) {
        expect(StaffAccess.isStaffRole(role), isTrue, reason: role);
      }
      for (final role in ['Student', 'Parent', '', null]) {
        expect(StaffAccess.isStaffRole(role), isFalse, reason: '$role');
      }
    });

    test('the owner and a teacher run and schedule sessions; only the owner deletes', () {
      const owner = StaffAccess(role: 'Super Admin');
      const teacher = StaffAccess(role: 'Instructor');
      expect(owner.canViewLive && owner.canCreateLive && owner.canRunLive && owner.canDeleteLive, isTrue);
      expect(teacher.canViewLive && teacher.canCreateLive && teacher.canRunLive, isTrue);
      expect(teacher.canDeleteLive, isFalse);
    });

    test('a supervisor gets what their permissions say', () {
      final viewer = StaffAccess.fromAttributes({'role': 'Admin', 'permissions': ['live.view']});
      expect(viewer.canViewLive, isTrue);
      expect(viewer.canRunLive || viewer.canCreateLive || viewer.canDeleteLive, isFalse);

      final runner = StaffAccess.fromAttributes({'role': 'Admin', 'permissions': ['live.view', 'live.edit', 'live.delete']});
      expect(runner.canRunLive && runner.canEditLive && runner.canDeleteLive, isTrue);
      expect(runner.canCreateLive, isFalse);

      final none = StaffAccess.fromAttributes({'role': 'Admin', 'permissions': <String>[]});
      expect(none.canViewLive, isFalse);
    });

    test('support staff do not see live sessions', () {
      expect(const StaffAccess(role: 'Support').canViewLive, isFalse);
    });
  });

  test('can() follows the role: owner all, teacher not the owner\'s parts, support only support', () {
    const owner = StaffAccess(role: 'Super Admin');
    const teacher = StaffAccess(role: 'Instructor');
    const support = StaffAccess(role: 'Support');
    expect(owner.can('devices.approve') && owner.can('codes.create'), isTrue);
    expect(teacher.can('students.view') && teacher.can('exams.grade') && teacher.can('content.edit'), isTrue);
    expect(teacher.can('devices.view') || teacher.can('codes.view') || teacher.can('subscriptions.view') || teacher.can('content.approve'), isFalse);
    expect(support.can('support.reply') && support.can('notifications.send'), isTrue);
    expect(support.can('students.view') || support.can('live.view'), isFalse);
    final supervisor = StaffAccess.fromAttributes({'role': 'Admin', 'permissions': ['codes.view', 'codes.create']});
    expect(supervisor.can('codes.create'), isTrue);
    expect(supervisor.can('students.view'), isFalse);
    expect(supervisor.canAny('codes') && !supervisor.canAny('students'), isTrue);
  });

  test('the splash sends a teacher or the owner to the staff home', () async {
    for (final role in ['Instructor', 'Super Admin', 'Admin']) {
      final router = SplashRouter(
        readToken: () async => 'token',
        hasConnection: () async => true,
        fetchProfile: () async => {
          'success': true,
          'data': {'attributes': {'role': role}},
        },
        clearToken: () async {},
      );
      expect(await router.resolve(), SplashDestination.staffHome, reason: role);
    }
  });
}
