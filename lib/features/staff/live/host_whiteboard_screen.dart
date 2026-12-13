import 'dart:io';
import 'dart:math';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

/// One line drawn on the board, in board coordinates (0..1 on both axes) so
/// it stays in place when the screen turns or resizes.
class _Stroke {
  _Stroke(this.color, this.width, {this.eraser = false});
  final Color color;
  final double width;
  final bool eraser;
  final List<Offset> points = [];
}

/// The teacher's whiteboard in the app. The session's screen share sends
/// this screen to the students (and the recording keeps it), so it works the
/// same on a phone, a tablet and an iPad.
///
/// The teacher can also open pictures or a PDF and write over each page;
/// every page keeps its own writing. Same tools as the website's board.
class HostWhiteboardScreen extends StatefulWidget {
  const HostWhiteboardScreen({super.key, this.pickPdf = pickPdfFromDevice});

  /// Picks a PDF file from the device (Files on iPhone/iPad, storage on Android).
  final Future<String?> Function()? pickPdf;

  static Future<String?> pickPdfFromDevice() async {
    final result = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf']);
    return result?.files.single.path;
  }

  @override
  State<HostWhiteboardScreen> createState() => _HostWhiteboardScreenState();
}

class _HostWhiteboardScreenState extends State<HostWhiteboardScreen> {
  static const _colors = [Color(0xFF0F172A), Color(0xFF2563EB), Color(0xFFDC2626), Color(0xFF16A34A), Color(0xFFF59E0B)];

  /// Strokes per page; page -1 is the blank board.
  final Map<int, List<_Stroke>> _pages = {};
  _Stroke? _current;
  Color _color = _colors.first;
  double _size = 4;
  bool _eraser = false;

  List<File> _images = const [];
  String? _pdfPath;
  int _pdfPages = 0;
  final PdfViewerController _pdf = PdfViewerController();
  int _page = 0;

  bool get _hasFile => _images.isNotEmpty || _pdfPath != null;
  int get _count => _pdfPath != null ? _pdfPages : _images.length;
  int get _key => _hasFile ? _page : -1;
  List<_Stroke> get _strokes => _pages.putIfAbsent(_key, () => []);

  Future<void> _openImages() async {
    final picked = await ImagePicker().pickMultiImage(imageQuality: 90);
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _pdfPath = null;
      _images = picked.map((x) => File(x.path)).toList();
      _page = 0;
      _pages.removeWhere((k, _) => k >= 0);
    });
  }

  Future<void> _openPdf() async {
    final path = await widget.pickPdf?.call();
    if (path == null || !mounted) return;
    setState(() {
      _images = const [];
      _pdfPath = path;
      _pdfPages = 0;
      _page = 0;
      _pages.removeWhere((k, _) => k >= 0);
    });
  }

  void _closeFile() => setState(() {
        _images = const [];
        _pdfPath = null;
        _page = 0;
      });

  void _goTo(int page) {
    if (page < 0 || page >= _count) return;
    setState(() => _page = page);
    if (_pdfPath != null) _pdf.jumpToPage(page + 1);
  }

  void _openFileMenu() {
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.image_outlined),
            title: Text('live.host_board_images'.tr()),
            onTap: () {
              Navigator.pop(c);
              _openImages();
            },
          ),
          if (widget.pickPdf != null)
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: Text('live.host_board_pdf'.tr()),
              subtitle: Text('live.host_board_pdf_hint'.tr()),
              onTap: () {
                Navigator.pop(c);
                _openPdf();
              },
            ),
        ]),
      ),
    );
  }

  // ----- drawing -----

  Offset _norm(Offset local, Size size) => Offset(local.dx / size.width, local.dy / size.height);

  void _start(Offset p, Size size) {
    _current = _Stroke(_color, _eraser ? _size * 6 : _size, eraser: _eraser)..points.add(_norm(p, size));
    setState(() {});
  }

  void _move(Offset p, Size size) {
    if (_current == null) return;
    setState(() => _current!.points.add(_norm(p, size)));
  }

  void _end(Size size) {
    final stroke = _current;
    if (stroke == null) return;
    _current = null;
    setState(() {
      if (stroke.eraser) {
        // Removes the writing it passes over (whole lines), never the page under it.
        final scale = size.width / 1000; // line widths are in thousandths of the board's width
        final reach = stroke.width * scale / 2;
        _strokes.removeWhere((s) => s.points.any((a) => stroke.points.any((b) {
              final dx = (a.dx - b.dx) * size.width, dy = (a.dy - b.dy) * size.height;
              return sqrt(dx * dx + dy * dy) <= reach + s.width * scale / 2;
            })));
      } else {
        _strokes.add(stroke);
      }
    });
  }

  Widget _background() {
    if (_pdfPath != null) {
      return IgnorePointer(
        child: SfPdfViewer.file(
          File(_pdfPath!),
          controller: _pdf,
          pageLayoutMode: PdfPageLayoutMode.single,
          canShowScrollHead: false,
          canShowScrollStatus: false,
          canShowPaginationDialog: false,
          enableDoubleTapZooming: false,
          onDocumentLoaded: (d) => setState(() => _pdfPages = d.document.pages.count),
        ),
      );
    }
    if (_images.isNotEmpty) return Image.file(_images[_page], fit: BoxFit.contain);
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final tool = <Widget>[
      _toolButton(Icons.edit, 'live.host_board_pen'.tr(), () => setState(() => _eraser = false), selected: !_eraser),
      _toolButton(Icons.auto_fix_normal, 'live.host_board_eraser'.tr(), () => setState(() => _eraser = true), selected: _eraser),
      for (final c in _colors)
        GestureDetector(
          onTap: () => setState(() {
            _color = c;
            _eraser = false;
          }),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: c,
              shape: BoxShape.circle,
              border: Border.all(color: _color == c && !_eraser ? Colors.blue : Colors.white, width: 3),
            ),
          ),
        ),
      SizedBox(
        width: 110,
        child: Slider(value: _size, min: 2, max: 14, onChanged: (v) => setState(() => _size = v)),
      ),
      _toolButton(Icons.undo, 'live.host_board_undo'.tr(), _strokes.isEmpty ? null : () => setState(() => _strokes.removeLast())),
      _toolButton(Icons.delete_outline, 'live.host_board_clear'.tr(), () => setState(() => _pages[_key] = [])),
      const SizedBox(width: 8),
      FilledButton.icon(
        onPressed: _openFileMenu,
        icon: const Icon(Icons.upload_file, size: 18),
        label: Text('live.host_board_open_file'.tr()),
      ),
      if (_hasFile) ...[
        _toolButton(Icons.chevron_left, 'live.host_board_prev'.tr(), _page > 0 ? () => _goTo(_page - 1) : null),
        Text(' ${_page + 1} / ${max(_count, 1)} ', style: const TextStyle(fontWeight: FontWeight.bold)),
        _toolButton(Icons.chevron_right, 'live.host_board_next'.tr(), _page + 1 < _count ? () => _goTo(_page + 1) : null),
        _toolButton(Icons.close, 'live.host_board_close_file'.tr(), _closeFile),
      ],
    ];

    return Scaffold(
      backgroundColor: const Color(0xFF1E293B),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        title: Text('live.host_board_title'.tr()),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('live.host_board_done'.tr())),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Container(
            color: Colors.white,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              // LTR so the page arrows read in order in Arabic too.
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), child: Row(children: tool)),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Container(
                  margin: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                  clipBehavior: Clip.antiAlias,
                  child: LayoutBuilder(builder: (context, box) {
                    final size = Size(box.maxWidth, box.maxHeight);
                    return GestureDetector(
                      onPanStart: (d) => _start(d.localPosition, size),
                      onPanUpdate: (d) => _move(d.localPosition, size),
                      onPanEnd: (_) => _end(size),
                      onTapDown: (d) => _start(d.localPosition, size),
                      onTapUp: (_) => _end(size),
                      child: Stack(children: [
                        Positioned.fill(child: _background()),
                        Positioned.fill(
                          child: CustomPaint(painter: _BoardPainter([..._strokes, if (_current != null) _current!])),
                        ),
                      ]),
                    );
                  }),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _toolButton(IconData icon, String tip, VoidCallback? onTap, {bool selected = false}) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        style: IconButton.styleFrom(backgroundColor: selected ? const Color(0xFFDBEAFE) : null),
        icon: Icon(icon),
      );
}

class _BoardPainter extends CustomPainter {
  _BoardPainter(this.strokes);
  final List<_Stroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      final paint = Paint()
        ..color = s.eraser ? const Color(0x7394A3B8) : s.color
        ..strokeWidth = s.width * size.width / 1000
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final pts = s.points.map((p) => Offset(p.dx * size.width, p.dy * size.height)).toList();
      if (pts.length == 1) {
        canvas.drawCircle(pts.first, paint.strokeWidth / 2, paint..style = PaintingStyle.fill);
        continue;
      }
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BoardPainter oldDelegate) => true;
}
