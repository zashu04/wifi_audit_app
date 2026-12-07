import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wifi_audit_app/controllers/audit_state_controller.dart';
import 'package:wifi_audit_app/models/audit_location.dart';
import 'package:wifi_audit_app/models/network_audit_record.dart';
import 'package:wifi_audit_app/models/report_file.dart';
import 'package:wifi_audit_app/models/wifi_telemetry.dart';
import 'package:wifi_audit_app/services/database_helper.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<DatabaseHelper> createDatabaseHelper() async {
    final helper = DatabaseHelper.instance;
    await helper.initCustomDB(inMemoryDatabasePath);
    return helper;
  }

  NetworkAuditRecord makeRecord({
    required AuditLocation location,
    required String date,
    required String networkType,
    String channel = 'Ch 36',
    int signalDbm = -62,
    String? evidenceImagePath,
  }) {
    return NetworkAuditRecord(
      locationId: int.parse(location.id),
      date: date,
      networkType: networkType,
      ssid: networkType,
      bssid: '00:1A:2B:3C:4D:5F',
      signalDbm: signalDbm,
      pingMs: 18,
      downloadMbps: 142,
      uploadMbps: 145,
      channel: channel,
      apStatus: 'PASS',
      evidenceImagePath: evidenceImagePath,
      timestamp: DateTime.now().toIso8601String(),
    );
  }

  test(
    'restores partial progress and selects first incomplete building',
    () async {
      final helper = await createDatabaseHelper();
      addTearDown(helper.close);

      final buildings = await helper.getBuildings();
      final allLocations = await helper.getAllLocations();
      final firstBuildingLocations = allLocations
          .where((location) => location.buildingId == buildings.first.id)
          .toList();
      final secondBuildingLocations = allLocations
          .where((location) => location.buildingId == buildings[1].id)
          .toList();
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());

      for (final location in firstBuildingLocations) {
        for (final network in location.wifiTargets) {
          await helper.saveOrUpdateRecord(
            makeRecord(location: location, date: today, networkType: network),
          );
        }
      }

      final partialLocation = secondBuildingLocations.first;
      final firstNetwork = partialLocation.wifiTargets.first;
      await helper.saveOrUpdateRecord(
        makeRecord(
          location: partialLocation,
          date: today,
          networkType: firstNetwork,
          channel: 'Ch 44',
        ),
      );

      final restartedController = AuditStateController.forTesting(
        dbHelper: helper,
      );
      await restartedController.loadTemplates();

      final restoredRecord = restartedController.getRecordForLocationAndNetwork(
        partialLocation.id,
        firstNetwork,
      );
      expect(restoredRecord, isNotNull);
      expect(restoredRecord!.telemetry.channel, 'Ch 44');
      expect(
        restartedController.isLocationFullyAudited(partialLocation),
        isFalse,
      );
      expect(restartedController.selectedBuildingId, buildings[1].id);

      final tomorrow = DateTime.now().add(const Duration(days: 1));
      await restartedController.loadTodayAuditRecords(now: tomorrow);
      expect(
        restartedController.getRecordForLocationAndNetwork(
          partialLocation.id,
          firstNetwork,
        ),
        isNull,
      );
      expect(restartedController.selectedBuildingId, buildings.first.id);
      expect(await helper.getRecordsForDate(today), isNotEmpty);
    },
  );

  test(
    'updates same-day network record without creating a duplicate',
    () async {
      final helper = await createDatabaseHelper();
      addTearDown(helper.close);

      final location = (await helper.getAllLocations()).first;
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final network = location.wifiTargets.first;
      final initialId = await helper.saveOrUpdateRecord(
        makeRecord(location: location, date: today, networkType: network),
      );

      final updatedId = await helper.saveOrUpdateRecord(
        makeRecord(
          location: location,
          date: today,
          networkType: network.toUpperCase(),
          channel: 'Ch 149',
          signalDbm: -50,
        ),
      );

      final records = await helper.getRecordsForLocationAndDate(
        int.parse(location.id),
        today,
      );
      expect(records, hasLength(1));
      expect(updatedId, initialId);
      expect(records.single.signalDbm, -50);
      expect(records.single.channel, 'Ch 149');
    },
  );

  test(
    'saving through controller persists the full telemetry record',
    () async {
      final helper = await createDatabaseHelper();
      addTearDown(helper.close);

      final controller = AuditStateController.forTesting(dbHelper: helper);
      await controller.loadTemplates();
      final location = controller.locations.first;
      final network = location.wifiTargets.first;

      await controller.saveAuditRecord(
        locationId: location.id,
        networkType: network,
        telemetry: WifiTelemetry(
          ssid: network,
          bssid: '00:11:22:33:44:55',
          signalDbm: -48,
          pingMs: 12,
          downloadMbps: 300,
          uploadMbps: 150,
          channel: 'Ch 157',
        ),
        apStatus: 'PASS',
        evidenceImagePath: 'evidence/test.png',
      );

      final restartedController = AuditStateController.forTesting(
        dbHelper: helper,
      );
      await restartedController.loadTemplates();

      final restored = restartedController.getRecordForLocationAndNetwork(
        location.id,
        network,
      );
      expect(restored, isNotNull);
      expect(restored!.telemetry.ssid, network);
      expect(restored.telemetry.channel, 'Ch 157');
      expect(restored.evidenceImagePath, 'evidence/test.png');
      expect(restartedController.isLocationFullyAudited(location), isFalse);
    },
  );

  test('loads and deletes persisted report files from history', () async {
    final helper = await createDatabaseHelper();
    addTearDown(helper.close);
    final directory = await Directory.systemTemp.createTemp('wifi_report_');
    addTearDown(() => directory.delete(recursive: true));
    final reportFile = File(path.join(directory.path, 'daily.pdf'));
    await reportFile.writeAsBytes([1, 2, 3]);
    final reportId = await helper.addReport(
      ReportFile(
        fileName: 'daily.pdf',
        filePath: reportFile.path,
        fileType: 'pdf',
        createdDate: '2026-10-28 12:00:00',
        fileSizeMb: 0.01,
      ),
    );

    final controller = AuditStateController.forTesting(dbHelper: helper);
    await controller.loadReportFiles();

    expect(controller.reportFiles, hasLength(1));
    expect(controller.reportFiles.single.id, reportId);
    expect(controller.reportFiles.single.fileName, 'daily.pdf');

    await controller.deleteReportFiles([reportFile.path]);

    expect(controller.reportFiles, isEmpty);
    expect(await helper.getReports(), isEmpty);
    expect(await reportFile.exists(), isFalse);
  });

  test(
    'upgrades existing version 3 databases with the channel column',
    () async {
      final helper = DatabaseHelper.instance;
      final directory = await Directory.systemTemp.createTemp(
        'wifi_audit_migration_',
      );
      final databasePath = path.join(directory.path, 'audit.db');
      addTearDown(() async {
        await helper.close();
        await directory.delete(recursive: true);
      });

      await helper.initCustomDB(databasePath, version: 3);
      final location = (await helper.getAllLocations()).first;
      await helper.close();
      await helper.initCustomDB(databasePath, version: 4);

      final date = DateFormat('yyyy-MM-dd').format(DateTime.now());
      await helper.saveOrUpdateRecord(
        makeRecord(
          location: location,
          date: date,
          networkType: location.wifiTargets.first,
          channel: 'Ch 161',
        ),
      );
      final records = await helper.getRecordsForLocationAndDate(
        int.parse(location.id),
        date,
      );
      expect(records.single.channel, 'Ch 161');
    },
  );
}
