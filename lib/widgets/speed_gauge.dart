import 'dart:math';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class SpeedGauge extends StatelessWidget {
  final double? currentSpeedMbps;
  final double maxSpeed;
  final String statusText;
  final double size;

  const SpeedGauge({
    super.key,
    required this.currentSpeedMbps,
    this.maxSpeed = 100.0,
    this.statusText = 'Ready',
    this.size = 180.0,
  });

  double get _effectiveMaxSpeed {
    final speed = currentSpeedMbps ?? 0;
    if (speed > 500) return 1000.0;
    if (speed > 250) return 500.0;
    if (speed > 80) return 300.0;
    return maxSpeed;
  }

  @override
  Widget build(BuildContext context) {
    final progress =
        ((currentSpeedMbps ?? 0) / _effectiveMaxSpeed).clamp(0.0, 1.0);

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(size, size),
            painter: _GaugePainter(progress: progress),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                currentSpeedMbps?.toStringAsFixed(1) ?? '--',
                style: const TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                  letterSpacing: -1.0,
                ),
              ),
              const Text(
                'Mbps',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryBlue,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.border, width: 0.8),
                ),
                child: Text(
                  statusText,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  final double progress;

  _GaugePainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width / 2) - 12;
    const strokeWidth = 10.0;

    // We use a 260-degree sweep arc centered at bottom
    const startAngle = 140 * (pi / 180);
    const sweepAngle = 260 * (pi / 180);

    // Background track
    final bgPaint = Paint()
      ..color = AppTheme.borderLight
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepAngle,
      false,
      bgPaint,
    );

    // Active progress arc
    if (progress > 0) {
      final activePaint = Paint()
        ..shader = const LinearGradient(
          colors: [
            AppTheme.primaryBlueHover,
            AppTheme.primaryBlue,
            Color(0xFF60A5FA),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius))
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle * progress,
        false,
        activePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GaugePainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
