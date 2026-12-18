import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const skyBlue = Color(0xFF036FA6);

/// Also used on the welcome screen. Coordinates match the native launch assets.
class NearChatMark extends StatelessWidget {
  const NearChatMark({super.key, this.size = 112, this.onBlue = true});
  final double size;
  final bool onBlue;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _MarkPainter(onBlue)),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.onBlue);
  final bool onBlue;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 112, size.height / 112);
    final rear = Path()
      ..moveTo(37, 43)
      ..lineTo(87, 43)
      ..cubicTo(100, 43, 107, 51, 107, 63)
      ..lineTo(107, 74)
      ..quadraticBezierTo(107, 83, 101, 89)
      ..lineTo(103, 100)
      ..quadraticBezierTo(104, 105, 99, 103)
      ..lineTo(82, 95)
      ..lineTo(55, 95)
      ..quadraticBezierTo(37, 95, 37, 77)
      ..close();
    final front = Path()
      ..moveTo(31, 9)
      ..lineTo(64, 9)
      ..cubicTo(80, 9, 90, 20, 90, 36)
      ..lineTo(90, 44)
      ..cubicTo(90, 60, 80, 71, 64, 71)
      ..lineTo(36, 71)
      ..lineTo(15, 82)
      ..quadraticBezierTo(9, 85, 10, 79)
      ..lineTo(13, 64)
      ..quadraticBezierTo(5, 56, 5, 44)
      ..lineTo(5, 36)
      ..cubicTo(5, 20, 15, 9, 31, 9)
      ..close();
    canvas.drawPath(rear, Paint()..color = const Color(0xFF69DDFF));
    canvas.drawPath(front, Paint()..color = onBlue ? Colors.white : skyBlue);
    final dot = Paint()..color = onBlue ? skyBlue : Colors.white;
    for (final x in [30.5, 47.5, 64.5]) {
      canvas.drawCircle(Offset(x, 40), 5, dot);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => onBlue != oldDelegate.onBlue;
}

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key, this.progress = 1});
  final double progress;

  @override
  Widget build(BuildContext context) {
    final t = Curves.easeOutCubic.transform((progress * 2.3).clamp(0.0, 1.0));
    final label = Curves.easeOut.transform(
      ((progress - .10) * 2.7).clamp(0.0, 1.0),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: const Color(0xFF034E83),
      ),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF088AC0), skyBlue, Color(0xFF034E83)],
            stops: [0, .48, 1],
          ),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxHeight < 440;
            final rise = (compact ? 33.0 : 45.0) * t;
            final size = compact ? 82.0 : 112.0;
            return Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(painter: _Ripples(progress, compact)),
                Center(
                  child: Transform.translate(
                    offset: Offset(0, -rise),
                    child: NearChatMark(size: size),
                  ),
                ),
                Positioned(
                  top:
                      box.maxHeight / 2 +
                      size / 2 +
                      13 -
                      rise +
                      10 * (1 - label),
                  left: 16,
                  right: 16,
                  child: Opacity(
                    opacity: label,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Bluetooth Chat',
                        style: TextStyle(
                          fontSize: compact ? 32 : 40,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -1.4,
                          height: 1.1,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
                if (box.maxHeight >= 440)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      top: false,
                      minimum: const EdgeInsets.only(bottom: 38),
                      child: Opacity(
                        opacity: label,
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.bluetooth_rounded,
                              size: 19,
                              color: Color(0xFFA5ECFF),
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Offline messaging',
                              style: TextStyle(
                                color: Color(0xFFE3F7FF),
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                letterSpacing: .2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Ripples extends CustomPainter {
  const _Ripples(this.progress, this.compact);
  final double progress;
  final bool compact;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final t = Curves.easeOutCubic.transform(progress);
    final scale = compact ? .72 : 1.0;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (final (i, radius) in [118.0, 166.0, 226.0, 292.0].indexed) {
      final r = radius * scale * (.68 + .32 * t);
      ring.color = Colors.white.withValues(alpha: (.18 - i * .035) * t);
      canvas.drawCircle(center, r, ring);
      if (i == 1 || i == 2) {
        final angle = (i == 1 ? -.74 : 3.83) + .13 * t;
        canvas.drawCircle(
          center + Offset(math.cos(angle), math.sin(angle)) * r,
          i == 1 ? 4 : 3,
          Paint()..color = const Color(0xFF91E8FF).withValues(alpha: .85 * t),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Ripples old) =>
      old.progress != progress || old.compact != compact;
}
