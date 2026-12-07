import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class TelemetryBadge extends StatelessWidget {
  final IconData? icon;
  final String label;
  final String value;
  final Color? color;
  final Color? bgColor;

  const TelemetryBadge({
    super.key,
    this.icon,
    required this.label,
    required this.value,
    this.color,
    this.bgColor,
  });

  @override
  Widget build(BuildContext context) {
    final themeColor = color ?? AppTheme.primaryBlue;
    final bg = bgColor ?? themeColor.withValues(alpha: 0.08);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: themeColor.withValues(alpha: 0.2), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 12, color: themeColor),
                const SizedBox(width: 4),
              ],
              Text(
                label.toUpperCase(),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: themeColor,
              letterSpacing: -0.2,
            ),
          ),
        ],
      ),
    );
  }
}

class StatusBadge extends StatelessWidget {
  final String status; // "PASS" | "FAIL" | "PENDING"
  final double fontSize;

  const StatusBadge({
    super.key,
    required this.status,
    this.fontSize = 11,
  });

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color text;
    Color border;

    if (status.toUpperCase() == 'PASS') {
      bg = AppTheme.successGreenLight;
      text = AppTheme.successGreen;
      border = AppTheme.successGreen.withValues(alpha: 0.3);
    } else if (status.toUpperCase() == 'FAIL') {
      bg = AppTheme.failRedLight;
      text = AppTheme.failRed;
      border = AppTheme.failRed.withValues(alpha: 0.3);
    } else {
      bg = const Color(0xFFF1F5F9);
      text = AppTheme.textSecondary;
      border = AppTheme.border;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: border, width: 1),
      ),
      child: Text(
        status.toUpperCase(),
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          color: text,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}
