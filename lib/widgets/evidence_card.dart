import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'speed_gauge.dart';
import 'telemetry_badge.dart';

class EvidenceCard extends StatelessWidget {
  final GlobalKey repaintBoundaryKey;
  final String locationTitle;
  final String buildingName;
  final String networkType;
  final String ssid;
  final String bssid;
  final String channelBand;
  final int signalDbm;
  final double pingMs;
  final double downloadMbps;
  final double uploadMbps;
  final String apStatus; // "PASS" | "FAIL"
  final String timestamp;
  final String testStatusText;

  const EvidenceCard({
    super.key,
    required this.repaintBoundaryKey,
    required this.locationTitle,
    required this.buildingName,
    required this.networkType,
    required this.ssid,
    required this.bssid,
    required this.channelBand,
    required this.signalDbm,
    required this.pingMs,
    required this.downloadMbps,
    required this.uploadMbps,
    required this.apStatus,
    required this.timestamp,
    required this.testStatusText,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      key: repaintBoundaryKey,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.border, width: 1.5),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              offset: const Offset(0, 4),
              blurRadius: 12,
            ),
          ],
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Header: Building & Location + AP Status Badge
            Row(
              mainAxisAlignment: pwToFlutterMainAxisAlignment(),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryBlueLight,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '$buildingName • $networkType'.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryBlue,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'LOCATION: $locationTitle',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                StatusBadge(status: apStatus, fontSize: 13),
              ],
            ),

            const SizedBox(height: 14),
            const Divider(color: AppTheme.borderLight, height: 1),
            const SizedBox(height: 14),

            // SSID / BSSID / Band Info Row
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.background,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.border, width: 1),
              ),
              child: Row(
                children: [
                  const Icon(Icons.wifi, size: 22, color: AppTheme.primaryBlue),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ssid,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'BSSID: $bssid  •  $channelBand',
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppTheme.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Center Circular Speed Gauge
            Center(
              child: SpeedGauge(
                currentSpeedMbps: downloadMbps,
                statusText: testStatusText,
                size: 170,
              ),
            ),

            const SizedBox(height: 16),

            // Telemetry Grid Row
            Row(
              children: [
                Expanded(
                  child: TelemetryBadge(
                    icon: Icons.signal_cellular_alt,
                    label: 'Signal',
                    value: '$signalDbm dBm',
                    color: _getSignalColor(signalDbm),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TelemetryBadge(
                    icon: Icons.timer_outlined,
                    label: 'Ping',
                    value: '${pingMs.toStringAsFixed(0)} ms',
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TelemetryBadge(
                    icon: Icons.arrow_upward_rounded,
                    label: 'Upload',
                    value: '${uploadMbps.toStringAsFixed(1)} M',
                    color: AppTheme.primaryBlue,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 14),

            // Timestamp footer
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'AUDIT TIME: $timestamp',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textMuted,
                  ),
                ),
                const Text(
                  'EVIDENCE LOG',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textMuted,
                    letterSpacing: 1.0,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  MainAxisAlignment pwToFlutterMainAxisAlignment() => MainAxisAlignment.spaceBetween;

  Color _getSignalColor(int dbm) {
    if (dbm >= -65) return AppTheme.successGreen;
    if (dbm >= -75) return AppTheme.warningAmber;
    return AppTheme.failRed;
  }
}
