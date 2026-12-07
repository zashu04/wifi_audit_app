import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wifi_audit_app/models/network_audit_record.dart';
import 'package:wifi_audit_app/services/database_helper.dart';
import 'package:wifi_audit_app/services/report_generator.dart';
import 'package:wifi_audit_app/services/storage_service.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('generates and registers Excel and PDF reports with evidence', () async {
    final database = DatabaseHelper.instance;
    await database.initCustomDB(inMemoryDatabasePath);
    addTearDown(database.close);

    final root = await Directory.systemTemp.createTemp(
      'wifi_report_generator_',
    );
    addTearDown(() => root.delete(recursive: true));
    final storage = StorageService.forTesting(
      Directory('${root.path}${Platform.pathSeparator}reports'),
    );
    final evidenceFile = File(
      '${root.path}${Platform.pathSeparator}evidence.png',
    );
    await evidenceFile.writeAsBytes(_tinyPng());

    final building = (await database.getBuildings(onlyActive: true)).first;
    final locations = await database.getLocationsForBuilding(
      int.parse(building.id),
      onlyActive: true,
    );
    final location = locations.first;
    final targets = location.wifiTargets;
    const auditDate = '2026-10-28';
    for (var index = 0; index < targets.length; index++) {
      final target = targets[index];
      await database.saveOrUpdateRecord(
        NetworkAuditRecord(
          locationId: int.parse(location.id),
          date: auditDate,
          networkType: target,
          ssid: target,
          bssid: '00:11:22:33:44:${index.toString().padLeft(2, '0')}',
          signalDbm: index == 0 ? -63 : -59,
          pingMs: 18,
          downloadMbps: index == 0 ? 254 : 220,
          uploadMbps: index == 0 ? 125 : 110,
          apStatus: index == 0 ? 'PASS' : 'FAIL',
          evidenceImagePath: evidenceFile.path,
          timestamp: DateTime(2026, 10, 28, 12, index).toIso8601String(),
        ),
      );
    }

    final generator = ReportGenerator(
      dbHelper: database,
      storageService: storage,
    );
    final excel = await generator.generateExcelReport(targetDate: auditDate);
    final pdf = await generator.generatePdfReport(targetDate: auditDate);

    expect(excel, isNotNull);
    expect(pdf, isNotNull);
    expect(excel!.fileName, 'Checklist (28_October).xlsx');
    expect(pdf!.fileName, 'Checklist (28_October).pdf');
    final excelBytes = await File(excel.filePath).readAsBytes();
    final pdfBytes = await File(pdf.filePath).readAsBytes();
    expect(excelBytes.take(4).toList(), [0x50, 0x4b, 0x03, 0x04]);
    expect(pdfBytes.take(5).toList(), '%PDF-'.codeUnits);
    expect(excelBytes.length, greaterThan(1000));
    expect(pdfBytes.length, greaterThan(1000));

    final workbookArchive = ZipDecoder().decodeBytes(excelBytes);
    final sharedStrings = utf8.decode(
      workbookArchive.findFile('xl/sharedStrings.xml')!.content,
    );
    final firstSheet = utf8.decode(
      workbookArchive.findFile('xl/worksheets/sheet1.xml')!.content,
    );
    final secondSheet = utf8.decode(
      workbookArchive.findFile('xl/worksheets/sheet2.xml')!.content,
    );
    expect(sharedStrings, contains('CHECKLIST INFRASTRUKTUR IT'));
    expect(sharedStrings, contains('NETWORK (RANGKAIAN)'));
    expect(sharedStrings, contains('DL/UP (Mbps)'));
    expect(sharedStrings, contains('Di sahkan oleh:'));
    expect(firstSheet, contains('ref="G6:G8"'));
    expect(firstSheet, contains('ref="H6:H8"'));
    expect(firstSheet, contains('<drawing'));
    final sharedItems = RegExp(
      r'<si><t>(.*?)</t></si>',
      dotAll: true,
    ).allMatches(sharedStrings);
    final sharedStringValues = sharedItems
        .map((item) => item.group(1)!)
        .toList();
    final signOffIndex = sharedStringValues.indexOf('Di sahkan oleh:');
    expect(signOffIndex, greaterThanOrEqualTo(0));
    final signOffCell = RegExp(
      '<c r="A[0-9]+"[^>]*t="s"[^>]*><v>$signOffIndex</v></c>',
    );
    expect(signOffCell.hasMatch(firstSheet), isTrue);
    expect(signOffCell.hasMatch(secondSheet), isFalse);
    expect(_cellValue(firstSheet, sharedStringValues, 'C7'), '-63');
    expect(_cellValue(firstSheet, sharedStringValues, 'D7'), '-59');
    expect(
      _cellValue(firstSheet, sharedStringValues, 'E8'),
      contains('DL: 254.0'),
    );
    expect(
      _cellValue(firstSheet, sharedStringValues, 'F8'),
      contains('DL: 220.0'),
    );
    expect(
      workbookArchive.files
          .where((file) => file.name.startsWith('xl/media/'))
          .length,
      2,
    );

    final reports = await database.getReports();
    expect(reports.map((report) => report.fileType).toSet(), {'xlsx', 'pdf'});
  });
}

String _cellValue(String sheetXml, List<String> sharedStrings, String cell) {
  final match = RegExp('<c r="$cell"[^>]*><v>([0-9]+)</v></c>')
      .firstMatch(sheetXml);
  if (match == null) return '';
  return sharedStrings[int.parse(match.group(1)!)];
}

Uint8List _tinyPng() {
  final header = ByteData(13)
    ..setUint32(0, 1)
    ..setUint32(4, 1)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  return Uint8List.fromList([
    137,
    80,
    78,
    71,
    13,
    10,
    26,
    10,
    ..._pngChunk('IHDR', header.buffer.asUint8List()),
    ..._pngChunk('IDAT', ZLibCodec().encode([0, 255, 255, 255, 255])),
    ..._pngChunk('IEND', []),
  ]);
}

List<int> _pngChunk(String type, List<int> data) {
  final body = [...utf8.encode(type), ...data];
  final header = ByteData(4)..setUint32(0, data.length);
  final checksum = ByteData(4)..setUint32(0, _crc32(body));
  return [
    ...header.buffer.asUint8List(),
    ...body,
    ...checksum.buffer.asUint8List(),
  ];
}

int _crc32(List<int> bytes) {
  var checksum = 0xffffffff;
  for (final byte in bytes) {
    checksum ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      checksum = (checksum & 1) == 1
          ? (checksum >> 1) ^ 0xedb88320
          : checksum >> 1;
    }
  }
  return (checksum ^ 0xffffffff) & 0xffffffff;
}
