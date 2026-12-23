import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/app_config.dart';

/// Shared molecular-hexagonal sweat-biosensor emblem used on Splash, Sidebar,
/// Drawer, and About views.
class MicroGluBrandLogo extends StatelessWidget {
  /// Creates a [MicroGluBrandLogo].
  const MicroGluBrandLogo({
    super.key,
    this.size = 44,
    this.borderRadius = 12,
    this.showShadow = false,
  });

  /// Square dimension of the emblem badge.
  final double size;

  /// Rounded corner radius of the outer badge.
  final double borderRadius;

  /// Whether to render a subtle elevation shadow (e.g. on Splash screen).
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            AppConfig.primaryTeal,
            AppConfig.secondaryBlue,
          ],
        ),
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: showShadow
            ? <BoxShadow>[
                BoxShadow(
                  color: AppConfig.primaryTeal.withValues(alpha: 0.20),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      child: CustomPaint(painter: _MicroGluLogoPainter()),
    );
  }
}

class _MicroGluLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final strokePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.width * 0.032).clamp(1.6, 3.6)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final nodePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final hexRadius = size.width * 0.30;
    final hexPoints = <Offset>[];
    for (var i = 0; i < 6; i++) {
      final rad = (-90 + (i * 60)) * math.pi / 180.0;
      hexPoints.add(
        Offset(
          center.dx + hexRadius * math.cos(rad),
          center.dy + hexRadius * math.sin(rad),
        ),
      );
    }

    final hexPath = Path()..moveTo(hexPoints.first.dx, hexPoints.first.dy);
    for (var i = 1; i < hexPoints.length; i++) {
      hexPath.lineTo(hexPoints[i].dx, hexPoints[i].dy);
    }
    hexPath.close();
    canvas.drawPath(hexPath, strokePaint);

    final nodeRadius = (size.width * 0.04).clamp(1.8, 4.6);
    for (var i = 0; i < hexPoints.length; i += 2) {
      canvas.drawCircle(hexPoints[i], nodeRadius, nodePaint);
    }

    final dropScale = size.width / 116.0;
    final dropPath = Path()
      ..moveTo(center.dx, center.dy - 14 * dropScale)
      ..quadraticBezierTo(
        center.dx + 12 * dropScale,
        center.dy + 1 * dropScale,
        center.dx + 10 * dropScale,
        center.dy + 9 * dropScale,
      )
      ..arcToPoint(
        Offset(center.dx - 10 * dropScale, center.dy + 9 * dropScale),
        radius: Radius.circular(10 * dropScale),
        clockwise: true,
      )
      ..quadraticBezierTo(
        center.dx - 12 * dropScale,
        center.dy + 1 * dropScale,
        center.dx,
        center.dy - 14 * dropScale,
      )
      ..close();
    canvas.drawPath(dropPath, nodePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
