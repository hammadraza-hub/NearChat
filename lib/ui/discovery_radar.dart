import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'splash.dart';

/// The sweep shows activity. Markers count discovered chats and do not
/// represent a device's physical position, direction or signal strength.
class DiscoveryRadar extends StatefulWidget {
  const DiscoveryRadar({
    super.key,
    required this.count,
    required this.scanning,
  });

  final int count;
  final bool scanning;

  @override
  State<DiscoveryRadar> createState() => _DiscoveryRadarState();
}

class _DiscoveryRadarState extends State<DiscoveryRadar>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  void _sync() {
    final animate = widget.scanning && !MediaQuery.disableAnimationsOf(context);
    if (animate && !_sweep.isAnimating) {
      _sweep.repeat();
    } else if (!animate && _sweep.isAnimating) {
      _sweep.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(DiscoveryRadar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scanning != widget.scanning) _sync();
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final edge = (MediaQuery.sizeOf(context).height * .29).clamp(164.0, 238.0);
    return Center(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: SizedBox.square(
            dimension: edge,
            child: CustomPaint(
              painter: _RadarPainter(
                _sweep,
                dark,
                widget.count,
                widget.scanning,
              ),
              child: Center(
                child: Container(
                  width: edge * .22,
                  height: edge * .22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: skyBlue,
                    border: Border.all(
                      color: dark ? const Color(0xff91e4ff) : Colors.white,
                      width: 2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: skyBlue.withValues(alpha: .24),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.bluetooth_rounded,
                    color: Colors.white,
                    size: edge * .14,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter(this.sweep, this.dark, this.count, this.scanning)
    : super(repaint: sweep);

  final Animation<double> sweep;
  final bool dark, scanning;
  final int count;

  @override
  void paint(Canvas canvas, Size size) {
    const turn = math.pi * 2;
    final center = size.center(Offset.zero);
    final r = size.shortestSide * .45;
    final blue = dark ? const Color(0xff58d6ff) : skyBlue;
    final beam = dark ? const Color(0xff4adfff) : const Color(0xff0094d8);
    final bounds = Rect.fromCircle(center: center, radius: r);
    final phase = sweep.value;
    final angle = turn * phase - math.pi / 2;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final fill = Paint();
    canvas.drawCircle(
      center,
      r,
      fill..color = beam.withValues(alpha: dark ? .10 : .065),
    );
    line.color = blue.withValues(alpha: .15);
    for (var i = 0; i < 4; i++) {
      final spoke = Offset.fromDirection(i * turn / 8, r);
      canvas.drawLine(center - spoke, center + spoke, line);
    }
    for (final fraction in [.42, .7, 1.0]) {
      line.color = blue.withValues(alpha: fraction == 1 ? .40 : .23);
      canvas.drawCircle(center, r * fraction, line);
    }
    for (int i = 0; i < 60; i++) {
      final major = i % 5 == 0;
      line
        ..strokeWidth = major ? 1.6 : 1
        ..color = blue.withValues(alpha: major ? .65 : .26);
      canvas.drawLine(
        center + Offset.fromDirection(i * turn / 60, r + 3),
        center + Offset.fromDirection(i * turn / 60, r + (major ? 9 : 6)),
        line,
      );
    }
    if (scanning) {
      for (final offset in [0.0, .5]) {
        final pulse = (phase + offset) % 1;
        line
          ..strokeWidth = 1.6
          ..color = beam.withValues(alpha: .40 * (1 - pulse));
        canvas.drawCircle(center, r * (.24 + pulse * .76), line);
      }
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(angle);
      final wedge = Paint()
        ..shader = SweepGradient(
          colors: [
            beam.withValues(alpha: 0),
            beam.withValues(alpha: 0),
            beam.withValues(alpha: .14),
            beam.withValues(alpha: .57),
          ],
          stops: const [0, .70, .88, 1],
        ).createShader(bounds.shift(-center));
      canvas.drawCircle(Offset.zero, r, wedge);
      line
        ..color = beam
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset.zero, Offset(r, 0), line);
      canvas.drawCircle(Offset(r, 0), 3.2, fill..color = beam);
      canvas.restore();
    }
    for (int i = 0; i < math.min(count, 24); i++) {
      final bearing = i * 2.39996 - .68;
      final point =
          center +
          Offset.fromDirection(bearing, r * (.54 + .29 * ((i * 7) % 11) / 10));
      final age = ((angle - bearing) % turn) / turn;
      final glow = scanning ? math.pow(1 - age, 4).toDouble() : 0.0;
      const teal = Color(0xff008c75);
      canvas.drawCircle(
        point,
        9 + 5 * glow,
        fill..color = teal.withValues(alpha: .18 + glow * .18),
      );
      canvas.drawCircle(point, 6, fill..color = Colors.white);
      canvas.drawCircle(point, 4.4, fill..color = teal);
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) =>
      old.sweep != sweep ||
      old.dark != dark ||
      old.count != count ||
      old.scanning != scanning;
}
