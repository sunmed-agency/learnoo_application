import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../core/services/server_watch_session.dart';

/// Drawn over the lecture player (inline and fullscreen), like the website's
/// `ViewMeterOverlay.tsx`:
///
/// * badges with the views left and a countdown to the point where this
///   opening's view counts — shown with the player controls, and always in
///   the last minute before the point;
/// * at the point the video stops and asks: continue (the view counts) or
///   start over (it does not);
/// * a notice when the view was just counted;
/// * when the lesson was left part-way, the question "continue where you
///   stopped?" before it plays, in the same dialog.
///
/// Everything it shows comes from [session], which gets it from the server.
class ViewMeterOverlay extends StatelessWidget {
  const ViewMeterOverlay({
    super.key,
    required this.session,
    required this.controlsVisible,
    this.badgesStartInset = 8,
    this.badgesEndInset = 8,
  });

  final ServerWatchSession session;
  final bool controlsVisible;

  /// Space before the badges at the top-start corner, e.g. to clear the
  /// inline player's back button.
  final double badgesStartInset;

  /// Space after the badges, e.g. to clear a button in the other corner.
  final double badgesEndInset;

  static const Key badgesKey = Key('view-meter-badges');
  static const Key pointDialogKey = Key('view-point-dialog');
  static const Key continueKey = Key('view-point-continue');
  static const Key startOverKey = Key('view-point-start-over');
  static const Key countedNoticeKey = Key('view-counted-notice');
  static const Key resumeDialogKey = Key('view-resume-dialog');
  static const Key resumeContinueKey = Key('view-resume-continue');
  static const Key resumeStartOverKey = Key('view-resume-start-over');

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        if (!session.ready || !session.tracked || session.stopped) {
          return const SizedBox.shrink();
        }
        final lastMinute =
            !session.sessionCounted &&
            session.thresholdSeconds > 0 &&
            session.secondsToPoint <= 60 &&
            !session.atPoint;
        return Stack(
          fit: StackFit.expand,
          children: [
            PositionedDirectional(
              top: 8,
              start: badgesStartInset,
              end: badgesEndInset,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: controlsVisible || lastMinute ? 1 : 0,
                  duration: const Duration(milliseconds: 250),
                  child: Align(
                    alignment: AlignmentDirectional.topStart,
                    child: _Badges(session: session, lastMinute: lastMinute),
                  ),
                ),
              ),
            ),
            if (session.countedAt != null)
              Positioned(
                top: 44,
                left: 8,
                right: 8,
                child: _CountedNotice(key: ValueKey(session.countedAt)),
              ),
            if (session.atPoint)
              _ChoiceDialog(
                dialogKey: pointDialogKey,
                continueKey: continueKey,
                startOverKey: startOverKey,
                title: 'course.view_point_title'.tr(),
                warning:
                    (session.isLastView
                            ? 'course.view_point_warning_last'
                            : 'course.view_point_warning')
                        .tr(),
                continueLabel: 'course.view_point_continue'.tr(),
                onContinue: session.continueAndCount,
                onStartOver: session.startOver,
                startOverFirst: false,
              )
            else if (session.resumeOffered)
              // Continue from where the student stopped, or start over. When
              // that place is past the point, continuing counts a view at
              // once: the dialog says so and "start over" is the main button.
              _ChoiceDialog(
                dialogKey: resumeDialogKey,
                continueKey: resumeContinueKey,
                startOverKey: resumeStartOverKey,
                title: 'course.resume_title'.tr(),
                body: 'course.resume_body'.tr(
                  args: [_clock(session.resumeSeconds)],
                ),
                warning: session.resumeCounts
                    ? 'course.resume_warning_counts'.tr()
                    : null,
                continueLabel:
                    (session.resumeCounts
                            ? 'course.resume_continue_counts'
                            : 'course.resume_continue')
                        .tr(),
                onContinue: () =>
                    session.answerResume(continueFromSaved: true),
                onStartOver: () =>
                    session.answerResume(continueFromSaved: false),
                startOverFirst: session.resumeCounts,
              ),
          ],
        );
      },
    );
  }
}

String _clock(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}

class _Badges extends StatelessWidget {
  const _Badges({required this.session, required this.lastMinute});

  final ServerWatchSession session;
  final bool lastMinute;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      key: ViewMeterOverlay.badgesKey,
      spacing: 6,
      runSpacing: 6,
      children: [
        if (session.limit > 0)
          _Badge(
            icon: Icons.visibility_outlined,
            color: Colors.black54,
            text: 'course.view_meter_views_left'.tr(
              args: ['${session.remaining ?? 0}', '${session.limit}'],
            ),
          ),
        if (session.sessionCounted)
          _Badge(
            icon: Icons.check_circle_outline,
            color: const Color(0xD92DBC77),
            text: 'course.view_meter_counted'.tr(),
          )
        else if (session.thresholdSeconds > 0)
          _Badge(
            icon: Icons.timer_outlined,
            color: lastMinute ? const Color(0xE6D97706) : Colors.black54,
            text:
                '${'course.view_meter_counts_in'.tr()} ${_clock(session.secondsToPoint)}',
          ),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A choice over the stopped video: continue or start over. Used at the
/// counting point and for "continue where you stopped?" (the website's
/// `ChoiceDialog`), so both look the same.
class _ChoiceDialog extends StatelessWidget {
  const _ChoiceDialog({
    required this.dialogKey,
    required this.continueKey,
    required this.startOverKey,
    required this.title,
    required this.continueLabel,
    required this.onContinue,
    required this.onStartOver,
    required this.startOverFirst,
    this.body,
    this.warning,
  });

  final Key dialogKey;
  final Key continueKey;
  final Key startOverKey;
  final String title;

  /// A plain line under the title, e.g. where the student stopped.
  final String? body;

  /// The highlighted warning; left out when continuing costs nothing.
  final String? warning;
  final String continueLabel;
  final VoidCallback onContinue;
  final VoidCallback onStartOver;

  /// Makes "start over" the main (filled) button: continuing counts a view.
  final bool startOverFirst;

  static const TextStyle _buttonText = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w700,
  );

  Widget _button({
    required Key key,
    required bool primary,
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    if (primary) {
      return FilledButton.icon(
        key: key,
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF2137D6),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 13),
          textStyle: _buttonText,
        ),
        icon: Icon(icon, size: 18),
        label: Text(label),
      );
    }
    return OutlinedButton.icon(
      key: key,
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFF0F172A),
        side: const BorderSide(color: Color(0xFF475569), width: 1.5),
        padding: const EdgeInsets.symmetric(vertical: 13),
        textStyle: _buttonText,
      ),
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Blocks taps on the player underneath while the choice is open.
        // Dark enough for the card to stand out over a bright frame.
        const ModalBarrier(color: Color(0xCC000000), dismissible: false),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(12),
            // The inline player is short; scaling down keeps the whole card.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Container(
                key: dialogKey,
                width: 320,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFF59E0B), width: 2),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    if (body != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        body!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF334155),
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                    if (warning != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFF59E0B)),
                        ),
                        child: Text(
                          warning!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 14,
                            height: 1.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF78350F),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    _button(
                      key: continueKey,
                      primary: !startOverFirst,
                      icon: Icons.play_circle_outline,
                      label: continueLabel,
                      onPressed: onContinue,
                    ),
                    const SizedBox(height: 8),
                    _button(
                      key: startOverKey,
                      primary: startOverFirst,
                      icon: Icons.replay,
                      label: 'course.view_point_start_over'.tr(),
                      onPressed: onStartOver,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Shown when this opening's view was just counted; closes after a while or
/// on tap.
class _CountedNotice extends StatefulWidget {
  const _CountedNotice({super.key});

  @override
  State<_CountedNotice> createState() => _CountedNoticeState();
}

class _CountedNoticeState extends State<_CountedNotice> {
  bool _open = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 15), _close);
  }

  void _close() {
    if (mounted) setState(() => _open = false);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_open) return const SizedBox.shrink();
    return Center(
      child: GestureDetector(
        onTap: _close,
        child: Container(
          key: ViewMeterOverlay.countedNoticeKey,
          constraints: const BoxConstraints(maxWidth: 480),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xF22DBC77),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.check_circle, size: 18, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${'course.view_counted_title'.tr()} ',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(text: 'course.view_counted_body'.tr()),
                    ],
                  ),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.close, size: 18, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}
