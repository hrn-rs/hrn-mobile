import 'package:material_ui/material_ui.dart';

import '../core/theme/tokens.dart';

/// The hrn-rs H3 mux-bus mark. Above 28 px it uses the avatar geometry, below that the
/// desk's 16 px titlebar geometry, which keeps the strokes on whole pixels.
class HrnMark extends StatelessWidget {
  const HrnMark({super.key, this.size = 32, this.hole});

  final double size;

  /// Fill inside the hollow middle node; the surface the mark sits on.
  final Color? hole;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(size),
        painter: _MarkPainter(ink: t.ink, hole: hole ?? t.card, small: size < 28),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter({required this.ink, required this.hole, required this.small});

  final Color ink;
  final Color hole;
  final bool small;

  static const accent = Color(0xFF8E97E6);

  @override
  void paint(Canvas canvas, Size size) => small ? _small(canvas, size) : _large(canvas, size);

  void _large(Canvas canvas, Size size) {
    // Avatar viewBox 512, cropped to the glyph: 316 units square starting at (100, 98).
    final s = size.width / 316;
    canvas.save();
    canvas.scale(s);
    canvas.translate(-100, -98);
    final bus = Paint()
      ..color = ink.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 26
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(126, 144), const Offset(324, 144), bus);
    canvas.drawLine(const Offset(126, 256), const Offset(386, 256), bus);
    canvas.drawLine(const Offset(126, 368), const Offset(324, 368), bus);
    final bright = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 26
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(126, 144)
      ..lineTo(228, 144)
      ..lineTo(272, 256)
      ..moveTo(126, 368)
      ..lineTo(228, 368)
      ..lineTo(272, 256)
      ..moveTo(272, 256)
      ..lineTo(386, 256);
    canvas.drawPath(path, bright);
    final fill = Paint()..color = ink;
    canvas.drawCircle(const Offset(126, 144), 24, fill);
    canvas.drawCircle(const Offset(126, 256), 24, Paint()..color = hole);
    canvas.drawCircle(
      const Offset(126, 256),
      24,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14,
    );
    canvas.drawCircle(const Offset(126, 368), 24, Paint()..color = accent);
    canvas.drawCircle(const Offset(386, 256), 28, fill);
    canvas.restore();
  }

  void _small(Canvas canvas, Size size) {
    final s = size.width / 16;
    canvas.save();
    canvas.scale(s);
    final bus = Paint()
      ..color = ink.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawLine(const Offset(7, 3), const Offset(11, 3), bus);
    canvas.drawLine(const Offset(4.5, 8), const Offset(9, 8), bus);
    canvas.drawLine(const Offset(7, 13), const Offset(11, 13), bus);
    final bright = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(2, 3)
      ..lineTo(7, 3)
      ..lineTo(9, 8)
      ..moveTo(2, 13)
      ..lineTo(7, 13)
      ..lineTo(9, 8)
      ..moveTo(9, 8)
      ..lineTo(14, 8);
    canvas.drawPath(path, bright);
    final fill = Paint()..color = ink;
    canvas.drawCircle(const Offset(2, 3), 2, fill);
    canvas.drawCircle(
      const Offset(2.25, 8),
      1.6,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3,
    );
    canvas.drawCircle(const Offset(2, 13), 2, Paint()..color = accent);
    canvas.drawCircle(const Offset(13.75, 8), 2.25, fill);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.ink != ink || old.hole != hole || old.small != small;
}

/// The mark on a lifted tile, for the pair screen and the drawer header.
class MarkTile extends StatelessWidget {
  const MarkTile({super.key, this.size = 56});

  final double size;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final radius = size * 0.26;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: t.floatShadow,
        gradient: t.isDark
            ? const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF181A21), Color(0xFF0F1014)],
              )
            : null,
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: t.isDark ? t.borderStrong : t.border),
      ),
      alignment: Alignment.center,
      child: HrnMark(size: size * 0.56, hole: t.isDark ? const Color(0xFF14161C) : t.card),
    );
  }
}
