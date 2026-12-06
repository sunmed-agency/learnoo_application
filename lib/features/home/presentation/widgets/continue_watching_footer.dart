import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../../domain/continue_watching_access.dart';

/// The bottom of the home "continue watching" card: "Continue", or — for a
/// lesson that needs activation or has used its views — the reason and an
/// "Activate lesson" button, or a plain message for a lesson that is not
/// available. Same three cases as the card on the website.
class ContinueWatchingFooter extends StatelessWidget {
  const ContinueWatchingFooter({
    super.key,
    required this.access,
    required this.onContinue,
    required this.onActivate,
  });

  final ContinueWatchingAccess access;
  final VoidCallback onContinue;
  final VoidCallback onActivate;

  static const Color _primary = Color(0xFF2137D6);
  static const Color _muted = Color(0xFF475569);

  ButtonStyle get _buttonStyle => ElevatedButton.styleFrom(
        backgroundColor: _primary,
        foregroundColor: Colors.white,
        minimumSize: const Size(double.infinity, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        elevation: 0,
      );

  @override
  Widget build(BuildContext context) {
    switch (access.action) {
      case ContinueWatchingAction.resume:
        return ElevatedButton(
          onPressed: onContinue,
          style: _buttonStyle,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'common.continue'.tr(),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              const FaIcon(FontAwesomeIcons.play, size: 14),
            ],
          ),
        );
      case ContinueWatchingAction.activate:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(Icons.lock_outline, size: 15, color: _muted),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    (access.messageKey ?? '').tr(),
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.6,
                      color: _muted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ElevatedButton(
              onPressed: onActivate,
              style: _buttonStyle,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const FaIcon(FontAwesomeIcons.key, size: 14),
                  const SizedBox(width: 8),
                  Text(
                    'home.continue_activate_lesson'.tr(),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      case ContinueWatchingAction.unavailable:
        return Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.lock_outline, size: 16, color: _muted),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  (access.messageKey ?? ContinueWatchingAccess.notAvailableKey)
                      .tr(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: _muted,
                  ),
                ),
              ),
            ],
          ),
        );
    }
  }
}
