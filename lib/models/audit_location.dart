import 'dart:convert';

/// Represents a physical inspection point in a campus building.
/// Each location tracks one or more named Wi-Fi SSIDs that must be
/// audited (e.g. "Protasco Wi-Fi", "De Centrum Wi-Fi", "Corporate-5G", etc.)
class AuditLocation {
  final String id;
  final String buildingId;
  final String level;
  final String locationName;

  /// The list of Wi-Fi SSID names that must be audited at this location.
  /// Configured freely by the user in the Template Manager.
  /// e.g. ["Protasco Wi-Fi", "De Centrum Wi-Fi"] or ["Corporate-5G"] or
  ///      ["Protasco Wi-Fi", "De Centrum Wi-Fi", "Guest-Network"]
  final List<String> wifiTargets;

  final bool isActive;

  AuditLocation({
    required this.id,
    required this.buildingId,
    required this.level,
    required this.locationName,
    required this.wifiTargets,
    this.isActive = true,
  });

  /// How many SSIDs must be audited at this location.
  int get totalNetworks => wifiTargets.length;

  /// Convenience getter – true when more than one SSID is configured.
  bool get isMultiNetwork => wifiTargets.length > 1;

  AuditLocation copyWith({
    String? id,
    String? buildingId,
    String? level,
    String? locationName,
    List<String>? wifiTargets,
    bool? isActive,
  }) {
    return AuditLocation(
      id: id ?? this.id,
      buildingId: buildingId ?? this.buildingId,
      level: level ?? this.level,
      locationName: locationName ?? this.locationName,
      wifiTargets: wifiTargets ?? List.from(this.wifiTargets),
      isActive: isActive ?? this.isActive,
    );
  }

  Map<String, dynamic> toMap() {
    final parsedId = int.tryParse(id);
    final parsedBuildingId = int.tryParse(buildingId);
    return {
      'id':? parsedId,
      'building_id': parsedBuildingId ?? buildingId,
      'level': level,
      'location_name': locationName,
      'wifi_targets': jsonEncode(wifiTargets),
      'is_dual_network': wifiTargets.length > 1 ? 1 : 0,
      'is_active': isActive ? 1 : 0,
    };
  }

  factory AuditLocation.fromMap(Map<String, dynamic> map) {
    final rawTargets = map['wifi_targets'];
    List<String> targets = [];
    if (rawTargets != null) {
      final str = rawTargets.toString().trim();
      if (str.isNotEmpty) {
        if (str.startsWith('[')) {
          try {
            final decoded = jsonDecode(str);
            if (decoded is List) {
              targets = decoded.map((e) => e.toString()).toList();
            }
          } catch (_) {
            targets = str
                .split('||')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList();
          }
        } else {
          targets = str
              .split('||')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList();
        }
      }
    } else {
      // Legacy fallback when wifi_targets column is absent / null
      final isDual = map['is_dual_network'];
      if (isDual == null || isDual == 1) {
        targets = ['Protasco Wi-Fi', 'De Centrum Wi-Fi'];
      } else {
        targets = ['Protasco Wi-Fi'];
      }
    }

    final isActiveVal = map['is_active'];
    final bool isActive =
        isActiveVal is int ? isActiveVal != 0 : (isActiveVal != false);

    return AuditLocation(
      id: map['id'].toString(),
      buildingId: map['building_id'].toString(),
      level: map['level'] as String? ?? '',
      locationName: map['location_name'] as String? ?? '',
      wifiTargets: targets,
      isActive: isActive,
    );
  }
}
