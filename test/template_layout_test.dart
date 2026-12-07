import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_audit_app/models/audit_location.dart';
import 'package:wifi_audit_app/models/building_sheet.dart';
import 'package:wifi_audit_app/models/template_layout.dart';

void main() {
  group('TemplateLayout serialization', () {
    test('serializes and deserializes correctly', () {
      final layout = TemplateLayout(
        version: 1,
        exportedAt: '2026-11-16T12:00:00Z',
        buildings: [
          BuildingSheet(id: '1', name: 'Block 1'),
          BuildingSheet(id: '2', name: 'ITIDI'),
        ],
        locations: [
          AuditLocation(
            id: '10',
            buildingId: '1',
            level: 'Level 1',
            locationName: 'Sales Dept',
            wifiTargets: ['Protasco Wi-Fi', 'De Centrum Wi-Fi'],
            isActive: true,
          ),
          AuditLocation(
            id: '11',
            buildingId: '2',
            level: 'Level 2',
            locationName: 'Server Room',
            wifiTargets: ['Staff-5G'],
            isActive: false,
          ),
        ],
      );

      final jsonStr = layout.toJsonString();
      expect(jsonStr, isNotEmpty);

      final parsed = TemplateLayout.fromJsonString(jsonStr);
      expect(parsed.version, equals(1));
      expect(parsed.exportedAt, equals('2026-11-16T12:00:00Z'));
      expect(parsed.buildings.length, equals(2));
      expect(parsed.buildings[0].name, equals('Block 1'));
      expect(parsed.buildings[1].name, equals('ITIDI'));

      expect(parsed.locations.length, equals(2));
      expect(parsed.locations[0].locationName, equals('Sales Dept'));
      expect(parsed.locations[0].wifiTargets, contains('Protasco Wi-Fi'));
      expect(parsed.locations[1].isActive, isFalse);
    });

    test('throws on invalid json string', () {
      expect(
        () => TemplateLayout.fromJsonString('["not", "a", "map"]'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
