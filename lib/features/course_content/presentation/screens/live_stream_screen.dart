import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:jitsi_meet_flutter_sdk/jitsi_meet_flutter_sdk.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../auth/data/auth_repository.dart';
import '../../../auth/domain/student_profile.dart';
import '../../data/live_room_repository.dart';
import '../../data/models/live_room.dart';
import '../../domain/live_meeting_config.dart';
import 'live_stream_webview_screen.dart';

/// Entry point for a live session.
///
/// A host keeps the native Jitsi SDK window. A student is sent to
/// [LiveStreamWebViewScreen], which embeds the same conference through the
/// Jitsi external API so the app can lay a view-only shield over the stage
/// while the host's whiteboard is open — impossible over the native window,
/// which runs in its own activity/view controller.
class LiveStreamScreen extends StatelessWidget {
  const LiveStreamScreen({
    super.key,
    required this.liveRoom,
    this.isHost = false,
  });

  final LiveRoom liveRoom;

  /// Reserved for instructor builds; students are always viewers.
  final bool isHost;

  @override
  Widget build(BuildContext context) {
    if (isHost) {
      return NativeLiveStreamScreen(liveRoom: liveRoom, isHost: true);
    }
    return LiveStreamWebViewScreen(liveRoom: liveRoom);
  }
}

/// Live session through the native Jitsi SDK window.
///
/// The web dashboard runs the same conference
/// (`components/student/live-sessions/LiveSessionRoomClient.tsx`) and both
/// clients derive the room name the same way — `learnooroom{id}` — which is
/// what puts them in the same conference.
///
/// Students join muted with the camera off; the instructor drives the session.
/// This path is used by hosts, and as the fallback offered to a student when
/// the WebView meeting cannot start at all.
class NativeLiveStreamScreen extends StatefulWidget {
  const NativeLiveStreamScreen({
    super.key,
    required this.liveRoom,
    this.isHost = false,
  });

  final LiveRoom liveRoom;

  /// Reserved for instructor builds; students are always viewers.
  final bool isHost;

  @override
  State<NativeLiveStreamScreen> createState() => _NativeLiveStreamScreenState();
}

class _NativeLiveStreamScreenState extends State<NativeLiveStreamScreen> {
  final _jitsi = JitsiMeet();
  final _authRepository = AuthRepository();

  bool _isJoining = true;
  bool _hasLeft = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _join());
  }

  Future<void> _join() async {
    setState(() {
      _isJoining = true;
      _error = null;
    });

    try {
      // The Jitsi server only admits people holding a token from the join endpoint.
      final join = await LiveRoomRepository().joinLiveRoom(widget.liveRoom.id);
      final profile = await _loadProfile();
      final chatEnabled = widget.liveRoom.enableChat;

      final options = JitsiMeetConferenceOptions(
        serverURL: join.serverUrl,
        room: join.room,
        token: join.jwt,
        // A student gets exactly the website's student `JitsiMeeting`
        // options (no pre-join screen, Learnoo's whiteboard server).
        configOverrides: widget.isHost
            ? _hostConfigOverrides(chatEnabled)
            : {
                ...LiveMeetingConfig.studentConfigOverwrite(
                  chatEnabled: chatEnabled,
                ),
                'requireDisplayName': false,
              },
        featureFlags: {
          // The native SDK's own switch for the pre-join screen.
          'prejoinpage.enabled': false,
          'invite.enabled': false,
          'meeting-name.enabled': false,
          'live-streaming.enabled': false,
          'recording.enabled': false,
          'kick-out.enabled': false,
          'raise-hand.enabled': true,
          'reactions.enabled': true,
          'chat.enabled': chatEnabled,
          'tile-view.enabled': true,
          'settings.enabled': true,
          'pip.enabled': true,
          'toolbox.alwaysVisible': false,
          // A student must not be able to hand out moderator rights.
          'security-options.enabled': false,
          'lobby-mode.enabled': false,
          'add-people.enabled': false,
          'calendar.enabled': false,
          'call-integration.enabled': false,
        },
        userInfo: JitsiMeetUserInfo(
          displayName: profile?.fullName.isNotEmpty == true
              ? profile!.fullName
              : 'common.student'.tr(),
          email: '',
        ),
      );

      final listener = JitsiMeetEventListener(
        conferenceJoined: (url) {
          if (!mounted) return;
          setState(() => _isJoining = false);
        },
        conferenceTerminated: (url, error) {
          _handleLeave();
        },
        readyToClose: () {
          _handleLeave();
        },
      );

      await _jitsi.join(options, listener);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isJoining = false;
        _error = e.toString();
      });
    }
  }

  /// Reserved for instructor builds: unmuted, no student toolbar.
  Map<String, Object> _hostConfigOverrides(bool chatEnabled) => {
      'startWithAudioMuted': false,
      'startWithVideoMuted': false,
      'disableModeratorIndicator': true,
      'enableEmailInStats': false,
      'prejoinConfig': {'enabled': false},
      'disableDeepLinking': true,
      'disableChat': !chatEnabled,
      'requireDisplayName': false,
      'remoteVideoMenu': {
        'disabled': true,
        'disableKick': true,
        'disableGrantModerator': true,
        'disablePrivateChat': true,
        'disableDemote': true,
      },
      'disableRemoteMute': true,
      'disableKick': true,
      'disableGrantModerator': true,
      'disablePrivateChat': true,
      'disableInviteFunctions': true,
      'hideConferenceSubject': true,
      'hideConferenceTimer': false,
      'participantsPane': {
        'hideModeratorSettingsTab': true,
        'hideMoreActionsButton': true,
        'hideMuteAllButton': true,
      },
      // Students receive the host's whiteboard canvas.
      'whiteboard': {
        'enabled': true,
        'collabServerBaseUrl': LiveMeetingConfig.whiteboardCollabServer,
      },
      // Students knock and wait in the lobby until the host admits them.
      'lobby': {
        'enabled': true,
        'autoKnock': true,
      },
    };

  Future<StudentProfile?> _loadProfile() async {
    try {
      final result = await _authRepository.getProfile();
      if (result['success'] != true) return null;
      final data = result['data'];
      if (data is! Map) return null;
      return StudentProfile.fromData(Map<String, dynamic>.from(data));
    } catch (_) {
      return null;
    }
  }

  /// Jitsi runs in its own activity; once it closes we pop back to the list.
  void _handleLeave() {
    if (_hasLeft) return;
    _hasLeft = true;
    if (!mounted) return;
    Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    if (!_hasLeft) {
      _jitsi.hangUp();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface(context),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          widget.liveRoom.title,
          style: TextStyle(color: AppColors.text(context), fontSize: 16),
        ),
        iconTheme: IconThemeData(color: AppColors.text(context)),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: _error != null
              ? _buildError()
              : (_isJoining ? _buildJoining() : _buildInSession()),
        ),
      ),
    );
  }

  /// Shown behind the Jitsi window once the conference is live, so returning
  /// to the app mid-session offers a way back in rather than a blank spinner.
  Widget _buildInSession() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.podcasts, size: 56, color: AppColors.primaryBlue),
        const SizedBox(height: 16),
        Text(
          'course.live_in_progress'.tr(),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: AppColors.text(context),
          ),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _join,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primaryBlue,
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
          ),
          child: Text('course.rejoin_live'.tr()),
        ),
      ],
    );
  }

  Widget _buildJoining() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(color: AppColors.primaryBlue),
        const SizedBox(height: 24),
        Text(
          'course.joining_live'.tr(),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: AppColors.text(context),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          widget.liveRoom.instructorName,
          style: TextStyle(color: AppColors.subtext(context), fontSize: 13),
        ),
      ],
    );
  }

  Widget _buildError() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.videocam_off_outlined,
            size: 56, color: AppColors.subtext(context)),
        const SizedBox(height: 16),
        Text(
          'course.live_join_failed'.tr(),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: AppColors.text(context),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _error ?? '',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.subtext(context), fontSize: 12),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _join,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primaryBlue,
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
          ),
          child: Text('course.retry'.tr()),
        ),
      ],
    );
  }
}
