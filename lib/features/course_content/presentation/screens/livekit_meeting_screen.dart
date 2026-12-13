import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show RTCVideoViewObjectFit;
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../core/services/feature_manager.dart';
import '../../../../core/utils/watermark_text.dart';
import '../../../../core/widgets/dual_motion_watermark.dart';
import '../../../auth/data/auth_repository.dart';
import '../../../staff/data/staff_live_repository.dart';
import '../../../staff/live/host_participants_sheet.dart';
import '../../../staff/live/host_screen_share.dart';
import '../../../staff/live/host_whiteboard_screen.dart';
import '../../data/live_room_repository.dart';
import '../../data/models/live_join.dart';
import '../../data/models/live_room.dart';

/// Data message topics, the same as the website (`components/live/protocol.ts`).
class LiveTopic {
  static const chat = 'learnoo.chat';
  static const hand = 'learnoo.hand';
  static const reaction = 'learnoo.reaction';

  /// Sent by the server to a student just before taking them out.
  static const removed = 'learnoo.removed';
  static const refresh = 'learnoo.refresh';
}

const _reactions = ['👍', '👏', '❤️', '😂', '😮', '🎉'];
const _bg = Color(0xFF0B1220);

enum _Phase { connecting, room, ended, removed, left, error }

class _Chat {
  _Chat(this.name, this.text, {required this.mine, required this.host});
  final String name;
  final String text;
  final bool mine;
  final bool host;
}

class _Floating {
  _Floating(this.id, this.emoji, this.left, this.name);
  final int id;
  final String emoji;
  final double left;
  final String name;
}

/// The Learnoo live session on LiveKit, for a student in the app, and for
/// the teacher (owner / supervisor) who runs it from the app: start, end,
/// recording, screen share, whiteboard and the students.
///
/// Everything the student may do is set by the server in the token and
/// pushed by LiveKit (listen only until the teacher lets them talk, nothing
/// at all while in the waiting room). This screen only draws it.
class LiveKitMeetingScreen extends StatefulWidget {
  const LiveKitMeetingScreen({super.key, required this.liveRoom, required this.initial, this.repository});

  final LiveRoom liveRoom;
  final LiveJoin initial;
  final LiveRoomRepository? repository;

  @override
  State<LiveKitMeetingScreen> createState() => _LiveKitMeetingScreenState();
}

class _LiveKitMeetingScreenState extends State<LiveKitMeetingScreen> {
  late final LiveRoomRepository _repo = widget.repository ?? LiveRoomRepository();
  late LiveJoin _join = widget.initial;
  Room? _room;
  EventsListener<RoomEvent>? _listener;
  _Phase _phase = _Phase.connecting;
  String? _error;
  bool _reconnecting = false;
  bool _leaving = false;
  bool _moving = false;

  final Set<String> _hands = {};
  bool _myHand = false;
  final List<_Chat> _chat = [];
  int _unread = 0;
  bool _chatOpen = false;
  final List<_Floating> _floating = [];
  String? _toast;
  Timer? _toastTimer;
  Timer? _clock;
  final _started = DateTime.now();
  int _watermarkSpot = 0;
  String _studentCode = '';
  String _phone = '';
  Timer? _watermarkTimer;
  final _staff = StaffLiveRepository();
  bool _hostBusy = false;

  @override
  void initState() {
    super.initState();
    _connect(widget.initial);
    _loadWatermarkIdentity();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _watermarkTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() => _watermarkSpot = (_watermarkSpot + 1) % 5);
    });
  }

  @override
  void dispose() {
    _leaving = true;
    _clock?.cancel();
    _toastTimer?.cancel();
    _watermarkTimer?.cancel();
    final local = _room?.localParticipant;
    if (_join.isHost && local != null && local.isScreenShareEnabled()) HostScreenShare.stop(local);
    _listener?.dispose();
    _room?.disconnect();
    _room?.dispose();
    super.dispose();
  }

  // ----- connection -----

  Future<void> _connect(LiveJoin join) async {
    setState(() {
      _phase = _Phase.connecting;
      _error = null;
    });
    final room = Room(
      roomOptions: const RoomOptions(adaptiveStream: true, dynacast: true),
    );
    try {
      await room.connect(join.url, join.token);
    } catch (e) {
      await room.dispose();
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = 'live.meet_error'.tr();
      });
      return;
    }
    if (!mounted) {
      await room.disconnect();
      return;
    }
    _listener?.dispose();
    _room?.dispose();
    _room = room;
    _join = join;
    _hands.clear();
    _listener = room.createListener()
      ..on<RoomDisconnectedEvent>(_onDisconnected)
      ..on<RoomReconnectingEvent>((_) => setState(() => _reconnecting = true))
      ..on<RoomReconnectedEvent>((_) => setState(() => _reconnecting = false))
      ..on<DataReceivedEvent>(_onData)
      ..on<ParticipantPermissionsUpdatedEvent>(_onPermissions)
      ..on<RoomMetadataChangedEvent>((_) => _followBreakout())
      ..on<RoomEvent>((_) {
        if (mounted) setState(() {});
      });
    setState(() => _phase = _Phase.room);
    _followBreakout();
    // The teacher comes in talking and on camera, like the website's join screen.
    if (join.isHost) {
      final local = room.localParticipant;
      if (local != null) {
        if (await _allowed(Permission.microphone)) await local.setMicrophoneEnabled(true).catchError((_) => null);
        if (await _allowed(Permission.camera)) await local.setCameraEnabled(true).catchError((_) => null);
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _moveTo(int? breakout) async {
    if (_moving) return;
    _moving = true;
    try {
      final next = await _repo.joinLiveRoom(widget.liveRoom.id, breakout: breakout);
      await _room?.disconnect();
      await _connect(next);
      _flash(breakout == null ? 'live.meet_breakout_back'.tr() : 'live.meet_breakout_moved'.tr());
    } on LiveJoinRefused catch (refused) {
      if (mounted) {
        setState(() {
          _phase = _Phase.error;
          _error = refused.message;
        });
      }
    } finally {
      _moving = false;
    }
  }

  /// The platform's watermark settings print the student's code / phone.
  Future<void> _loadWatermarkIdentity() async {
    if (_join.isHost) return;
    try {
      final result = await AuthRepository().getProfile();
      if (!mounted || result['success'] != true) return;
      final attributes = result['data']?['attributes'];
      setState(() {
        _studentCode = attributes?['student_code']?.toString() ?? '';
        _phone = attributes?['phone']?.toString() ?? '';
      });
    } catch (_) {/* the plain name · phone watermark still shows */}
  }

  void _onDisconnected(RoomDisconnectedEvent event) {
    if (_leaving || _moving || !mounted) return;
    switch (event.reason) {
      case DisconnectReason.roomDeleted:
        if (_join.breakout != null) {
          _moveTo(null);
          return;
        }
        setState(() => _phase = _Phase.ended);
      case DisconnectReason.participantRemoved:
        setState(() => _phase = _Phase.removed);
      case DisconnectReason.clientInitiated:
        setState(() => _phase = _Phase.left);
      default:
        setState(() {
          _phase = _Phase.error;
          _error = 'live.meet_error'.tr();
        });
    }
  }

  Future<void> _rejoin() async {
    _leaving = false;
    try {
      await _connect(await _repo.joinLiveRoom(widget.liveRoom.id));
    } on LiveJoinRefused catch (refused) {
      setState(() {
        _phase = _Phase.error;
        _error = refused.message;
      });
    }
  }

  Future<void> _leave() async {
    _leaving = true;
    await _room?.disconnect();
    if (mounted) Navigator.of(context).maybePop();
  }

  // ----- room state -----

  Map<String, dynamic> get _roomMeta {
    try {
      final value = jsonDecode(_room?.metadata ?? '');
      if (value is Map<String, dynamic>) return value;
    } catch (_) {}
    return {'chat': _join.enableChat, 'started': _join.started, 'breakouts': const []};
  }

  static Map<String, dynamic> _meta(Participant? p) {
    try {
      final value = jsonDecode(p?.metadata ?? '');
      if (value is Map<String, dynamic>) return value;
    } catch (_) {}
    return const {};
  }

  static bool _isHost(Participant? p) => _meta(p)['role'] == 'host';

  bool get _waiting => _meta(_room?.localParticipant)['waiting'] == true;
  bool get _canTalk => _join.isHost || (_room?.localParticipant?.permissions.canPublish ?? false);
  bool get _chatAllowed => _join.isHost || _roomMeta['chat'] != false;

  void _followBreakout() {
    if (_join.isHost || _waiting) return;
    final me = _room?.localParticipant?.identity;
    final list = _roomMeta['breakouts'];
    if (me == null || list is! List) return;
    for (final b in list.whereType<Map>()) {
      final ids = (b['user_ids'] as List? ?? const []).map((e) => e.toString());
      final number = (b['number'] as num?)?.toInt();
      if (ids.contains(me) && number != null && number != _join.breakout) {
        _moveTo(number);
        return;
      }
    }
  }

  void _onPermissions(ParticipantPermissionsUpdatedEvent event) {
    if (event.participant is! LocalParticipant || _join.isHost) return;
    final before = event.oldPermissions.canPublish;
    final now = event.permissions.canPublish;
    if (before == now) return;
    if (now) {
      _flash('live.meet_speak_allowed'.tr());
      _setHand(false);
    } else {
      _flash('live.meet_speak_revoked'.tr());
    }
  }

  void _onData(DataReceivedEvent event) {
    final from = event.participant;
    // The server says this student was taken out: close whatever the disconnect reports.
    if (from == null && event.topic == LiveTopic.removed && mounted) {
      _leaving = true;
      setState(() => _phase = _Phase.removed);
      _room?.disconnect();
      return;
    }
    if (from == null || !mounted) return;
    dynamic msg;
    try {
      msg = jsonDecode(utf8.decode(event.data));
    } catch (_) {
      return;
    }
    if (msg is! Map) return;
    switch (event.topic) {
      case LiveTopic.chat:
        final text = msg['text']?.toString() ?? '';
        if (text.isEmpty) return;
        // With chat off only the teacher's messages are shown.
        if (_roomMeta['chat'] == false && !_isHost(from)) return;
        setState(() {
          _chat.add(_Chat(from.name.isEmpty ? from.identity : from.name, text.length > 1000 ? text.substring(0, 1000) : text,
              mine: false, host: _isHost(from)));
          if (_chat.length > 200) _chat.removeAt(0);
          if (!_chatOpen) _unread++;
        });
      case LiveTopic.hand:
        final raised = msg['raised'] == true;
        final target = msg['target']?.toString();
        final who = target != null && _isHost(from) ? target : from.identity;
        setState(() => raised ? _hands.add(who) : _hands.remove(who));
        if (!raised && who == _room?.localParticipant?.identity) setState(() => _myHand = false);
      case LiveTopic.reaction:
        final emoji = msg['emoji']?.toString();
        if (emoji != null && _reactions.contains(emoji)) _float(emoji, from.name.isEmpty ? from.identity : from.name);
      case LiveTopic.refresh:
        if (_isHost(from) && msg['what'] == 'polls') {
          _flash('live.meet_poll_new'.tr());
          _openPolls();
        }
    }
  }

  void _send(String topic, Map<String, dynamic> value) {
    _room?.localParticipant?.publishData(utf8.encode(jsonEncode(value)), reliable: true, topic: topic);
  }

  void _flash(String text) {
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  void _float(String emoji, String name) {
    final id = DateTime.now().microsecondsSinceEpoch;
    setState(() => _floating.add(_Floating(id, emoji, 0.1 + Random().nextDouble() * 0.7, name)));
    Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _floating.removeWhere((f) => f.id == id));
    });
  }

  // ----- actions -----

  /// Android asks here. On iPhone / iPad the camera itself asks: permission_handler
  /// is not built with the camera / microphone there, so it always answered "denied"
  /// and a teacher who turned the mic or camera off could not turn it back on.
  static Future<bool> _allowed(Permission permission) async {
    if (!Platform.isAndroid) return true;
    return (await permission.request()).isGranted;
  }

  Future<void> _toggleMic() async {
    final local = _room?.localParticipant;
    if (local == null || !_canTalk) return;
    if (!local.isMicrophoneEnabled() && !await _allowed(Permission.microphone)) {
      _flash('live.meet_mic_denied'.tr());
      return;
    }
    try {
      await local.setMicrophoneEnabled(!local.isMicrophoneEnabled());
    } catch (_) {
      _flash('live.meet_mic_denied'.tr());
    }
    setState(() {});
  }

  Future<void> _toggleCamera() async {
    final local = _room?.localParticipant;
    if (local == null || !_canTalk) return;
    if (!local.isCameraEnabled() && !await _allowed(Permission.camera)) {
      _flash('live.meet_mic_denied'.tr());
      return;
    }
    try {
      await local.setCameraEnabled(!local.isCameraEnabled());
    } catch (_) {
      _flash('live.meet_mic_denied'.tr());
    }
    setState(() {});
  }

  void _setHand(bool raised) {
    final me = _room?.localParticipant?.identity;
    setState(() {
      _myHand = raised;
      if (me != null) raised ? _hands.add(me) : _hands.remove(me);
    });
    _send(LiveTopic.hand, {'raised': raised});
  }

  void _react(String emoji) {
    Navigator.of(context).pop();
    _send(LiveTopic.reaction, {'emoji': emoji});
    _float(emoji, 'live.meet_you'.tr());
  }

  void _sendChat(String text) {
    final value = text.trim();
    if (value.isEmpty) return;
    _send(LiveTopic.chat, {'id': '${DateTime.now().millisecondsSinceEpoch}', 'text': value, 'ts': DateTime.now().millisecondsSinceEpoch});
    setState(() => _chat.add(_Chat('live.meet_you'.tr(), value, mine: true, host: _join.isHost)));
  }

  // ----- the teacher's controls -----

  String get _roomId => widget.liveRoom.id;

  Future<void> _host(Future<void> Function() call) async {
    if (_hostBusy) return;
    setState(() => _hostBusy = true);
    try {
      await call();
    } catch (e) {
      _flash(StaffLiveRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _hostBusy = false);
    }
  }

  Future<void> _hostStart() => _host(() async {
        await _staff.start(_roomId);
        _flash('live.host_started'.tr());
      });

  Future<void> _hostEnd() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('live.host_end_title'.tr()),
        content: Text('live.host_end_body'.tr()),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text('common.cancel'.tr())),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('live.host_end'.tr(), style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    await _host(() async {
      final local = _room?.localParticipant;
      if (local != null && local.isScreenShareEnabled()) await HostScreenShare.stop(local);
      await _staff.end(_roomId);
      _leaving = true;
      await _room?.disconnect();
      if (mounted) setState(() => _phase = _Phase.ended);
    });
  }

  Future<void> _toggleShare() async {
    final local = _room?.localParticipant;
    if (local == null) return;
    if (local.isScreenShareEnabled()) {
      await HostScreenShare.stop(local);
    } else {
      // iPhone / iPad: the whole device (other apps, files, slides) or only this app.
      var wholeDevice = false;
      if (Platform.isIOS) {
        final choice = await showModalBottomSheet<bool>(
          context: context,
          builder: (c) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                leading: const Icon(Icons.phone_iphone),
                title: Text('live.host_share_device'.tr()),
                subtitle: Text('live.host_share_device_hint'.tr()),
                onTap: () => Navigator.pop(c, true),
              ),
              ListTile(
                leading: const Icon(Icons.apps),
                title: Text('live.host_share_app'.tr()),
                subtitle: Text('live.host_share_app_hint'.tr()),
                onTap: () => Navigator.pop(c, false),
              ),
            ]),
          ),
        );
        if (choice == null) return;
        wholeDevice = choice;
      }
      final problem = await HostScreenShare.start(local, wholeDevice: wholeDevice);
      if (problem != null) _flash(problem);
    }
    if (mounted) setState(() {});
  }

  /// The board is a screen of the app; sharing the screen sends it.
  Future<void> _openBoard() async {
    final local = _room?.localParticipant;
    if (local == null) return;
    if (!local.isScreenShareEnabled()) {
      final problem = await HostScreenShare.start(local);
      if (problem != null) {
        _flash(problem);
        return;
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HostWhiteboardScreen()));
    if (mounted) setState(() {});
  }

  void _openRecording() {
    final recording = _room?.isRecording ?? false;
    final paused = _roomMeta['recording_paused'] == true;
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              recording ? 'live.host_recording_on'.tr() : (paused ? 'live.host_recording_paused'.tr() : 'live.host_recording_off'.tr()),
              textAlign: TextAlign.center,
            ),
          ),
          if (!recording)
            ListTile(
              leading: const Icon(Icons.fiber_manual_record, color: Colors.red),
              title: Text(paused ? 'live.host_record_resume'.tr() : 'live.host_record_start'.tr()),
              onTap: () {
                Navigator.pop(c);
                _host(() async {
                  await _staff.recordingStart(_roomId);
                  _flash('live.host_record_starting'.tr());
                });
              },
            ),
          if (recording)
            ListTile(
              leading: const Icon(Icons.pause_circle_outline),
              title: Text('live.host_record_pause'.tr()),
              subtitle: Text('live.host_record_pause_hint'.tr()),
              onTap: () {
                Navigator.pop(c);
                _host(() => _staff.recordingStop(_roomId, pause: true));
              },
            ),
          if (recording || paused)
            ListTile(
              leading: const Icon(Icons.stop_circle_outlined, color: Colors.red),
              title: Text('live.host_record_stop'.tr()),
              subtitle: Text('live.host_record_stop_hint'.tr()),
              onTap: () {
                Navigator.pop(c);
                _host(() async {
                  await _staff.recordingStop(_roomId);
                  _flash('live.host_record_saved'.tr());
                });
              },
            ),
        ]),
      ),
    );
  }

  void _openHostPeople() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (_) => HostParticipantsSheet(
        roomId: _roomId,
        hands: _hands,
        waitingRoom: _roomMeta['waiting_room'] == true,
        onChanged: () {
          if (mounted) setState(() {});
        },
      ),
    );
  }

  // ----- UI -----

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _phase != _Phase.room,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: _bg,
        body: SafeArea(child: _body()),
      ),
    );
  }

  Widget _body() {
    switch (_phase) {
      case _Phase.connecting:
        return _center([
          const CircularProgressIndicator(color: Colors.white),
          const SizedBox(height: 16),
          Text('live.meet_connecting'.tr(), style: const TextStyle(color: Colors.white)),
        ]);
      case _Phase.ended:
        return _final('live.meet_ended'.tr(), rejoin: false);
      case _Phase.removed:
        return _final('live.meet_removed'.tr(), rejoin: false);
      case _Phase.left:
        return _final('live.meet_left'.tr(), rejoin: true);
      case _Phase.error:
        return _final(_error ?? 'live.meet_error'.tr(), rejoin: true);
      case _Phase.room:
        if (_waiting) {
          return _center([
            const CircularProgressIndicator(color: Colors.blueAccent),
            const SizedBox(height: 20),
            Text((_roomMeta['started'] == true ? 'live.meet_waiting_title' : 'live.meet_not_started_title').tr(),
                textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text((_roomMeta['started'] == true ? 'live.meet_waiting_body' : 'live.meet_not_started').tr(),
                textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 24),
            TextButton(onPressed: _leave, child: Text('live.meet_leave'.tr())),
          ]);
        }
        return _meeting();
    }
  }

  Widget _center(List<Widget> children) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      );

  Widget _final(String title, {required bool rejoin}) => _center([
        Text(title, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 24),
        Row(mainAxisSize: MainAxisSize.min, children: [
          if (rejoin) FilledButton(onPressed: _rejoin, child: Text('live.meet_rejoin'.tr())),
          if (rejoin) const SizedBox(width: 12),
          OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
            onPressed: () => Navigator.of(context).maybePop(),
            child: Text('live.meet_back'.tr()),
          ),
        ]),
      ]);

  Widget _meeting() {
    final room = _room!;
    final meta = _roomMeta;
    final started = meta['started'] == true;
    final elapsed = DateTime.now().difference(_started).inSeconds;
    final clock = '${(elapsed ~/ 60).toString().padLeft(2, '0')}:${(elapsed % 60).toString().padLeft(2, '0')}';
    final title = meta['title']?.toString() ?? widget.liveRoom.title;
    final local = room.localParticipant;

    return Column(children: [
      // Top bar
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: started ? Colors.red.shade600 : Colors.blueGrey, borderRadius: BorderRadius.circular(6)),
            child: Text('live.meet_live'.tr(), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
          ),
          if (room.isRecording) ...[
            const SizedBox(width: 6),
            const Icon(Icons.fiber_manual_record, color: Colors.redAccent, size: 14),
            Text('live.meet_recording'.tr(), style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ] else if (_join.isHost && meta['recording_paused'] == true) ...[
            const SizedBox(width: 6),
            const Icon(Icons.pause_circle, color: Colors.amber, size: 14),
            Text('live.host_recording_paused_badge'.tr(), style: const TextStyle(color: Colors.amber, fontSize: 12)),
          ],
          const SizedBox(width: 8),
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
          Text(clock, style: const TextStyle(color: Colors.white70, fontFeatures: [FontFeature.tabularFigures()])),
          const SizedBox(width: 10),
          const Icon(Icons.people_alt_outlined, color: Colors.white70, size: 16),
          Text(' ${room.remoteParticipants.length + 1}', style: const TextStyle(color: Colors.white70)),
        ]),
      ),
      if (_reconnecting)
        Container(
          width: double.infinity,
          color: Colors.amber,
          padding: const EdgeInsets.all(6),
          child: Text('live.meet_reconnecting'.tr(), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
      // Stage
      Expanded(child: Stack(children: [
        Positioned.fill(child: _stage(room, started)),
        if (!_join.isHost && (_join.watermark?.isNotEmpty ?? false)) Positioned.fill(child: _studentWatermark(_join.watermark!, _boardShown(room))),
        for (final f in _floating)
          Positioned(
            bottom: 24,
            left: MediaQuery.of(context).size.width * f.left,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(seconds: 3),
              builder: (_, v, child) => Transform.translate(offset: Offset(0, -220 * v), child: Opacity(opacity: 1 - v, child: child)),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(f.emoji, style: const TextStyle(fontSize: 34)),
                if (f.name.isNotEmpty)
                  Container(
                    constraints: const BoxConstraints(maxWidth: 130),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                    child: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                  ),
              ]),
            ),
          ),
        if (_toast != null)
          Positioned(
            top: 12,
            left: 16,
            right: 16,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(12)),
                child: Text(_toast!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
              ),
            ),
          ),
      ])),
      if (_join.isHost && !started)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFF1E3A8A), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Expanded(child: Text('live.host_not_started_hint'.tr(), style: const TextStyle(color: Colors.white, height: 1.4))),
            const SizedBox(width: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.green.shade600),
              onPressed: _hostBusy ? null : _hostStart,
              icon: const Icon(Icons.play_arrow),
              label: Text('live.host_start'.tr()),
            ),
          ]),
        ),
      if (!_canTalk)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('live.meet_listen_only'.tr(), style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ),
      // Controls
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            _control(local?.isMicrophoneEnabled() == true ? Icons.mic : Icons.mic_off, 'live.meet_mic'.tr(), _canTalk ? _toggleMic : null,
                alert: _canTalk && local?.isMicrophoneEnabled() != true),
            _control(local?.isCameraEnabled() == true ? Icons.videocam : Icons.videocam_off, 'live.meet_camera'.tr(), _canTalk ? _toggleCamera : null),
            if (_join.isHost) ...[
              _control(local?.isScreenShareEnabled() == true ? Icons.stop_screen_share : Icons.screen_share,
                  local?.isScreenShareEnabled() == true ? 'live.host_stop_share'.tr() : 'live.host_share'.tr(), _toggleShare,
                  highlighted: local?.isScreenShareEnabled() == true),
              _control(Icons.draw_outlined, 'live.host_board'.tr(), _openBoard),
              _control(room.isRecording ? Icons.radio_button_checked : Icons.fiber_manual_record_outlined, 'live.host_record'.tr(), _openRecording,
                  alert: room.isRecording),
            ],
            if (!_join.isHost)
              _control(Icons.back_hand_outlined, _myHand ? 'live.meet_lower_hand'.tr() : 'live.meet_raise_hand'.tr(), () => _setHand(!_myHand),
                  highlighted: _myHand),
            _control(Icons.emoji_emotions_outlined, 'live.meet_react'.tr(), _openReactions),
            _control(Icons.chat_bubble_outline, 'live.meet_chat'.tr(), _openChat, badge: _unread),
            _control(Icons.people_outline, 'live.meet_participants'.tr(), _join.isHost ? _openHostPeople : _openParticipants,
                badge: _join.isHost ? _hands.length : 0),
            _control(Icons.bar_chart, 'live.meet_polls'.tr(), _openPolls),
            const SizedBox(width: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: _join.isHost ? Colors.white24 : Colors.red.shade600),
              onPressed: _leave,
              icon: const Icon(Icons.logout, size: 18),
              label: Text('live.meet_leave'.tr()),
            ),
            if (_join.isHost) ...[
              const SizedBox(width: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.red.shade600),
                onPressed: _hostBusy ? null : _hostEnd,
                icon: const Icon(Icons.call_end, size: 18),
                label: Text('live.host_end'.tr()),
              ),
            ],
          ]),
        ),
      ),
    ]);
  }

  Widget _control(IconData icon, String label, VoidCallback? onTap, {bool highlighted = false, bool alert = false, int badge = 0}) {
    return Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          width: 72,
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(color: highlighted ? Colors.amber : Colors.transparent, borderRadius: BorderRadius.circular(12)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Stack(clipBehavior: Clip.none, children: [
              Icon(icon, color: highlighted ? Colors.black87 : (alert ? Colors.redAccent : Colors.white)),
              if (badge > 0)
                Positioned(
                  top: -6,
                  right: -10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(8)),
                    child: Text(badge > 9 ? '9+' : '$badge', style: const TextStyle(color: Colors.white, fontSize: 10)),
                  ),
                ),
            ]),
            const SizedBox(height: 2),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: highlighted ? Colors.black87 : Colors.white70, fontSize: 11)),
          ]),
        ),
      ),
    );
  }

  /// Shared screen first, then the teacher, then whoever talks.
  Widget _stage(Room room, bool started) {
    final everyone = <Participant>[if (room.localParticipant != null) room.localParticipant!, ...room.remoteParticipants.values];
    VideoTrack? screen;
    Participant? screenOwner;
    for (final p in everyone) {
      for (final pub in p.videoTrackPublications) {
        if (pub.source == TrackSource.screenShareVideo && pub.track != null && !pub.muted) {
          screen = pub.track as VideoTrack?;
          screenOwner = p;
        }
      }
    }
    final host = everyone.where(_isHost).cast<Participant?>().firstWhere((_) => true, orElse: () => null);
    VideoTrack? cameraOf(Participant? p) {
      if (p == null) return null;
      for (final pub in p.videoTrackPublications) {
        if (pub.source == TrackSource.camera && pub.track != null && !pub.muted) return pub.track as VideoTrack?;
      }
      return null;
    }

    final strip = everyone.where((p) => p != screenOwner || screen == null).where((p) => cameraOf(p) != null || p.isSpeaking || _hands.contains(p.identity)).toList();

    Widget main;
    if (screen != null) {
      main = VideoTrackRenderer(screen, fit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain);
    } else if (cameraOf(host) != null) {
      main = VideoTrackRenderer(cameraOf(host)!, fit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain);
    } else {
      main = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(started ? 'live.meet_no_video'.tr() : 'live.meet_not_started'.tr(), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
        ),
      );
    }

    return Column(children: [
      Expanded(child: Container(margin: const EdgeInsets.all(6), clipBehavior: Clip.antiAlias, decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(12)), child: main)),
      if (strip.isNotEmpty)
        SizedBox(
          height: 92,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            children: [for (final p in strip) _tile(p, cameraOf(p))],
          ),
        ),
    ]);
  }

  Widget _tile(Participant p, VideoTrack? track) {
    final name = p.name.isEmpty ? p.identity : p.name;
    return Container(
      width: 140,
      margin: const EdgeInsets.only(right: 6, bottom: 4),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.isSpeaking ? Colors.greenAccent : Colors.white12, width: p.isSpeaking ? 2 : 1),
      ),
      child: Stack(children: [
        Positioned.fill(
          child: track != null
              ? VideoTrackRenderer(track, fit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)
              : Center(
                  child: CircleAvatar(
                    backgroundColor: Colors.blue.shade600,
                    child: Text(name.characters.first.toUpperCase(), style: const TextStyle(color: Colors.white)),
                  ),
                ),
        ),
        Positioned(
          left: 4,
          bottom: 4,
          right: 4,
          child: Row(children: [
            if (!p.isMicrophoneEnabled()) const Icon(Icons.mic_off, color: Colors.redAccent, size: 13),
            Expanded(
              child: Text(
                '$name${_isHost(p) ? ' · ${'live.meet_host'.tr()}' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 11, shadows: [Shadow(blurRadius: 3)]),
              ),
            ),
          ]),
        ),
        if (_hands.contains(p.identity))
          const Positioned(top: 4, right: 4, child: Icon(Icons.back_hand, color: Colors.amber, size: 18)),
      ]),
    );
  }

  /// The teacher's whiteboard is on screen (white): the watermark turns black there.
  bool _boardShown(Room room) {
    for (final p in room.remoteParticipants.values) {
      for (final pub in p.videoTrackPublications) {
        if (pub.source == TrackSource.screenShareVideo && !pub.muted && pub.name == 'whiteboard') return true;
      }
    }
    return false;
  }

  /// The platform's watermark settings (live streams, else lessons), like the website; without them,
  /// the student's name and phone moving now and then.
  Widget _studentWatermark(String fallback, bool onBoard) {
    final config = FeatureManager().resolveWatermarkConfig('liveStreams');
    if (config.enabled) {
      final text = buildWatermarkText(config: config, studentCode: _studentCode, phone: _phone);
      return DualMotionWatermark(
        text: text.trim().isEmpty ? fallback : text,
        config: config,
        color: onBoard ? Colors.black : null,
        minOpacity: onBoard ? 0.25 : null,
      );
    }
    return _watermark(fallback, onBoard);
  }

  Widget _watermark(String text, bool onBoard) {
    const spots = [Alignment(-0.7, -0.75), Alignment(0.6, -0.2), Alignment(-0.4, 0.55), Alignment(0.1, -0.5), Alignment(0.5, 0.4)];
    return IgnorePointer(
      child: AnimatedAlign(
        duration: const Duration(seconds: 1),
        alignment: spots[_watermarkSpot],
        child: Transform.rotate(
          angle: -0.2,
          child: Text(text, textDirection: TextDirection.ltr,
              style: TextStyle(color: onBoard ? Colors.black.withValues(alpha: 0.35) : Colors.white.withValues(alpha: 0.25), fontSize: 18, fontWeight: FontWeight.bold)),
        ),
      ),
    );
  }

  // ----- sheets -----

  void _openReactions() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [for (final e in _reactions) InkWell(onTap: () => _react(e), child: Text(e, style: const TextStyle(fontSize: 34)))],
          ),
        ),
      ),
    );
  }

  void _openChat() {
    setState(() {
      _chatOpen = true;
      _unread = 0;
    });
    final controller = TextEditingController();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (sheet) => StatefulBuilder(builder: (sheet, setSheet) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(sheet).viewInsets.bottom),
          child: SizedBox(
            height: MediaQuery.of(sheet).size.height * 0.6,
            child: Column(children: [
              Padding(padding: const EdgeInsets.all(12), child: Text('live.meet_chat'.tr(), style: const TextStyle(fontWeight: FontWeight.bold))),
              Expanded(
                child: ListView(
                  reverse: true,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    for (final m in _chat.reversed)
                      Align(
                        alignment: m.mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          constraints: BoxConstraints(maxWidth: MediaQuery.of(sheet).size.width * 0.75),
                          decoration: BoxDecoration(
                            color: m.mine ? Colors.blue.shade600 : (m.host ? Colors.blue.shade50 : Colors.grey.shade200),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            if (!m.mine)
                              Text(m.host ? '${m.name} · ${'live.meet_host'.tr()}' : m.name,
                                  style: TextStyle(fontSize: 11, fontWeight: m.host ? FontWeight.bold : FontWeight.normal, color: Colors.black54)),
                            Text(m.text, style: TextStyle(color: m.mine ? Colors.white : Colors.black87)),
                          ]),
                        ),
                      ),
                  ],
                ),
              ),
              if (_chatAllowed)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(children: [
                    Expanded(
                      child: TextField(
                        controller: controller,
                        maxLength: 1000,
                        decoration: InputDecoration(hintText: 'live.meet_type_message'.tr(), counterText: '', filled: true, fillColor: Colors.grey.shade100, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
                        onSubmitted: (v) {
                          _sendChat(v);
                          controller.clear();
                          setSheet(() {});
                        },
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.send),
                      onPressed: () {
                        _sendChat(controller.text);
                        controller.clear();
                        setSheet(() {});
                      },
                    ),
                  ]),
                )
              else
                Padding(padding: const EdgeInsets.all(12), child: Text('live.meet_chat_off'.tr(), style: const TextStyle(color: Colors.black54))),
            ]),
          ),
        );
      }),
    ).whenComplete(() {
      if (mounted) setState(() => _chatOpen = false);
    });
  }

  void _openParticipants() {
    final room = _room;
    if (room == null) return;
    final everyone = <Participant>[if (room.localParticipant != null) room.localParticipant!, ...room.remoteParticipants.values]
        .where((p) => _meta(p)['waiting'] != true)
        .toList()
      ..sort((a, b) => (_isHost(a) ? 0 : _hands.contains(a.identity) ? 1 : 2).compareTo(_isHost(b) ? 0 : _hands.contains(b.identity) ? 1 : 2));
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      builder: (_) => SafeArea(
        child: ListView(children: [
          Padding(padding: const EdgeInsets.all(12), child: Text('${'live.meet_participants'.tr()} (${everyone.length})', style: const TextStyle(fontWeight: FontWeight.bold))),
          for (final p in everyone)
            ListTile(
              dense: true,
              leading: CircleAvatar(backgroundColor: Colors.blue.shade600, child: Text((p.name.isEmpty ? '?' : p.name.characters.first), style: const TextStyle(color: Colors.white))),
              title: Text('${p.name.isEmpty ? p.identity : p.name}${p is LocalParticipant ? ' (${'live.meet_you'.tr()})' : ''}'),
              subtitle: _isHost(p) ? Text('live.meet_host'.tr()) : (_hands.contains(p.identity) ? Text('live.meet_hand_up'.tr()) : null),
              trailing: Icon(p.isMicrophoneEnabled() ? Icons.mic : Icons.mic_off, color: p.isMicrophoneEnabled() ? Colors.green : Colors.grey),
            ),
        ]),
      ),
    );
  }

  void _openPolls() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (_) => _PollsSheet(repo: _repo, roomId: widget.liveRoom.id),
    );
  }
}

class _PollsSheet extends StatefulWidget {
  const _PollsSheet({required this.repo, required this.roomId});
  final LiveRoomRepository repo;
  final String roomId;

  @override
  State<_PollsSheet> createState() => _PollsSheetState();
}

class _PollsSheetState extends State<_PollsSheet> {
  List<LivePoll>? _polls;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final polls = await widget.repo.livePolls(widget.roomId);
    if (mounted) setState(() => _polls = polls);
  }

  Future<void> _answer(LivePoll poll, int option) async {
    final updated = await widget.repo.answerLivePoll(widget.roomId, poll.id, option);
    if (updated != null && mounted) setState(() => _polls = _polls?.map((p) => p.id == poll.id ? updated : p).toList());
  }

  @override
  Widget build(BuildContext context) {
    final polls = _polls;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.6,
        child: polls == null
            ? const Center(child: CircularProgressIndicator())
            : polls.isEmpty
                ? Center(child: Text('live.meet_poll_none'.tr()))
                : ListView(padding: const EdgeInsets.all(12), children: [
                    for (final poll in polls)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Text(poll.question, style: const TextStyle(fontWeight: FontWeight.bold)),
                            const SizedBox(height: 8),
                            for (var i = 0; i < poll.options.length; i++) _option(poll, i),
                            if (poll.isOpen && poll.myAnswer != null)
                              Padding(padding: const EdgeInsets.only(top: 6), child: Text('live.meet_poll_answered'.tr(), style: const TextStyle(fontSize: 12, color: Colors.black54))),
                          ]),
                        ),
                      ),
                  ]),
      ),
    );
  }

  Widget _option(LivePoll poll, int i) {
    final mine = poll.myAnswer == i;
    final count = poll.counts?[i] ?? 0;
    final pct = (poll.total ?? 0) > 0 ? count / poll.total! : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: InkWell(
        onTap: poll.isOpen ? () => _answer(poll, i) : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            border: Border.all(color: mine ? Colors.blue : Colors.grey.shade300),
            borderRadius: BorderRadius.circular(10),
            color: mine ? Colors.blue.shade50 : null,
          ),
          child: Stack(children: [
            if (poll.counts != null) Positioned.fill(child: FractionallySizedBox(alignment: AlignmentDirectional.centerStart, widthFactor: pct, child: Container(color: Colors.blue.shade100))),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Row(children: [
                if (mine) const Icon(Icons.check, size: 16, color: Colors.blue),
                Expanded(child: Text(poll.options[i])),
                if (poll.counts != null) Text('$count · ${(pct * 100).round()}%', style: const TextStyle(fontSize: 12)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
