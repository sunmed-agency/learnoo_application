/// Who is signed in, for the staff side of the app (teacher, supervisor,
/// owner). `/v1/auth/me` reports the role as a display name
/// (`UserRole::getOne`: Student, Instructor, Admin, Parent, Support,
/// Super Admin) and, for a supervisor, the list of permission keys.
///
/// The server checks every request on its own; this only decides what the
/// app shows, the same way the website hides what a supervisor may not do.
class StaffAccess {
  const StaffAccess({required this.role, this.permissions, this.name = ''});

  /// From the `attributes` of `/v1/auth/me` or the login response.
  factory StaffAccess.fromAttributes(Map<String, dynamic>? attributes) {
    final attrs = attributes ?? const {};
    final raw = attrs['permissions'];
    final name = [attrs['first_name'], attrs['last_name']]
        .where((p) => p != null && p.toString().trim().isNotEmpty)
        .join(' ');
    return StaffAccess(
      role: (attrs['role'] ?? '').toString(),
      permissions: raw is List ? raw.map((e) => e.toString()).toSet() : null,
      name: name.isNotEmpty ? name : (attrs['full_name'] ?? attrs['email'] ?? '').toString(),
    );
  }

  final String role;

  /// A supervisor's permission keys; `null` for everyone else.
  final Set<String>? permissions;
  final String name;

  String get _role => role.trim().toLowerCase().replaceAll(' ', '');

  static bool isStaffRole(String? role) {
    final r = (role ?? '').trim().toLowerCase().replaceAll(' ', '');
    return r == 'instructor' || r == 'admin' || r == 'support' || r == 'superadmin';
  }

  bool get isStaff => isStaffRole(role);
  bool get isOwner => _role == 'superadmin';
  bool get isInstructor => _role == 'instructor';
  bool get isSupervisor => _role == 'admin';

  bool _can(String key) => !isSupervisor || (permissions?.contains(key) ?? false);

  /// Sees the live sessions.
  bool get canViewLive => isStaff && _role != 'support' && _can('live.view');

  /// Schedules sessions, and runs them (join as the teacher, start, record,
  /// manage students). The server ties running a session to add / edit.
  bool get canCreateLive => canViewLive && _can('live.create');
  bool get canEditLive => canViewLive && _can('live.edit');
  bool get canRunLive => canCreateLive || canEditLive;

  /// Deleting a session: the owner, or a supervisor given "delete".
  bool get canDeleteLive => isOwner || (isSupervisor && (permissions?.contains('live.delete') ?? false));
}
