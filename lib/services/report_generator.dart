import 'dart:io';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xls;
import 'package:path/path.dart' as p;

import '../models/audit_location.dart';
import '../models/network_audit_record.dart';
import '../models/report_file.dart';
import 'database_helper.dart';
import 'storage_service.dart';

class ReportGenerator {
  final DatabaseHelper _dbHelper;
  final StorageService _storageService;

  ReportGenerator({DatabaseHelper? dbHelper, StorageService? storageService})
    : _dbHelper = dbHelper ?? DatabaseHelper.instance,
      _storageService = storageService ?? StorageService.instance;

  /// Generates one checklist sheet per active building.
  Future<ReportFile?> generateExcelReport({String? targetDate}) async {
    final dateStr =
        targetDate ?? DateFormat('yyyy-MM-dd').format(DateTime.now());
    DateTime.parse(dateStr);
    final buildings = await _dbHelper.getBuildings(onlyActive: true);
    if (buildings.isEmpty) return null;

    final workbook = xls.Workbook(0);
    try {
      final usedSheetNames = <String>{};
      for (
        var buildingIndex = 0;
        buildingIndex < buildings.length;
        buildingIndex++
      ) {
        final building = buildings[buildingIndex];
        final buildingId = int.parse(building.id);
        final locations = await _dbHelper.getLocationsForBuilding(
          buildingId,
          onlyActive: true,
        );
        final records = await _dbHelper.getRecordsForBuildingAndDate(
          buildingId,
          dateStr,
        );
        final sheetName = _uniqueSheetName(building.name, usedSheetNames);
        final sheet = workbook.worksheets.addWithName(sheetName);
        await _buildExcelBuildingSheet(
          sheet: sheet,
          buildingName: building.name,
          locations: locations,
          records: records,
          dateStr: dateStr,
          includeSignOff: buildingIndex == 0,
        );
      }

      final bytes = workbook.saveAsStream();
      return await _saveReport(bytes, dateStr, 'xlsx');
    } finally {
      workbook.dispose();
    }
  }

  /// Generates a printable PDF checklist with the same location blocks as Excel.
  Future<ReportFile?> generatePdfReport({String? targetDate}) async {
    final dateStr =
        targetDate ?? DateFormat('yyyy-MM-dd').format(DateTime.now());
    DateTime.parse(dateStr);
    final buildings = await _dbHelper.getBuildings(onlyActive: true);
    if (buildings.isEmpty) return null;

    final pdf = pw.Document();
    for (
      var buildingIndex = 0;
      buildingIndex < buildings.length;
      buildingIndex++
    ) {
      final building = buildings[buildingIndex];
      final buildingId = int.parse(building.id);
      final locations = await _dbHelper.getLocationsForBuilding(
        buildingId,
        onlyActive: true,
      );
      final records = await _dbHelper.getRecordsForBuildingAndDate(
        buildingId,
        dateStr,
      );
      final evidenceImages = <String, pw.MemoryImage>{};
      for (final record in records) {
        final evidencePath = record.evidenceImagePath;
        if (evidencePath == null || evidencePath.isEmpty) continue;
        final evidenceFile = File(evidencePath);
        if (await evidenceFile.exists()) {
          evidenceImages[evidencePath] = pw.MemoryImage(
            await evidenceFile.readAsBytes(),
          );
        }
      }

      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.all(24),
          build: (context) => [
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(
                vertical: 9,
                horizontal: 12,
              ),
              color: PdfColor.fromHex('#1E3A8A'),
              child: pw.Text(
                'CHECKLIST INFRASTRUKTUR IT - ${building.name}',
                style: pw.TextStyle(
                  color: PdfColors.white,
                  fontSize: 15,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.SizedBox(height: 5),
            pw.Text(
              '2. NETWORK (RANGKAIAN)     Tarikh: ${DateFormat('dd/MM/yyyy').format(DateTime.parse(dateStr))}',
              style: pw.TextStyle(
                color: PdfColor.fromHex('#1E293B'),
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 10),
            for (final location in locations)
              _buildPdfLocationBlock(location, records, evidenceImages),
            if (buildingIndex == 0) ...[
              pw.SizedBox(height: 18),
              _buildPdfSignOff(DateTime.parse(dateStr)),
            ],
          ],
        ),
      );
    }

    return _saveReport(await pdf.save(), dateStr, 'pdf');
  }

  Future<void> _buildExcelBuildingSheet({
    required xls.Worksheet sheet,
    required String buildingName,
    required List<AuditLocation> locations,
    required List<NetworkAuditRecord> records,
    required String dateStr,
    required bool includeSignOff,
  }) async {
    sheet.showGridlines = true;
    const firstSignalColumn = 3;
    const secondSignalColumn = 4;
    const firstSpeedColumn = 5;
    const secondSpeedColumn = 6;
    const firstPictureColumn = 7;
    const secondPictureColumn = 8;
    const lastColumn = secondPictureColumn;
    final lastColumnName = _excelColumnName(lastColumn);

    sheet.getRangeByName('A1:${lastColumnName}1').merge();
    final title = sheet.getRangeByName('A1');
    title.setText('CHECKLIST INFRASTRUKTUR IT - $buildingName');
    title.cellStyle
      ..fontSize = 15
      ..bold = true
      ..backColor = '#1E3A8A'
      ..fontColor = '#FFFFFF'
      ..hAlign = xls.HAlignType.left
      ..vAlign = xls.VAlignType.center;
    sheet.setRowHeightInPixels(1, 38);

    sheet.getRangeByName('A2:${lastColumnName}2').merge();
    final section = sheet.getRangeByName('A2');
    section.setText(
      '2. NETWORK (RANGKAIAN)     Tarikh: ${DateFormat('dd/MM/yyyy').format(DateTime.parse(dateStr))}',
    );
    section.cellStyle
      ..fontSize = 11
      ..bold = true
      ..backColor = '#DCE6F1'
      ..fontColor = '#1E293B';
    sheet.setRowHeightInPixels(2, 26);

    var row = 4;
    for (final location in locations) {
      final locationRecords = recordsForLocation(location, records);
      final targets = _ssidTargets(location, locationRecords);
      final locationTitle = sheet.getRangeByIndex(row, 1, row, lastColumn);
      locationTitle.merge();
      locationTitle.setText(
        '${location.level} ${location.locationName}'.trim(),
      );
      locationTitle.cellStyle
        ..bold = true
        ..fontSize = 11
        ..backColor = '#334155'
        ..fontColor = '#FFFFFF'
        ..vAlign = xls.VAlignType.center;
      sheet.setRowHeightInPixels(row, 25);
      row++;

      final headers = <String>[
        'Check Item',
        'Status',
        targets.isNotEmpty ? '${targets[0]} (dBm)' : '',
        targets.length > 1 ? '${targets[1]} (dBm)' : '',
        targets.isNotEmpty ? '${targets[0]} DL/UP (Mbps)' : 'DL/UP (Mbps)',
        targets.length > 1 ? '${targets[1]} DL/UP (Mbps)' : '',
        targets.isNotEmpty ? 'Picture - ${targets[0]}' : 'Picture',
        targets.length > 1 ? 'Picture - ${targets[1]}' : '',
      ];
      for (var column = 1; column <= lastColumn; column++) {
        final cell = sheet.getRangeByIndex(row, column);
        cell.setText(headers[column - 1]);
        cell.cellStyle
          ..bold = true
          ..fontColor = '#FFFFFF'
          ..backColor = '#475569'
          ..hAlign = xls.HAlignType.center
          ..vAlign = xls.VAlignType.center
          ..wrapText = true;
      }
      sheet.setRowHeightInPixels(row, 34);
      row++;

      final switchRow = row;
      final signalRow = row + 1;
      final speedRow = row + 2;
      for (final entry in [
        (switchRow, 'Switch Port Indicator'),
        (signalRow, 'WiFi Signal Strength'),
        (speedRow, 'Connection Speed'),
      ]) {
        final dataRow = entry.$1;
        sheet.getRangeByIndex(dataRow, 1).setText(entry.$2);
        final statusCell = sheet.getRangeByIndex(dataRow, 2);
        statusCell.setText(_statusText(locationRecords, targets));
        statusCell.cellStyle
          ..bold = true
          ..wrapText = true
          ..backColor = _statusBackground(locationRecords, targets)
          ..fontColor = _statusForeground(locationRecords, targets);
        final firstRecord = targets.isEmpty
            ? null
            : _recordForTarget(locationRecords, targets[0]);
        final secondRecord = targets.length < 2
            ? null
            : _recordForTarget(locationRecords, targets[1]);
        if (entry.$2 == 'WiFi Signal Strength') {
          sheet
              .getRangeByIndex(dataRow, firstSignalColumn)
              .setText(firstRecord?.signalDbm.toString() ?? '');
          sheet
              .getRangeByIndex(dataRow, secondSignalColumn)
              .setText(secondRecord?.signalDbm.toString() ?? '');
        }
        if (entry.$2 == 'Connection Speed') {
          sheet
              .getRangeByIndex(dataRow, firstSpeedColumn)
              .setText(_speedText(firstRecord));
          sheet
              .getRangeByIndex(dataRow, secondSpeedColumn)
              .setText(_speedText(secondRecord));
        }

        for (var column = 1; column <= lastColumn; column++) {
          final cell = sheet.getRangeByIndex(dataRow, column);
          cell.cellStyle
            ..borders.all.lineStyle = xls.LineStyle.thin
            ..borders.all.color = '#CBD5E1'
            ..vAlign = xls.VAlignType.center
            ..wrapText = true;
        }
        sheet.setRowHeightInPixels(dataRow, 76);
      }

      final screenshotColumns = [firstPictureColumn, secondPictureColumn];
      for (var index = 0; index < screenshotColumns.length; index++) {
        final target = index < targets.length ? targets[index] : null;
        if (target == null) continue;
        final pictureColumn = screenshotColumns[index];
        final evidenceRange = sheet.getRangeByIndex(
          switchRow,
          pictureColumn,
          speedRow,
          pictureColumn,
        );
        evidenceRange.merge();
        evidenceRange.cellStyle
          ..borders.all.lineStyle = xls.LineStyle.thin
          ..borders.all.color = '#CBD5E1'
          ..hAlign = xls.HAlignType.center
          ..vAlign = xls.VAlignType.center
          ..wrapText = true;
        final record = _recordForTarget(locationRecords, target);
        final evidencePath = record?.evidenceImagePath;
        if (evidencePath == null || evidencePath.isEmpty) {
          sheet
              .getRangeByIndex(switchRow, pictureColumn)
              .setText(
                record == null ? 'No screenshot' : 'Evidence unavailable',
              );
          continue;
        }
        final evidenceFile = File(evidencePath);
        if (!await evidenceFile.exists()) {
          sheet
              .getRangeByIndex(switchRow, pictureColumn)
              .setText('Evidence unavailable');
          continue;
        }
        final picture = sheet.pictures.addStream(
          switchRow,
          pictureColumn,
          await evidenceFile.readAsBytes(),
        );
        picture
          ..width = 145
          ..height = 225
          ..lastRow = speedRow + 1
          ..lastColumn = pictureColumn + 1;
      }
      row = speedRow + 2;
    }

    if (includeSignOff) {
      row += 1;
      _writeExcelSignOff(sheet, row, DateTime.parse(dateStr));
    }

    sheet.setColumnWidthInPixels(1, 190);
    sheet.setColumnWidthInPixels(2, 115);
    sheet.setColumnWidthInPixels(firstSignalColumn, 95);
    sheet.setColumnWidthInPixels(secondSignalColumn, 95);
    sheet.setColumnWidthInPixels(firstSpeedColumn, 120);
    sheet.setColumnWidthInPixels(secondSpeedColumn, 120);
    sheet.setColumnWidthInPixels(firstPictureColumn, 155);
    sheet.setColumnWidthInPixels(secondPictureColumn, 155);
  }

  pw.Widget _buildPdfLocationBlock(
    AuditLocation location,
    List<NetworkAuditRecord> allRecords,
    Map<String, pw.MemoryImage> evidenceImages,
  ) {
    final locationRecords = recordsForLocation(location, allRecords);
    final targets = _ssidTargets(location, locationRecords);
    final headers = <pw.Widget>[
      _pdfCell('Check Item', header: true),
      _pdfCell('Status', header: true),
      _pdfCell(targets.isNotEmpty ? '${targets[0]} (dBm)' : '', header: true),
      _pdfCell(targets.length > 1 ? '${targets[1]} (dBm)' : '', header: true),
      _pdfCell(
        targets.isNotEmpty ? '${targets[0]} DL/UP (Mbps)' : 'DL/UP (Mbps)',
        header: true,
      ),
      _pdfCell(
        targets.length > 1 ? '${targets[1]} DL/UP (Mbps)' : '',
        header: true,
      ),
      _pdfCell(
        targets.isNotEmpty ? 'Picture - ${targets[0]}' : 'Picture',
        header: true,
      ),
      _pdfCell(
        targets.length > 1 ? 'Picture - ${targets[1]}' : '',
        header: true,
      ),
    ];
    final firstRecord = targets.isEmpty
        ? null
        : _recordForTarget(locationRecords, targets[0]);
    final secondRecord = targets.length < 2
        ? null
        : _recordForTarget(locationRecords, targets[1]);
    const rowHeight = 48.0;
    final statusColor = _statusBackground(locationRecords, targets);

    pw.Widget textCell(String value) => _pdfCell(value, height: rowHeight);
    final dataRows = <pw.TableRow>[
      pw.TableRow(
        children: [
          textCell('Switch Port Indicator'),
          _pdfStatusCell(locationRecords, targets, statusColor, rowHeight),
          textCell(''),
          textCell(''),
          textCell(''),
          textCell(''),
        ],
      ),
      pw.TableRow(
        children: [
          textCell('WiFi Signal Strength'),
          _pdfStatusCell(locationRecords, targets, statusColor, rowHeight),
          textCell(firstRecord?.signalDbm.toString() ?? ''),
          textCell(secondRecord?.signalDbm.toString() ?? ''),
          textCell(''),
          textCell(''),
        ],
      ),
      pw.TableRow(
        children: [
          textCell('Connection Speed'),
          _pdfStatusCell(locationRecords, targets, statusColor, rowHeight),
          textCell(''),
          textCell(''),
          textCell(_speedText(firstRecord)),
          textCell(_speedText(secondRecord)),
        ],
      ),
    ];
    final leftTableWidths = <int, pw.TableColumnWidth>{
      0: const pw.FixedColumnWidth(120),
      1: const pw.FixedColumnWidth(95),
      2: const pw.FixedColumnWidth(75),
      3: const pw.FixedColumnWidth(75),
      4: const pw.FixedColumnWidth(85),
      5: const pw.FixedColumnWidth(85),
    };
    const leftTableWidth = 535.0;
    const screenshotWidth = 105.0;

    pw.Widget screenshotCell(String? target) {
      final record = target == null
          ? null
          : _recordForTarget(locationRecords, target);
      final image = record?.evidenceImagePath == null
          ? null
          : evidenceImages[record!.evidenceImagePath];
      return pw.Container(
        height: rowHeight * 3,
        width: screenshotWidth,
        padding: const pw.EdgeInsets.all(4),
        alignment: pw.Alignment.center,
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: PdfColor.fromHex('#CBD5E1')),
        ),
        child: image != null
            ? pw.Image(image, fit: pw.BoxFit.contain)
            : pw.Text(
                target == null
                    ? ''
                    : record == null
                    ? 'No screenshot'
                    : 'Evidence unavailable',
                style: const pw.TextStyle(fontSize: 7),
                textAlign: pw.TextAlign.center,
              ),
      );
    }

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Container(
          margin: const pw.EdgeInsets.only(top: 8),
          padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 8),
          color: PdfColor.fromHex('#334155'),
          child: pw.Text(
            '${location.level} ${location.locationName}'.trim(),
            style: pw.TextStyle(
              color: PdfColors.white,
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        ),
        pw.Table(
          columnWidths: const {
            0: pw.FixedColumnWidth(120),
            1: pw.FixedColumnWidth(95),
            2: pw.FixedColumnWidth(75),
            3: pw.FixedColumnWidth(75),
            4: pw.FixedColumnWidth(85),
            5: pw.FixedColumnWidth(85),
            6: pw.FixedColumnWidth(screenshotWidth),
            7: pw.FixedColumnWidth(screenshotWidth),
          },
          border: pw.TableBorder.all(
            color: PdfColor.fromHex('#CBD5E1'),
            width: 0.7,
          ),
          children: [pw.TableRow(children: headers)],
        ),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(
              width: leftTableWidth,
              child: pw.Table(
                columnWidths: leftTableWidths,
                border: pw.TableBorder.all(
                  color: PdfColor.fromHex('#CBD5E1'),
                  width: 0.7,
                ),
                children: dataRows,
              ),
            ),
            screenshotCell(targets.isNotEmpty ? targets[0] : null),
            screenshotCell(targets.length > 1 ? targets[1] : null),
          ],
        ),
      ],
    );
  }

  pw.Widget _pdfStatusCell(
    List<NetworkAuditRecord> records,
    List<String> targets,
    String background,
    double height,
  ) {
    final statuses = <pw.Widget>[];
    for (final target in targets) {
      final record = _recordForTarget(records, target);
      if (record == null) {
        statuses.add(
          pw.Text(
            targets.length == 1 ? 'PENDING' : '$target: PENDING',
            style: const pw.TextStyle(fontSize: 7),
          ),
        );
        continue;
      }

      final passed = record.apStatus == 'PASS';
      final color = passed ? '#059669' : '#DC2626';
      final iconSvg = passed
          ? '<svg viewBox="0 0 12 12"><path d="M1 6l3 3 7-7" fill="none" stroke="$color" stroke-width="2"/></svg>'
          : '<svg viewBox="0 0 12 12"><path d="M2 2l8 8M10 2l-8 8" fill="none" stroke="$color" stroke-width="2"/></svg>';
      statuses.add(
        pw.Row(
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            if (targets.length > 1)
              pw.Expanded(
                child: pw.Text(target, style: const pw.TextStyle(fontSize: 7)),
              ),
            pw.SvgImage(svg: iconSvg, width: 9, height: 9),
            pw.SizedBox(width: 2),
            pw.Text(
              passed ? 'PASS' : 'FAIL',
              style: pw.TextStyle(
                fontSize: 7,
                fontWeight: pw.FontWeight.bold,
                color: PdfColor.fromHex(color),
              ),
            ),
          ],
        ),
      );
    }

    return pw.Container(
      height: height,
      padding: const pw.EdgeInsets.all(4),
      color: PdfColor.fromHex(background),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: statuses.isEmpty ? [pw.Text('PENDING')] : statuses,
      ),
    );
  }

  pw.Widget _buildPdfSignOff(DateTime date) {
    final dateText = DateFormat('dd/MM/yyyy').format(date);
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Signature:',
          style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
        ),
        pw.Text('________________________'),
        pw.Text('Tarikh:', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        pw.Text(dateText, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 8),
        pw.Text(
          'Di sahkan oleh:',
          style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
        ),
        pw.Text(
          'Signature:',
          style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
        ),
        pw.Text('________________________'),
        pw.Text('Tarikh:', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        pw.Text(dateText, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
      ],
    );
  }

  pw.Widget _pdfCell(
    String text, {
    bool header = false,
    bool bold = false,
    String? background,
    double? height,
  }) {
    return pw.Container(
      height: height,
      padding: const pw.EdgeInsets.all(4),
      alignment: pw.Alignment.centerLeft,
      color: PdfColor.fromHex(background ?? (header ? '#475569' : '#FFFFFF')),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: header ? 7 : 7.5,
          fontWeight: header || bold
              ? pw.FontWeight.bold
              : pw.FontWeight.normal,
          color: header ? PdfColors.white : PdfColor.fromHex('#1E293B'),
        ),
      ),
    );
  }

  List<NetworkAuditRecord> recordsForLocation(
    AuditLocation location,
    List<NetworkAuditRecord> records,
  ) {
    return records
        .where((record) => record.locationId.toString() == location.id)
        .toList();
  }

  List<String> _ssidTargets(
    AuditLocation location,
    List<NetworkAuditRecord> locationRecords,
  ) {
    if (location.wifiTargets.isNotEmpty) return location.wifiTargets;
    return locationRecords.map((record) => record.networkType).toSet().toList();
  }

  NetworkAuditRecord? _recordForTarget(
    List<NetworkAuditRecord> records,
    String target,
  ) {
    for (final record in records) {
      if (record.networkType.toLowerCase() == target.toLowerCase()) {
        return record;
      }
    }
    return null;
  }

  String _statusText(List<NetworkAuditRecord> records, List<String> targets) {
    if (targets.isEmpty) return 'PENDING';
    return targets
        .map((target) {
          final record = _recordForTarget(records, target);
          final status = record == null
              ? 'PENDING'
              : record.apStatus == 'PASS'
              ? '✓ PASS'
              : '✗ FAIL';
          return targets.length == 1 ? status : '$target: $status';
        })
        .join('\n');
  }

  String _statusBackground(
    List<NetworkAuditRecord> records,
    List<String> targets,
  ) {
    if (targets.any((target) => _recordForTarget(records, target) == null)) {
      return '#F1F5F9';
    }
    return records.any((record) => record.apStatus != 'PASS')
        ? '#FEF2F2'
        : '#ECFDF5';
  }

  String _statusForeground(
    List<NetworkAuditRecord> records,
    List<String> targets,
  ) {
    if (targets.any((target) => _recordForTarget(records, target) == null)) {
      return '#64748B';
    }
    return records.any((record) => record.apStatus != 'PASS')
        ? '#DC2626'
        : '#059669';
  }

  String _speedText(NetworkAuditRecord? record) {
    if (record == null) return '';
    return 'DL: ${record.downloadMbps.toStringAsFixed(1)}\n'
        'UP: ${record.uploadMbps.toStringAsFixed(1)}';
  }

  void _writeExcelSignOff(xls.Worksheet sheet, int row, DateTime date) {
    final dateText = DateFormat('dd/MM/yyyy').format(date);
    final signOffRows = <(String, bool)>[
      ('Signature:', true),
      ('________________________', false),
      ('Tarikh:', true),
      (dateText, true),
      ('Di sahkan oleh:', true),
      ('Signature:', true),
      ('________________________', false),
      ('Tarikh:', true),
      (dateText, true),
    ];

    for (var index = 0; index < signOffRows.length; index++) {
      final currentRow = row + index;
      final range = sheet.getRangeByIndex(currentRow, 1, currentRow, 3);
      range.merge();
      final cell = sheet.getRangeByIndex(currentRow, 1);
      cell.setText(signOffRows[index].$1);
      cell.cellStyle
        ..bold = signOffRows[index].$2
        ..fontSize = 10
        ..fontColor = '#1E293B';
      sheet.setRowHeightInPixels(
        currentRow,
        index == 0 || index == 4 ? 25 : 21,
      );
    }
  }

  String _uniqueSheetName(String buildingName, Set<String> usedNames) {
    final baseName = buildingName
        .replaceAll(RegExp(r'[:\\/?*\[\]]'), '_')
        .trim();
    final safeBaseName = baseName.isEmpty ? 'Building' : baseName;
    var candidate = safeBaseName.substring(
      0,
      safeBaseName.length > 31 ? 31 : safeBaseName.length,
    );
    var suffix = 2;
    while (usedNames.contains(candidate.toLowerCase())) {
      final suffixText = ' ($suffix)';
      final maxBaseLength = 31 - suffixText.length;
      candidate =
          '${safeBaseName.substring(0, safeBaseName.length > maxBaseLength ? maxBaseLength : safeBaseName.length)}$suffixText';
      suffix++;
    }
    usedNames.add(candidate.toLowerCase());
    return candidate;
  }

  String _excelColumnName(int column) {
    var value = column;
    var name = '';
    while (value > 0) {
      final remainder = (value - 1) % 26;
      name = String.fromCharCode(65 + remainder) + name;
      value = (value - 1) ~/ 26;
    }
    return name;
  }

  Future<ReportFile> _saveReport(
    List<int> bytes,
    String dateStr,
    String fileType,
  ) async {
    final reportsDirectory = await _storageService.getAuditReportsDirectory();
    final now = DateTime.now();
    final reportDate = DateFormat('d_MMMM').format(DateTime.parse(dateStr));
    final fileName = 'Checklist ($reportDate).$fileType';
    final filePath = p.join(reportsDirectory.path, fileName);
    final file = File(filePath);
    await file.writeAsBytes(bytes, flush: true);

    final report = ReportFile(
      fileName: fileName,
      filePath: filePath,
      fileType: fileType,
      createdDate: DateFormat('yyyy-MM-dd HH:mm:ss').format(now),
      fileSizeMb: bytes.length / (1024 * 1024),
    );
    try {
      final insertedId = await _dbHelper.addReport(report);
      return ReportFile(
        id: insertedId,
        fileName: report.fileName,
        filePath: report.filePath,
        fileType: report.fileType,
        createdDate: report.createdDate,
        fileSizeMb: report.fileSizeMb,
      );
    } catch (error) {
      try {
        await file.delete();
      } catch (cleanupError) {
        throw FileSystemException(
          'Could not register the report ($error) or remove its file ($cleanupError)',
          filePath,
        );
      }
      rethrow;
    }
  }
}
