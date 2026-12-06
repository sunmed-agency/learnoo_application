import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Tells the student why the lecture stopped while the screen is being
/// recorded or shown on another screen.
///
/// The player is paused and muted for as long as [active] is true (see
/// `CaptureMediaGuard`). Without this notice the video simply would not play,
/// and on Android the app used to close itself instead.
class CaptureBlockedNotice extends StatelessWidget {
  const CaptureBlockedNotice({super.key, required this.active});

  final ValueListenable<bool> active;

  static const Key noticeKey = Key('capture-blocked-notice');

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: active,
      builder: (context, blocked, _) {
        if (!blocked) return const SizedBox.shrink();
        return ColoredBox(
          key: noticeKey,
          color: Colors.black87,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              // The inline player is short; scaling down keeps the text inside.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.videocam_off_rounded,
                        color: Colors.white,
                        size: 36,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'security.capture_blocked_title'.tr(),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'security.capture_blocked_message'.tr(),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
