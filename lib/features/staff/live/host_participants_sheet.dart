import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../data/staff_live_repository.dart';

/// The teacher's list of students in a session: who is waiting, who raised
/// a hand, who may talk; admit, let talk, mute, take out. Same actions as
/// the website's participants panel, through the same endpoints.
class HostParticipantsSheet extends StatefulWidget {
  const HostParticipantsSheet({super.key, required this.roomId, required this.hands, required this.waitingRoom, required this.onChanged});

  final String roomId;
  final Set<String> hands;
  final bool waitingRoom;
  final VoidCallback onChanged;

  @override
  State<HostParticipantsSheet> createState() => _HostParticipantsSheetState();
}

class _HostParticipantsSheetState extends State<HostParticipantsSheet> {
  final _repo = StaffLiveRepository();
  List<StaffAttendee>? _people;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await _repo.attendance(widget.roomId);
      if (mounted) setState(() => _people = rows.where((r) => !r.host).toList());
    } catch (e) {
      if (mounted) setState(() => _error = StaffLiveRepository.messageOf(e));
    }
  }

  Future<void> _act(Future<void> Function() call) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await call();
      widget.onChanged();
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(StaffLiveRepository.messageOf(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(StaffAttendee p) async {
    final block = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('live.host_remove_title'.tr(namedArgs: {'name': p.name})),
        content: Text('live.host_remove_body'.tr()),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text('common.cancel'.tr())),
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text('live.host_remove_once'.tr())),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('live.host_remove_block'.tr(), style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (block == null) return;
    await _act(() => _repo.remove(widget.roomId, p.userId, block: block));
  }

  @override
  Widget build(BuildContext context) {
    final people = _people;
    final inRoom = people?.where((p) => p.inRoom && !p.blocked).toList() ?? const <StaffAttendee>[];
    final waiting = widget.waitingRoom ? inRoom.where((p) => !p.admitted).toList() : const <StaffAttendee>[];
    final present = inRoom.where((p) => !waiting.contains(p)).toList()
      ..sort((a, b) => (widget.hands.contains(b.userId) ? 1 : 0).compareTo(widget.hands.contains(a.userId) ? 1 : 0));

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
            child: Row(children: [
              Expanded(
                child: Text('${'live.meet_participants'.tr()} (${present.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ),
              TextButton.icon(
                onPressed: _busy ? null : () => _act(() => _repo.muteAll(widget.roomId)),
                icon: const Icon(Icons.mic_off, size: 18),
                label: Text('live.host_mute_all'.tr()),
              ),
              IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
            ]),
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: people == null
                ? Center(child: _error != null ? Text(_error!) : const CircularProgressIndicator())
                : ListView(children: [
                    if (waiting.isNotEmpty) ...[
                      ListTile(
                        title: Text('${'live.host_waiting'.tr()} (${waiting.length})', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFB45309))),
                        trailing: TextButton(onPressed: () => _act(() => _repo.admitAll(widget.roomId)), child: Text('live.host_admit_all'.tr())),
                      ),
                      for (final p in waiting)
                        ListTile(
                          dense: true,
                          title: Text(p.name),
                          subtitle: p.code != null ? Text(p.code!) : null,
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            TextButton(onPressed: () => _act(() => _repo.admit(widget.roomId, p.userId)), child: Text('live.host_admit'.tr())),
                            IconButton(onPressed: () => _remove(p), icon: const Icon(Icons.person_remove_outlined, color: Colors.red)),
                          ]),
                        ),
                      const Divider(),
                    ],
                    if (present.isEmpty)
                      Padding(padding: const EdgeInsets.all(24), child: Text('live.host_no_students'.tr(), textAlign: TextAlign.center)),
                    for (final p in present)
                      ListTile(
                        dense: true,
                        leading: widget.hands.contains(p.userId)
                            ? const Icon(Icons.back_hand, color: Colors.amber)
                            : CircleAvatar(radius: 16, child: Text(p.name.isEmpty ? '?' : p.name.characters.first)),
                        title: Text(p.name),
                        subtitle: Text([if (p.code != null) p.code!, if (p.canSpeak) 'live.host_can_speak'.tr()].join(' · ')),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            tooltip: p.canSpeak ? 'live.host_stop_speak'.tr() : 'live.host_let_speak'.tr(),
                            onPressed: () => _act(() => _repo.speak(widget.roomId, p.userId, !p.canSpeak)),
                            icon: Icon(p.canSpeak ? Icons.mic : Icons.mic_none, color: p.canSpeak ? Colors.green : null),
                          ),
                          IconButton(onPressed: () => _remove(p), icon: const Icon(Icons.person_remove_outlined, color: Colors.red)),
                        ]),
                      ),
                  ]),
          ),
        ]),
      ),
    );
  }
}
