import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/services/screen_protection_service.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/presentation/screens/login_screen.dart';
import '../codes/staff_codes_screen.dart';
import '../content/staff_subjects_screen.dart';
import '../discussions/staff_discussions_screen.dart';
import '../domain/staff_access.dart';
import '../exams/staff_exams_screen.dart';
import '../notifications/staff_send_notification_screen.dart';
import '../overview/staff_overview_screen.dart';
import '../students/staff_device_requests_screen.dart';
import '../students/staff_students_screen.dart';
import '../students/staff_subscription_requests_screen.dart';
import '../support/staff_support_screen.dart';
import 'staff_home_screen.dart';

/// Home of a teacher, the owner, a supervisor or support staff in the app:
/// one tile per part of the platform they may manage, like the website's
/// side menu. What shows follows the account's permissions; the server
/// checks each call again.
class StaffHubScreen extends StatefulWidget {
  const StaffHubScreen({super.key});

  @override
  State<StaffHubScreen> createState() => _StaffHubScreenState();
}

class _Tile {
  const _Tile(this.icon, this.label, this.color, this.open);
  final IconData icon;
  final String label;
  final Color color;
  final Widget Function(StaffAccess access) open;
}

class _StaffHubScreenState extends State<StaffHubScreen> {
  final _auth = AuthRepository();
  StaffAccess? _access;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Staff share their screen in sessions: the students' screen protection is off for them.
    ScreenProtectionService().setStaffMode(true);
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    final me = await _auth.getProfile();
    if (!mounted) return;
    final data = me['data'];
    final attrs = data is Map && data['attributes'] is Map ? Map<String, dynamic>.from(data['attributes'] as Map) : null;
    if (me['success'] != true || attrs == null) {
      if (me['statusCode'] == 401) return _goToLogin();
      setState(() => _error = me['message']?.toString() ?? 'errors.request_failed'.tr());
      return;
    }
    setState(() => _access = StaffAccess.fromAttributes(attrs));
  }

  void _goToLogin() {
    Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const LoginScreen()), (_) => false);
  }

  Future<void> _logout() async {
    await _auth.logout();
    await ScreenProtectionService().setStaffMode(false);
    if (mounted) _goToLogin();
  }

  List<_Tile> _tiles(StaffAccess a) => [
        if (a.can('dashboard.view'))
          _Tile(Icons.insights_outlined, 'staff.hub_overview'.tr(), const Color(0xFF0EA5E9), (a) => StaffOverviewScreen(access: a)),
        if (a.canViewLive)
          _Tile(Icons.videocam_outlined, 'staff.hub_live'.tr(), const Color(0xFFDC2626), (a) => StaffHomeScreen(access: a)),
        if (a.can('structure.view'))
          _Tile(Icons.menu_book_outlined, 'staff.hub_subjects'.tr(), const Color(0xFF2563EB), (a) => StaffSubjectsScreen(access: a)),
        if (a.can('exams.view'))
          _Tile(Icons.quiz_outlined, 'staff.hub_exams'.tr(), const Color(0xFF7C3AED), (a) => StaffExamsScreen(access: a)),
        if (a.can('students.view'))
          _Tile(Icons.people_outline, 'staff.hub_students'.tr(), const Color(0xFF16A34A), (a) => StaffStudentsScreen(access: a)),
        if (a.can('devices.view'))
          _Tile(Icons.phonelink_setup_outlined, 'staff.hub_devices'.tr(), const Color(0xFF0D9488), (a) => StaffDeviceRequestsScreen(access: a)),
        if (a.can('codes.view'))
          _Tile(Icons.confirmation_number_outlined, 'staff.hub_codes'.tr(), const Color(0xFFF59E0B), (a) => StaffCodesScreen(access: a)),
        if (a.can('subscriptions.view'))
          _Tile(Icons.assignment_turned_in_outlined, 'staff.hub_subscriptions'.tr(), const Color(0xFFDB2777), (a) => StaffSubscriptionRequestsScreen(access: a)),
        if (a.can('discussions.view'))
          _Tile(Icons.forum_outlined, 'staff.hub_discussions'.tr(), const Color(0xFF4F46E5), (a) => StaffDiscussionsScreen(access: a)),
        if (a.can('notifications.send'))
          _Tile(Icons.notifications_active_outlined, 'staff.hub_notifications'.tr(), const Color(0xFFEA580C), (a) => StaffSendNotificationScreen(access: a)),
        if (a.can('support.view'))
          _Tile(Icons.support_agent_outlined, 'staff.hub_support'.tr(), const Color(0xFF64748B), (a) => StaffSupportScreen(access: a)),
      ];

  @override
  Widget build(BuildContext context) {
    final access = _access;
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('staff.hub_title'.tr(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          if (access != null && access.name.isNotEmpty)
            Text(access.name, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
        ]),
        actions: [IconButton(tooltip: 'profile.logout'.tr(), icon: const Icon(Icons.logout), onPressed: _logout)],
      ),
      body: _error != null
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.cloud_off, size: 48, color: Color(0xFF94A3B8)),
                Padding(padding: const EdgeInsets.all(16), child: Text(_error!, textAlign: TextAlign.center)),
                FilledButton(onPressed: _load, child: Text('common.retry'.tr())),
              ]),
            )
          : access == null
              ? const Center(child: CircularProgressIndicator())
              : _grid(access),
    );
  }

  Widget _grid(StaffAccess access) {
    final tiles = _tiles(access);
    if (tiles.isEmpty) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('staff.hub_nothing'.tr(), textAlign: TextAlign.center)));
    }
    return LayoutBuilder(builder: (context, box) {
      // 2 on phones, 3 on small tablets, 4 on iPads and big tablets.
      final columns = box.maxWidth >= 1000 ? 4 : (box.maxWidth >= 600 ? 3 : 2);
      return GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, mainAxisExtent: 130, crossAxisSpacing: 12, mainAxisSpacing: 12),
        itemCount: tiles.length,
        itemBuilder: (_, i) {
          final t = tiles[i];
          return Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => t.open(access))),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E8F0))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: t.color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                    child: Icon(t.icon, color: t.color),
                  ),
                  Text(t.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                ]),
              ),
            ),
          );
        },
      );
    });
  }
}
