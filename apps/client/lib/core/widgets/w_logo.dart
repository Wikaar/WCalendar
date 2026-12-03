import 'package:material_ui/material_ui.dart';

/// The WCalendar mark (design/wcalendar-logo.svg), drawn natively so no SVG
/// dependency is needed.
class WLogo extends StatelessWidget {
  const WLogo({this.size = 32, super.key});

  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'WCalendar',
    image: true,
    child: CustomPaint(size: Size.square(size), painter: _LogoPainter()),
  );
}

class _LogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Source viewBox is 512×512.
    final s = size.width / 512;
    canvas.scale(s);

    final tile = RRect.fromRectAndRadius(
      const Rect.fromLTWH(28, 28, 456, 456),
      const Radius.circular(112),
    );
    canvas.drawRRect(
      tile,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2785F7), Color(0xFF7047E8)],
        ).createShader(tile.outerRect),
    );

    final stroke = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 24
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(112, 132, 288, 270),
          const Radius.circular(42),
        ),
        stroke,
      )
      ..drawLine(const Offset(170, 92), const Offset(170, 170), stroke)
      ..drawLine(const Offset(342, 92), const Offset(342, 170), stroke)
      ..drawLine(const Offset(112, 210), const Offset(400, 210), stroke)
      ..drawPath(
        Path()
          ..moveTo(166, 270)
          ..lineTo(200, 370)
          ..lineTo(256, 294)
          ..lineTo(312, 370)
          ..lineTo(346, 270),
        stroke,
      );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
