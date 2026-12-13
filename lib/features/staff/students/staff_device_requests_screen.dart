import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../domain/staff_access.dart';
import 'data/staff_students_models.dart';
import 'data/staff_students_repository.dart';
import 'staff_ui.dart';

/// Students asking to move their account to a new device: approve the new
/// device, refuse the request, or free the bound device. Like the website it
/// refreshes itself every 30 seconds.
class StaffDeviceRequestsScreen extends StatefulWidget {
  const StaffDeviceRequestsScreen({super.key, required this.access});

  final StaffAccess access;

  @override
  State<StaffDeviceRequestsScreen> createState() => _StaffDeviceRequestsScreenState();
}

class _StaffDeviceRequestsScreenState extends State<StaffDeviceRequestsScreen> {
  final _repo = StaffStudentsRepository();
  List<StaffDeviceTransfer>? _rows;
  String? _error;
  String? _busy;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_busy == null) _load(quiet: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() => _error = null);
    try {
      final rows = await _repo.deviceTransfers();
      if (mounted) {
        setState(() {
          _rows = rows;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && !quiet) setState(() => _error = StaffStudentsRepository.messageOf(e));
    }
  }

  Future<void> _act(StaffDeviceTransfer t, String action) async {
    final ok = await StaffUi.confirm(
      context,
      title: 'staff_devices.${action}_title'.tr(),
      message: 'staff_devices.${action}_confirm'.tr(),
      confirmLabel: 'staff_devices.$action'.tr(),
      danger: action != 'approve',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = t.id);
    try {
      await switch (action) {
        'approve' => _repo.approveDevice(t.id),
        'cancel' => _repo.cancelDevice(t.id),
        _ => _repo.resetDevice(t.id),
      };
      if (!mounted) return;
      // Every action clears the pending device, so the request leaves the list.
      setState(() => _rows = _rows?.where((r) => r.id != t.id).toList());
      StaffUi.snack(context, 'staff_devices.${action}_done'.tr());
    } catch (e) {
      if (mounted) StaffUi.snack(context, StaffStudentsRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: StaffUi.background,
      appBar: StaffUi.appBar('staff_devices.title'.tr()),
      body: RefreshIndicator(onRefresh: _load, child: _body()),
    );
  }

  Widget _body() {
    if (_error != null) return StaffUi.error(_error!, _load);
    final rows = _rows;
    if (rows == null) return const Center(child: CircularProgressIndicator());
    if (rows.isEmpty) return StaffUi.empty(Icons.smartphone_outlined, 'staff_devices.empty'.tr());
    return LayoutBuilder(builder: (context, box) {
      final columns = StaffUi.columns(box.maxWidth);
      final width = (box.maxWidth - 32 - (columns - 1) * 12) / columns;
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('staff_devices.hint'.tr(), style: const TextStyle(fontSize: 13, color: StaffUi.muted)),
          ),
          Wrap(spacing: 12, runSpacing: 12, children: [for (final t in rows) SizedBox(width: width, child: _card(t))]),
        ],
      );
    });
  }

  Widget _device(String title, StaffDeviceInfo? d, Color color, Color titleColor) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: titleColor)),
          const SizedBox(height: 4),
          if (d == null)
            Text('staff_devices.no_details'.tr(), style: const TextStyle(fontSize: 12, color: StaffUi.muted))
          else ...[
            Text(d.label.isEmpty ? '—' : d.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: StaffUi.ink)),
            if (d.identifier != null)
              Text(d.identifier!, textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: StaffUi.muted, fontFamily: 'monospace')),
            Text(
              [if (d.ip != null) 'IP ${d.ip}', if (d.at != null) StaffUi.date(context, d.at)].join(' · '),
              style: const TextStyle(fontSize: 11, color: StaffUi.faint),
            ),
          ],
        ]),
      );

  Widget _card(StaffDeviceTransfer t) {
    final access = widget.access;
    final busy = _busy == t.id;
    final noneLeft = t.remaining == 0;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: StaffUi.card(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t.name.isEmpty ? '—' : t.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: StaffUi.ink)),
        if (t.phone != null)
          Text(t.phone!, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 13, color: StaffUi.muted)),
        if (t.remaining != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'staff_devices.changes_left'.tr(namedArgs: {'left': '${t.remaining}', 'limit': '2'}),
              style: TextStyle(fontSize: 12, color: noneLeft ? Colors.red : StaffUi.muted),
            ),
          ),
        _device('staff_devices.current'.tr(), t.current, StaffUi.background, StaffUi.muted),
        _device('staff_devices.requested'.tr(), t.requested, const Color(0xFFF4F5FD), AppColors.primaryBlue),
        const SizedBox(height: 10),
        if (busy)
          const Center(child: Padding(padding: EdgeInsets.all(6), child: CircularProgressIndicator()))
        else
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (access.can('devices.approve'))
              FilledButton.icon(
                onPressed: _busy != null || noneLeft ? null : () => _act(t, 'approve'),
                icon: const Icon(Icons.check, size: 18),
                label: Text('staff_devices.approve'.tr()),
              ),
            if (access.can('devices.cancel'))
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                onPressed: _busy != null ? null : () => _act(t, 'cancel'),
                icon: const Icon(Icons.close, size: 18),
                label: Text('staff_devices.cancel'.tr()),
              ),
            if (access.can('devices.reset'))
              OutlinedButton.icon(
                onPressed: _busy != null ? null : () => _act(t, 'reset'),
                icon: const Icon(Icons.phonelink_erase_outlined, size: 18),
                label: Text('staff_devices.reset'.tr()),
              ),
          ]),
      ]),
    );
  }
}
