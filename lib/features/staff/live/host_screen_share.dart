import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show Helper;
import 'package:livekit_client/livekit_client.dart';

/// The teacher's screen share from the app.
///
/// * Android: the user allows the capture (MediaProjection), then a
///   foreground service of type "mediaProjection" runs while sharing
///   (`ScreenShareService.kt`), as Android requires; the whole screen is sent.
/// * iPhone / iPad: either the whole device (the ScreenShare broadcast
///   extension, iOS asks to start the broadcast), or only the app's own
///   screen (in-app capture: the whiteboard and files open inside the app).
///
/// Returns `null` when sharing started, or a message to show.
class HostScreenShare {
  static const _channel = MethodChannel('com.learnoo.screen_share');

  static Future<String?> start(LocalParticipant participant, {bool wholeDevice = false}) async {
    try {
      if (Platform.isAndroid) {
        final allowed = await Helper.requestCapturePermission();
        if (!allowed) return 'live.host_share_cancelled'.tr();
        await _channel.invokeMethod('start', {
          'title': 'live.host_share_notification_title'.tr(),
          'text': 'live.host_share_notification_text'.tr(),
          'channel': 'live.host_share_channel'.tr(),
        });
        await participant.setScreenShareEnabled(true, captureScreenAudio: false);
      } else {
        await participant.setScreenShareEnabled(
          true,
          screenShareCaptureOptions: ScreenShareCaptureOptions(useiOSBroadcastExtension: wholeDevice, maxFrameRate: 15),
        );
      }
      return null;
    } catch (_) {
      await stop(participant);
      return 'live.host_share_failed'.tr();
    }
  }

  static Future<void> stop(LocalParticipant participant) async {
    try {
      await participant.setScreenShareEnabled(false);
    } catch (_) {}
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('stop');
      } catch (_) {}
    }
  }
}
