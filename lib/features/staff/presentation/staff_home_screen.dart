import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/services/screen_protection_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/presentation/screens/login_screen.dart';
import '../../course_content/data/models/live_room.dart';
import '../../course_content/presentation/screens/live_stream_screen.dart';
import '../data/staff_live_repository.dart';
import '../domain/staff_access.dart';
import 'staff_live_form_screen.dart';

/// Home of a teacher, the owner or a supervisor in the app: their live
/// sessions, with join (as the teacher), edit and delete, and a button for a
/// new one. What shows follows the account's permissions; the server checks
/// each call again.
class StaffHomeScreen extends StatefulWidget {
  const StaffHomeScreen({super.key, this.access});

  /// Given when opened from the staff hub (no sign-in check, no log out here).
  final StaffAccess? access;

  @override
  State<StaffHomeScreen> createState() => _StaffHomeScreenState();
}

class _StaffHomeScreenState extends State<StaffHomeScreen> {
  final _auth = AuthRepository();
  final _repo = StaffLiveRepository();
  StaffAccess? _access;
  List<StaffLiveRoom>? _rooms;
  String? _error;

  @override
  void initState() {
    super.initState();
    _access = widget.access;
    // Staff share their screen in sessions: the students' screen protection is off for them.
    ScreenProtectionService().setStaffMode(true);
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    if (_access == null) {
      final me = await _auth.getProfile();
      if (!mounted) return;
      final data = me['data'];
      final attrs = data is Map && data['attributes'] is Map ? Map<String, dynamic>.from(data['attributes'] as Map) : null;
      if (me['success'] != true || attrs == null) {
        if (me['statusCode'] == 401) return _goToLogin();
        setState(() => _error = me['message']?.toString() ?? 'errors.request_failed'.tr());
        return;
      }
      _access = StaffAccess.fromAttributes(attrs);
    }
    if (!(_access?.canViewLive ?? false)) {
      setState(() => _rooms = const []);
      return;
    }
    try {
      final rooms = await _repo.list();
      if (mounted) setState(() => _rooms = rooms);
    } catch (e) {
      if (mounted) setState(() => _error = StaffLiveRepository.messageOf(e));
    }
  }

  void _goToLogin() {
    Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const LoginScreen()), (_) => false);
  }

  Future<void> _logout() async {
    await _auth.logout();
    await ScreenProtectionService().setStaffMode(false);
    if (mounted) _goToLogin();
  }

  Future<void> _openForm([StaffLiveRoom? room]) async {
    final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => StaffLiveFormScreen(room: room)));
    if (saved == true) _load();
  }

  Future<void> _join(StaffLiveRoom room) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => LiveStreamScreen(liveRoom: LiveRoom.fromJson(room.raw))),
    );
    _load();
  }

  Future<void> _delete(StaffLiveRoom room) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('staff.delete_title'.tr()),
        content: Text('staff.delete_confirm'.tr(namedArgs: {'title': room.title})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text('common.cancel'.tr())),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('staff.delete'.tr(), style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.delete(room.id);
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(StaffLiveRepository.messageOf(e))));
    }
  }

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
          Text('staff.home_title'.tr(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          if (access != null && access.name.isNotEmpty)
            Text(access.name, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
        ]),
        actions: [
          if (widget.access == null)
            IconButton(tooltip: 'profile.logout'.tr(), icon: const Icon(Icons.logout), onPressed: _logout),
        ],
      ),
      floatingActionButton: (access?.canCreateLive ?? false)
          ? FloatingActionButton.extended(
              backgroundColor: AppColors.primaryBlue,
              foregroundColor: Colors.white,
              onPressed: () => _openForm(),
              icon: const Icon(Icons.add),
              label: Text('staff.new_session'.tr()),
            )
          : null,
      body: RefreshIndicator(onRefresh: _load, child: _body()),
    );
  }

  Widget _body() {
    if (_error != null) {
      return ListView(children: [
        const SizedBox(height: 120),
        const Icon(Icons.cloud_off, size: 48, color: Color(0xFF94A3B8)),
        const SizedBox(height: 12),
        Padding(padding: const EdgeInsets.all(16), child: Text(_error!, textAlign: TextAlign.center)),
        Center(child: FilledButton(onPressed: _load, child: Text('common.retry'.tr()))),
      ]);
    }
    final rooms = _rooms;
    if (rooms == null) return const Center(child: CircularProgressIndicator());
    if (!(_access?.canViewLive ?? false)) {
      return ListView(children: [
        const SizedBox(height: 120),
        Padding(padding: const EdgeInsets.all(24), child: Text('staff.no_live_permission'.tr(), textAlign: TextAlign.center)),
      ]);
    }
    if (rooms.isEmpty) {
      return ListView(children: [
        const SizedBox(height: 120),
        const Icon(Icons.videocam_outlined, size: 56, color: Color(0xFF94A3B8)),
        const SizedBox(height: 12),
        Text('staff.no_sessions'.tr(), textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF475569))),
      ]);
    }
    return LayoutBuilder(builder: (context, box) {
      // Two columns on tablets and iPads.
      final columns = box.maxWidth >= 720 ? 2 : 1;
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, mainAxisExtent: 190, crossAxisSpacing: 12, mainAxisSpacing: 12),
        itemCount: rooms.length,
        itemBuilder: (_, i) => _card(rooms[i]),
      );
    });
  }

  Widget _card(StaffLiveRoom room) {
    final access = _access!;
    final fmt = DateFormat('EEE d MMM • h:mm a', context.locale.languageCode);
    final start = room.startedAt?.toLocal();
    final (String label, Color color) = room.live
        ? ('staff.state_live'.tr(), const Color(0xFFDC2626))
        : room.finished
            ? ('staff.state_ended'.tr(), const Color(0xFF64748B))
            : room.isDraft
                ? ('staff.state_draft'.tr(), const Color(0xFFB45309))
                : ('staff.state_scheduled'.tr(), const Color(0xFF2563EB));
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: room.live ? const Color(0xFFFCA5A5) : const Color(0xFFE2E8F0)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
            child: Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold)),
          ),
          const Spacer(),
          if (access.canEditLive || access.canDeleteLive)
            PopupMenuButton<String>(
              onSelected: (v) => v == 'edit' ? _openForm(room) : _delete(room),
              itemBuilder: (_) => [
                if (access.canEditLive) PopupMenuItem(value: 'edit', child: Text('staff.edit'.tr())),
                if (access.canDeleteLive) PopupMenuItem(value: 'delete', child: Text('staff.delete'.tr(), style: const TextStyle(color: Colors.red))),
              ],
            ),
        ]),
        Text(room.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        if (room.courseTitles.isNotEmpty)
          Text(room.courseTitles, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
        if (start != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              const Icon(Icons.schedule, size: 14, color: Color(0xFF64748B)),
              const SizedBox(width: 4),
              Text(fmt.format(start), style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
            ]),
          ),
        const Spacer(),
        if (access.canRunLive && !room.finished)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: room.live ? const Color(0xFFDC2626) : AppColors.primaryBlue),
              onPressed: () => _join(room),
              icon: const Icon(Icons.videocam, size: 18),
              label: Text(room.live ? 'staff.rejoin'.tr() : 'staff.join_as_teacher'.tr()),
            ),
          ),
      ]),
    );
  }
}
