import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';

/// The platform's countdown (`CountdownTiles.tsx`): one small tile per unit
/// (days, hours, minutes, seconds) with its label under the number and coral
/// separators. Days only show when at least one day is left. [compact] is the
/// smaller version for buttons and lists.
class CountdownTiles extends StatelessWidget {
  const CountdownTiles({
    super.key,
    required this.remaining,
    this.compact = false,
  });

  final Duration remaining;
  final bool compact;

  static const Color _number = Color(0xFF1F33C4);
  static const Color _label = Color(0xFF64748B);
  static const Color _separator = Color(0xFFE8766A);

  @override
  Widget build(BuildContext context) {
    final total = remaining.isNegative ? 0 : remaining.inSeconds;
    String pad(int n) => n.toString().padLeft(2, '0');
    final days = total ~/ 86400;
    final units = <(String, String)>[
      if (days > 0) ('$days', 'countdown.days'.tr()),
      (pad((total % 86400) ~/ 3600), 'countdown.hours'.tr()),
      (pad((total % 3600) ~/ 60), 'countdown.minutes'.tr()),
      (pad(total % 60), 'countdown.seconds'.tr()),
    ];
    final gap = compact ? 4.0 : 6.0;

    return Semantics(
      label: 'countdown.label'.tr(),
      liveRegion: false,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < units.length; i++) ...[
              if (i > 0)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: gap / 2),
                  child: Text(
                    ':',
                    style: TextStyle(
                      color: _separator,
                      fontWeight: FontWeight.w900,
                      fontSize: compact ? 12 : 14,
                    ),
                  ),
                ),
              Container(
                constraints: BoxConstraints(minWidth: compact ? 32 : 44),
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 4 : 6,
                  vertical: compact ? 3 : 5,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFFEEF1FF), Color(0xFFE2E8FF)],
                  ),
                  border: Border.all(
                    color: const Color(0xFF2D46E8).withValues(alpha: 0.15),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      units[i].$1,
                      style: TextStyle(
                        color: _number,
                        fontWeight: FontWeight.w800,
                        height: 1,
                        fontSize: compact ? 12.5 : 15,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      units[i].$2,
                      maxLines: 1,
                      style: TextStyle(
                        color: _label,
                        fontWeight: FontWeight.w600,
                        height: 1,
                        fontSize: compact ? 8.5 : 9.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
