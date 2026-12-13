import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';

/// Small pieces shared by the staff students / devices / codes /
/// subscription screens, in the look of the staff live screens.
class StaffUi {
  StaffUi._();

  static const background = Color(0xFFF8FAFC);
  static const border = Color(0xFFE2E8F0);
  static const ink = Color(0xFF0F172A);
  static const muted = Color(0xFF64748B);
  static const faint = Color(0xFF94A3B8);

  static AppBar appBar(String title, {List<Widget>? actions, PreferredSizeWidget? bottom}) => AppBar(
        backgroundColor: Colors.white,
        foregroundColor: ink,
        elevation: 0,
        title: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        actions: actions,
        bottom: bottom,
      );

  static BoxDecoration card({Color? borderColor}) => BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor ?? border),
      );

  /// Columns for a list of cards: two on tablets and iPads.
  static int columns(double width) => width >= 720 ? 2 : 1;

  /// Scrollable (so pull-to-refresh works) error with a retry button.
  static Widget error(String message, VoidCallback onRetry) => ListView(children: [
        const SizedBox(height: 120),
        const Icon(Icons.cloud_off, size: 48, color: faint),
        const SizedBox(height: 12),
        Padding(padding: const EdgeInsets.all(16), child: Text(message, textAlign: TextAlign.center)),
        Center(child: FilledButton(onPressed: onRetry, child: Text('common.retry'.tr()))),
      ]);

  static Widget empty(IconData icon, String message) => ListView(children: [
        const SizedBox(height: 120),
        Icon(icon, size: 56, color: faint),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF475569))),
        ),
      ]);

  static Widget badge(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
        child: Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold)),
      );

  /// Yes / no dialog; [danger] paints the confirm button red.
  static Future<bool> confirm(BuildContext context, {required String title, required String message, required String confirmLabel, bool danger = false}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text('common.cancel'.tr())),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(confirmLabel, style: TextStyle(color: danger ? Colors.red : null, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    return ok == true;
  }

  static void snack(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  static String date(BuildContext context, DateTime? value) =>
      value == null ? '—' : DateFormat('d MMM y • h:mm a', context.locale.languageCode).format(value.toLocal());

  /// Label / value row inside a card.
  static Widget row(String label, String? value, {bool ltr = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 110, child: Text(label, style: const TextStyle(fontSize: 13, color: muted))),
          Expanded(
            child: ltr && value != null
                ? Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: ink)),
                    ),
                  )
                : Text(value ?? '—', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: ink)),
          ),
        ]),
      );

  static Widget section(String title, {required List<Widget> children, Widget? trailing}) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: card(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: ink))),
            ?trailing,
          ]),
          const SizedBox(height: 8),
          ...children,
        ]),
      );
}
