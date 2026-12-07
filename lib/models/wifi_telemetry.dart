class WifiTelemetry {
  final String ssid;
  final String bssid;
  final int signalDbm;
  final int pingMs;
  final double downloadMbps;
  final double uploadMbps;
  final String channel;

  WifiTelemetry({
    required this.ssid,
    required this.bssid,
    required this.signalDbm,
    required this.pingMs,
    required this.downloadMbps,
    required this.uploadMbps,
    required this.channel,
  });

  WifiTelemetry copyWith({
    String? ssid,
    String? bssid,
    int? signalDbm,
    int? pingMs,
    double? downloadMbps,
    double? uploadMbps,
    String? channel,
  }) {
    return WifiTelemetry(
      ssid: ssid ?? this.ssid,
      bssid: bssid ?? this.bssid,
      signalDbm: signalDbm ?? this.signalDbm,
      pingMs: pingMs ?? this.pingMs,
      downloadMbps: downloadMbps ?? this.downloadMbps,
      uploadMbps: uploadMbps ?? this.uploadMbps,
      channel: channel ?? this.channel,
    );
  }
}

