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

  /// Support staff only handle support tickets and send notifications.
  static const _supportKeys = {'support.view', 'support.reply', 'support.update', 'notifications.send'};

  /// Keys only the owner (or a supervisor given them) has; a teacher works
  /// on their own subjects and students, never on these (the server refuses
  /// a teacher there too: OwnerOperationsController, SubscriptionRequestController,
  /// and the website's teacher menu has none of them).
  static const _ownerOnly = {
    'finance.view',
    'subscriptions.view', 'subscriptions.update', 'subscriptions.delete',
    'devices.view', 'devices.approve', 'devices.cancel', 'devices.reset',
    'codes.view', 'codes.create', 'codes.edit', 'codes.delete',
    'content.approve',
    'instructors.view', 'instructors.create', 'instructors.edit', 'instructors.delete',
    'settings.general', 'students.delete', 'students.archive',
  };

  /// One permission key of the website's catalog (`app/Support/Permissions.php`).
  /// The owner has all; a teacher has all but the owner's; support has the
  /// support ones; a supervisor has the keys given to them.
  bool can(String key) {
    if (!isStaff) return false;
    if (isOwner) return true;
    if (_role == 'support') return _supportKeys.contains(key);
    if (isInstructor) return !_ownerOnly.contains(key);
    return permissions?.contains(key) ?? false;
  }

  /// Any key of a section (e.g. 'students').
  bool canAny(String section) {
    if (isOwner || isInstructor) return can('$section.view');
    if (_role == 'support') return _supportKeys.any((k) => k.startsWith('$section.'));
    return permissions?.any((k) => k.startsWith('$section.')) ?? false;
  }

  /// Deleting a session: the owner, or a supervisor given "delete".
  bool get canDeleteLive => isOwner || (isSupervisor && (permissions?.contains('live.delete') ?? false));
}
