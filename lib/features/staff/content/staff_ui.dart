import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Small pieces shared by the staff content and exams screens, in the look of
/// the other staff screens (white cards on 0xFFF8FAFC, rounded 16).
const staffBackground = Color(0xFFF8FAFC);
const staffInk = Color(0xFF0F172A);
const staffMuted = Color(0xFF64748B);
const staffBorder = Color(0xFFE2E8F0);

BoxDecoration staffCardDecoration({Color border = staffBorder}) => BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: border),
    );

AppBar staffAppBar(String title, {String? subtitle, List<Widget>? actions}) => AppBar(
      backgroundColor: Colors.white,
      foregroundColor: staffInk,
      elevation: 0,
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        if (subtitle != null && subtitle.isNotEmpty)
          Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: staffMuted)),
      ]),
      actions: actions,
    );

class StaffBadge extends StatelessWidget {
  const StaffBadge(this.label, this.color, {super.key, this.icon});

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 12, color: color), const SizedBox(width: 3)],
          Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold)),
        ]),
      );
}

/// A scrollable list that turns into two columns on tablets and iPads (≥720px).
/// Always scrollable, so a RefreshIndicator around it works when it is short.
Widget staffResponsiveList({
  required int count,
  required Widget Function(int index) item,
  EdgeInsets padding = const EdgeInsets.fromLTRB(16, 12, 16, 96),
  List<Widget> header = const [],
}) {
  return LayoutBuilder(builder: (context, box) {
    final two = box.maxWidth >= 720;
    final rows = two ? (count + 1) ~/ 2 : count;
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: padding,
      itemCount: header.length + rows,
      itemBuilder: (_, i) {
        if (i < header.length) return header[i];
        final r = i - header.length;
        if (!two) return Padding(padding: const EdgeInsets.only(bottom: 12), child: item(r));
        final a = r * 2, b = a + 1;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: item(a)),
            const SizedBox(width: 12),
            Expanded(child: b < count ? item(b) : const SizedBox()),
          ]),
        );
      },
    );
  });
}

/// Error box with retry (inside a scroll view so pull-to-refresh still works).
class StaffErrorView extends StatelessWidget {
  const StaffErrorView({super.key, required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        const SizedBox(height: 100),
        const Icon(Icons.cloud_off, size: 48, color: Color(0xFF94A3B8)),
        const SizedBox(height: 12),
        Padding(padding: const EdgeInsets.all(16), child: Text(message, textAlign: TextAlign.center)),
        Center(child: FilledButton(onPressed: onRetry, child: Text('common.retry'.tr()))),
      ]);
}

class StaffEmptyView extends StatelessWidget {
  const StaffEmptyView({super.key, required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) => ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        const SizedBox(height: 100),
        Icon(icon, size: 56, color: const Color(0xFF94A3B8)),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF475569))),
        ),
      ]);
}

void staffSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Yes / no question; [danger] paints the yes button red.
Future<bool> staffConfirm(BuildContext context, {required String title, required String message, required String yes, bool danger = false}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text('common.cancel'.tr())),
        TextButton(
          onPressed: () => Navigator.pop(c, true),
          child: Text(yes, style: TextStyle(color: danger ? Colors.red : null)),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Asks for one line of text. [required] keeps the save button off while empty.
Future<String?> staffAskText(
  BuildContext context, {
  required String title,
  required String label,
  required String save,
  String initial = '',
  bool required = true,
  int maxLines = 1,
}) {
  return showDialog<String>(
    context: context,
    builder: (c) => _AskTextDialog(title: title, label: label, save: save, initial: initial, required: required, maxLines: maxLines),
  );
}

class _AskTextDialog extends StatefulWidget {
  const _AskTextDialog({required this.title, required this.label, required this.save, required this.initial, required this.required, required this.maxLines});

  final String title;
  final String label;
  final String save;
  final String initial;
  final bool required;
  final int maxLines;

  @override
  State<_AskTextDialog> createState() => _AskTextDialogState();
}

class _AskTextDialogState extends State<_AskTextDialog> {
  late final _ctrl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  bool get _ok => !widget.required || _ctrl.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _ctrl,
          autofocus: true,
          maxLines: widget.maxLines,
          decoration: InputDecoration(labelText: widget.label, border: const OutlineInputBorder()),
          onChanged: (_) => setState(() {}),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('common.cancel'.tr())),
          FilledButton(onPressed: _ok ? () => Navigator.pop(context, _ctrl.text.trim()) : null, child: Text(widget.save)),
        ],
      );
}
