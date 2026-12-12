import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../data/live_room_repository.dart';
import '../../data/models/live_join.dart';
import '../../data/models/live_room.dart';
import 'livekit_meeting_screen.dart';

/// Entry point for a live session: asks the server to let this person in
/// (`POST /v1/live-room/{id}/join`) and opens the LiveKit room with the
/// token it returns. A refusal (not activated, not started, full, …) is shown
/// here with a retry.
class LiveStreamScreen extends StatefulWidget {
  const LiveStreamScreen({super.key, required this.liveRoom, this.joinLive});

  final LiveRoom liveRoom;

  /// Replaces the join request in tests.
  final Future<LiveJoin> Function(String roomId)? joinLive;

  @override
  State<LiveStreamScreen> createState() => _LiveStreamScreenState();
}

class _LiveStreamScreenState extends State<LiveStreamScreen> {
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _join());
  }

  Future<void> _join() async {
    setState(() => _error = null);
    try {
      final join = await (widget.joinLive ?? LiveRoomRepository().joinLiveRoom)(widget.liveRoom.id);
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => LiveKitMeetingScreen(liveRoom: widget.liveRoom, initial: join),
      ));
    } on LiveJoinRefused catch (refused) {
      if (mounted) setState(() => _error = refused.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'course.live_join_failed'.tr());
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return Scaffold(
      backgroundColor: const Color(0xFF0B1220),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(widget.liveRoom.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: error == null
              ? Column(mainAxisSize: MainAxisSize.min, children: [
                  const CircularProgressIndicator(color: Colors.white),
                  const SizedBox(height: 16),
                  Text('live.meet_connecting'.tr(), style: const TextStyle(color: Colors.white)),
                ])
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.videocam_off_outlined, color: Colors.white54, size: 48),
                  const SizedBox(height: 16),
                  Text(error, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
                  const SizedBox(height: 20),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primaryBlue),
                    onPressed: _join,
                    child: Text('live.meet_rejoin'.tr()),
                  ),
                ]),
        ),
      ),
    );
  }
}
