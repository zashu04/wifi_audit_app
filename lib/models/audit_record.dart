import 'wifi_telemetry.dart';

class AuditRecord {
  final String locationId;
  final String networkType; // "Protasco" | "De Centrum"
  final WifiTelemetry telemetry;
  final String apStatus; // "PASS" | "FAIL"
  final String? evidenceImagePath;
  final DateTime date;
  final bool isCompleted;

  AuditRecord({
    required this.locationId,
    required this.networkType,
    required this.telemetry,
    required this.apStatus,
    this.evidenceImagePath,
    required this.date,
    this.isCompleted = true,
  });

  AuditRecord copyWith({
    String? locationId,
    String? networkType,
    WifiTelemetry? telemetry,
    String? apStatus,
    String? evidenceImagePath,
    DateTime? date,
    bool? isCompleted,
  }) {
    return AuditRecord(
      locationId: locationId ?? this.locationId,
      networkType: networkType ?? this.networkType,
      telemetry: telemetry ?? this.telemetry,
      apStatus: apStatus ?? this.apStatus,
      evidenceImagePath: evidenceImagePath ?? this.evidenceImagePath,
      date: date ?? this.date,
      isCompleted: isCompleted ?? this.isCompleted,
    );
  }
}
