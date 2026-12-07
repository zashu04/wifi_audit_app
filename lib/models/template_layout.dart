import 'dart:convert';

import 'building_sheet.dart';
import 'audit_location.dart';

class TemplateLayout {
  final int version;
  final String exportedAt;
  final List<BuildingSheet> buildings;
  final List<AuditLocation> locations;

  TemplateLayout({
    this.version = 1,
    required this.exportedAt,
    required this.buildings,
    required this.locations,
  });

  Map<String, dynamic> toMap() {
    return {
      'version': version,
      'exportedAt': exportedAt,
      'buildings': buildings.map((b) => b.toMap()).toList(),
      'locations': locations.map((l) => l.toMap()).toList(),
    };
  }

  factory TemplateLayout.fromMap(Map<String, dynamic> map) {
    final buildingsList = (map['buildings'] as List<dynamic>? ?? [])
        .map((b) => BuildingSheet.fromMap(Map<String, dynamic>.from(b as Map)))
        .toList();

    final locationsList = (map['locations'] as List<dynamic>? ?? [])
        .map((l) => AuditLocation.fromMap(Map<String, dynamic>.from(l as Map)))
        .toList();

    return TemplateLayout(
      version: map['version'] is int ? map['version'] as int : 1,
      exportedAt: map['exportedAt']?.toString() ?? DateTime.now().toIso8601String(),
      buildings: buildingsList,
      locations: locationsList,
    );
  }

  String toJsonString() {
    return const JsonEncoder.withIndent('  ').convert(toMap());
  }

  factory TemplateLayout.fromJsonString(String jsonStr) {
    final decoded = jsonDecode(jsonStr);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid template layout file format.');
    }
    return TemplateLayout.fromMap(decoded);
  }
}
