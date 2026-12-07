class NetworkAuditRecord {
  final int? id;
  final int locationId;
  final String date; // YYYY-MM-DD
  final String networkType; // "Protasco" or "De Centrum"
  final String ssid;
  final String bssid;
  final int signalDbm;
  final double pingMs;
  final double downloadMbps;
  final double uploadMbps;
  final String channel;
  final String apStatus; // "PASS" | "FAIL"
  final String? evidenceImagePath;
  final String timestamp; // ISO 8601 or display time

  NetworkAuditRecord({
    this.id,
    required this.locationId,
    required this.date,
    required this.networkType,
    required this.ssid,
    required this.bssid,
    required this.signalDbm,
    required this.pingMs,
    required this.downloadMbps,
    required this.uploadMbps,
    this.channel = '',
    required this.apStatus,
    this.evidenceImagePath,
    required this.timestamp,
  });

  NetworkAuditRecord copyWith({
    int? id,
    int? locationId,
    String? date,
    String? networkType,
    String? ssid,
    String? bssid,
    int? signalDbm,
    double? pingMs,
    double? downloadMbps,
    double? uploadMbps,
    String? channel,
    String? apStatus,
    String? evidenceImagePath,
    String? timestamp,
  }) {
    return NetworkAuditRecord(
      id: id ?? this.id,
      locationId: locationId ?? this.locationId,
      date: date ?? this.date,
      networkType: networkType ?? this.networkType,
      ssid: ssid ?? this.ssid,
      bssid: bssid ?? this.bssid,
      signalDbm: signalDbm ?? this.signalDbm,
      pingMs: pingMs ?? this.pingMs,
      downloadMbps: downloadMbps ?? this.downloadMbps,
      uploadMbps: uploadMbps ?? this.uploadMbps,
      channel: channel ?? this.channel,
      apStatus: apStatus ?? this.apStatus,
      evidenceImagePath: evidenceImagePath ?? this.evidenceImagePath,
      timestamp: timestamp ?? this.timestamp,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'location_id': locationId,
      'date': date,
      'network_type': networkType,
      'ssid': ssid,
      'bssid': bssid,
      'signal_dbm': signalDbm,
      'ping_ms': pingMs,
      'download_mbps': downloadMbps,
      'upload_mbps': uploadMbps,
      'channel': channel,
      'ap_status': apStatus,
      'evidence_image_path': evidenceImagePath,
      'timestamp': timestamp,
    };
  }

  factory NetworkAuditRecord.fromMap(Map<String, dynamic> map) {
    return NetworkAuditRecord(
      id: map['id'] as int?,
      locationId: map['location_id'] as int,
      date: map['date'] as String,
      networkType: map['network_type'] as String,
      ssid: map['ssid'] as String,
      bssid: map['bssid'] as String,
      signalDbm: (map['signal_dbm'] as num).toInt(),
      pingMs: (map['ping_ms'] as num).toDouble(),
      downloadMbps: (map['download_mbps'] as num).toDouble(),
      uploadMbps: (map['upload_mbps'] as num).toDouble(),
      channel: map['channel'] as String? ?? '',
      apStatus: map['ap_status'] as String,
      evidenceImagePath: map['evidence_image_path'] as String?,
      timestamp: map['timestamp'] as String,
    );
  }
}
