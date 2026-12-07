import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/building_sheet.dart';
import '../models/audit_location.dart';
import '../models/wifi_telemetry.dart';
import '../models/audit_record.dart';
import '../models/network_audit_record.dart';
import '../models/report_file_item.dart';
import '../models/report_file.dart';
import '../models/saved_checklist.dart';
import '../models/template_layout.dart';
import '../services/database_helper.dart';
import '../services/storage_service.dart';

/// Central state controller for the audit app.
/// Templates (buildings & locations) are persisted locally in SQLite via [DatabaseHelper].
class AuditStateController extends ChangeNotifier {
  static AuditStateController? _instance;
  static AuditStateController get instance =>
      _instance ??= AuditStateController._();

  final DatabaseHelper _dbHelper;
  final StorageService _storageService = StorageService.instance;

  AuditStateController._({DatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  /// Visible for unit/integration testing with a mock or customized [DatabaseHelper].
  @visibleForTesting
  factory AuditStateController.forTesting({DatabaseHelper? dbHelper}) {
    return AuditStateController._(dbHelper: dbHelper);
  }

  /// Reset the singleton instance (primarily for tests).
  @visibleForTesting
  static void resetInstanceForTesting([AuditStateController? newInstance]) {
    _instance = newInstance;
  }

  // ── State ────────────────────────────────────────────────────────────────────
  final List<BuildingSheet> _buildings = [];
  final List<AuditLocation> _locations = [];

  /// locationId → list of completed AuditRecords (one per SSID audited)
  final Map<String, List<AuditRecord>> _recordsByLocation = {};

  final List<ReportFileItem> _reportFiles = [];
  final List<SavedChecklist> _savedChecklists = [];

  /// ID of the building currently selected in the building filter pills.
  /// Empty string when no buildings exist.
  String _selectedBuildingId = '';

  bool _hasLoaded = false;
  bool _hasLoadedSavedChecklists = false;
  bool _hasLoadedReportFiles = false;
  String? _loadedAuditDate;

  // ── Getters ───────────────────────────────────────────────────────────────────
  List<BuildingSheet> get buildings => List.unmodifiable(_buildings);
  List<AuditLocation> get locations => List.unmodifiable(_locations);
  List<ReportFileItem> get reportFiles => List.unmodifiable(_reportFiles);
  List<SavedChecklist> get savedChecklists =>
      List.unmodifiable(_savedChecklists);
  String get selectedBuildingId => _selectedBuildingId;
  bool get hasLoaded => _hasLoaded;

  bool get hasBuildings => _buildings.isNotEmpty;

  BuildingSheet? get selectedBuilding {
    if (_buildings.isEmpty) return null;
    try {
      return _buildings.firstWhere((b) => b.id == _selectedBuildingId);
    } catch (_) {
      return _buildings.first;
    }
  }

  List<AuditLocation> get locationsForSelectedBuilding =>
      _locations.where((l) => l.buildingId == _selectedBuildingId).toList();

  List<AuditLocation> get activeLocationsForSelectedBuilding => _locations
      .where((l) => l.buildingId == _selectedBuildingId && l.isActive)
      .toList();

  // ── Template Loading & Persistence ───────────────────────────────────────────
  /// Loads saved templates from SQLite into memory.
  Future<void> loadTemplates({bool forceReload = false}) async {
    if (_hasLoaded && !forceReload) return;

    final dbBuildings = await _dbHelper.getBuildings();
    final dbLocations = await _dbHelper.getAllLocations();

    _buildings.clear();
    _buildings.addAll(dbBuildings);

    _locations.clear();
    _locations.addAll(dbLocations);

    await loadTodayAuditRecords();

    if (_buildings.isNotEmpty) {
      if (_selectedBuildingId.isEmpty ||
          !_buildings.any((b) => b.id == _selectedBuildingId)) {
        _selectedBuildingId = _buildings.first.id;
      }
    } else {
      _selectedBuildingId = '';
    }

    _hasLoaded = true;
    notifyListeners();
  }

  Future<void> loadTodayAuditRecords({DateTime? now}) async {
    final date = DateFormat('yyyy-MM-dd').format(now ?? DateTime.now());
    if (_loadedAuditDate == date) return;

    final records = await _dbHelper.getRecordsForDate(date);
    _recordsByLocation.clear();
    for (final storedRecord in records) {
      final locationId = storedRecord.locationId.toString();
      final timestamp = DateTime.tryParse(storedRecord.timestamp);
      final auditRecord = AuditRecord(
        locationId: locationId,
        networkType: storedRecord.networkType,
        telemetry: WifiTelemetry(
          ssid: storedRecord.ssid,
          bssid: storedRecord.bssid,
          signalDbm: storedRecord.signalDbm,
          pingMs: storedRecord.pingMs.round(),
          downloadMbps: storedRecord.downloadMbps,
          uploadMbps: storedRecord.uploadMbps,
          channel: storedRecord.channel,
        ),
        apStatus: storedRecord.apStatus,
        evidenceImagePath: storedRecord.evidenceImagePath,
        date: timestamp ?? DateTime.parse(date),
      );
      _recordsByLocation.putIfAbsent(locationId, () => []).add(auditRecord);
    }
    _loadedAuditDate = date;
    _selectFirstIncompleteBuilding();
    notifyListeners();
  }

  void _selectFirstIncompleteBuilding() {
    for (final building in _buildings) {
      final hasIncompleteLocation = _locations.any(
        (location) =>
            location.buildingId == building.id &&
            location.isActive &&
            !isLocationFullyAudited(location),
      );
      if (hasIncompleteLocation) {
        _selectedBuildingId = building.id;
        return;
      }
    }
  }

  /// Reloads templates directly from SQLite.
  Future<void> reloadTemplates() => loadTemplates(forceReload: true);

  Future<void> loadSavedChecklists({bool forceReload = false}) async {
    if (_hasLoadedSavedChecklists && !forceReload) return;
    final saved = await _dbHelper.getSavedChecklists();
    _savedChecklists
      ..clear()
      ..addAll(saved);
    _hasLoadedSavedChecklists = true;
    notifyListeners();
  }

  Future<void> loadReportFiles({bool forceReload = false}) async {
    if (_hasLoadedReportFiles && !forceReload) return;
    final reports = await _dbHelper.getReports();
    _reportFiles
      ..clear()
      ..addAll(reports.map(_toReportFileItem));
    _hasLoadedReportFiles = true;
    notifyListeners();
  }

  ReportFileItem _toReportFileItem(ReportFile report) {
    return ReportFileItem(
      id: report.id,
      fileName: report.fileName,
      filePath: report.filePath,
      fileType: report.fileType,
      fileSize: '${report.fileSizeMb.toStringAsFixed(2)} MB',
      createdDate: DateTime.parse(report.createdDate),
    );
  }

  Future<SavedChecklist> saveChecklist({
    required List<BuildingSheet> buildings,
    required List<AuditLocation> locations,
  }) async {
    final savedAt = DateTime.now();
    final snapshot = buildings.map((building) {
      final buildingLocations = locations
          .where((location) => location.buildingId == building.id)
          .map((location) {
            final records = getRecordsForLocation(location.id);
            return {
              'level': location.level,
              'locationName': location.locationName,
              'networks': location.wifiTargets.map((networkName) {
                final record = records.where(
                  (item) =>
                      item.networkType.toLowerCase() ==
                      networkName.toLowerCase(),
                );
                if (record.isEmpty) {
                  return {'name': networkName, 'completed': false};
                }
                final auditRecord = record.first;
                return {
                  'name': networkName,
                  'completed': true,
                  'apStatus': auditRecord.apStatus,
                  'evidenceImagePath': auditRecord.evidenceImagePath,
                  'date': auditRecord.date.toIso8601String(),
                  'telemetry': {
                    'ssid': auditRecord.telemetry.ssid,
                    'bssid': auditRecord.telemetry.bssid,
                    'signalDbm': auditRecord.telemetry.signalDbm,
                    'pingMs': auditRecord.telemetry.pingMs,
                    'downloadMbps': auditRecord.telemetry.downloadMbps,
                    'uploadMbps': auditRecord.telemetry.uploadMbps,
                    'channel': auditRecord.telemetry.channel,
                  },
                };
              }).toList(),
            };
          })
          .toList();
      return {
        'buildingId': building.id,
        'buildingName': building.name,
        'locations': buildingLocations,
      };
    }).toList();

    final completedLocations = locations.where(isLocationFullyAudited).length;
    final checklist = SavedChecklist(
      buildingId: 'all',
      buildingName: 'All Buildings',
      savedAt: savedAt,
      completedLocations: completedLocations,
      totalLocations: locations.length,
      snapshotJson: jsonEncode(snapshot),
    );
    final id = await _dbHelper.saveChecklist(checklist);
    final saved = checklist.copyWith(id: id);
    final existingIndex = _savedChecklists.indexWhere((item) => item.id == id);
    if (existingIndex == -1) {
      _savedChecklists.insert(0, saved);
    } else {
      _savedChecklists[existingIndex] = saved;
    }
    _savedChecklists.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    notifyListeners();
    return saved;
  }

  // ── Audit Record Helpers ──────────────────────────────────────────────────────
  List<AuditRecord> getRecordsForLocation(String locationId) =>
      _recordsByLocation[locationId] ?? [];

  AuditRecord? getRecordForLocationAndNetwork(
    String locationId,
    String ssidName,
  ) {
    final list = _recordsByLocation[locationId];
    if (list == null) return null;
    try {
      return list.firstWhere(
        (r) => r.networkType.toLowerCase() == ssidName.toLowerCase(),
      );
    } catch (_) {
      return null;
    }
  }

  /// How many of the location's configured SSIDs have been audited today.
  int auditedCountForLocation(String locationId) =>
      (_recordsByLocation[locationId] ?? []).length;

  /// True only when every configured SSID for this location has a saved record.
  bool isLocationFullyAudited(AuditLocation location) {
    final records = _recordsByLocation[location.id] ?? [];
    return location.wifiTargets.every(
      (network) => records.any(
        (record) => record.networkType.toLowerCase() == network.toLowerCase(),
      ),
    );
  }

  Future<void> saveAuditRecord({
    required String locationId,
    required String networkType,
    required WifiTelemetry telemetry,
    required String apStatus,
    String? evidenceImagePath,
  }) async {
    final parsedLocationId = int.tryParse(locationId);
    if (parsedLocationId == null) {
      throw ArgumentError.value(
        locationId,
        'locationId',
        'Must be a numeric database location ID',
      );
    }

    final now = DateTime.now();
    final date = DateFormat('yyyy-MM-dd').format(now);
    if (_loadedAuditDate != date) {
      await loadTodayAuditRecords(now: now);
    }

    final record = AuditRecord(
      locationId: locationId,
      networkType: networkType,
      telemetry: telemetry,
      apStatus: apStatus,
      evidenceImagePath: evidenceImagePath,
      date: now,
      isCompleted: true,
    );

    await _dbHelper.saveOrUpdateRecord(
      NetworkAuditRecord(
        locationId: parsedLocationId,
        date: date,
        networkType: networkType,
        ssid: telemetry.ssid,
        bssid: telemetry.bssid,
        signalDbm: telemetry.signalDbm,
        pingMs: telemetry.pingMs.toDouble(),
        downloadMbps: telemetry.downloadMbps,
        uploadMbps: telemetry.uploadMbps,
        channel: telemetry.channel,
        apStatus: apStatus,
        evidenceImagePath: evidenceImagePath,
        timestamp: now.toIso8601String(),
      ),
    );

    final list = _recordsByLocation.putIfAbsent(locationId, () => []);
    list.removeWhere(
      (r) => r.networkType.toLowerCase() == networkType.toLowerCase(),
    );
    list.add(record);
    _loadedAuditDate = date;
    notifyListeners();
  }

  /// Returns the next pending active location after [currentLocId] in the
  /// selected building. Returns null if everything is done.
  AuditLocation? getNextPendingLocation(String currentLocId) {
    final locs = activeLocationsForSelectedBuilding;
    final idx = locs.indexWhere((l) => l.id == currentLocId);
    // First try: sequential next
    if (idx != -1 && idx + 1 < locs.length) {
      return locs[idx + 1];
    }
    // Second try: any other pending location
    for (final loc in locs) {
      if (loc.id == currentLocId) continue;
      if (!isLocationFullyAudited(loc)) return loc;
    }
    return null;
  }

  // ── Building Actions ──────────────────────────────────────────────────────────
  void selectBuilding(String buildingId) {
    _selectedBuildingId = buildingId;
    notifyListeners();
  }

  Future<BuildingSheet> addBuilding(String name) async {
    final insertedId = await _dbHelper.addBuilding(name);
    final building = BuildingSheet(id: insertedId.toString(), name: name);
    _buildings.add(building);
    if (_selectedBuildingId.isEmpty) {
      _selectedBuildingId = building.id;
    }
    notifyListeners();
    return building;
  }

  Future<void> renameBuilding(String id, String newName) async {
    final idx = _buildings.indexWhere((b) => b.id == id);
    if (idx == -1) {
      throw ArgumentError('Building with id $id not found');
    }
    final updated = _buildings[idx].copyWith(name: newName);
    final rowsAffected = await _dbHelper.updateBuilding(updated);
    if (rowsAffected == 0) {
      throw StateError(
        'Failed to rename building: id $id not found in database',
      );
    }
    _buildings[idx] = updated;
    notifyListeners();
  }

  Future<void> deleteBuilding(String id) async {
    final rowsAffected = await _dbHelper.deleteBuilding(id);
    if (rowsAffected == 0) {
      throw StateError(
        'Failed to delete building: id $id not found in database',
      );
    }
    _buildings.removeWhere((b) => b.id == id);
    _locations.removeWhere((l) => l.buildingId == id);
    if (_selectedBuildingId == id) {
      _selectedBuildingId = _buildings.isNotEmpty ? _buildings.first.id : '';
    }
    notifyListeners();
  }

  // ── Location Actions ──────────────────────────────────────────────────────────
  Future<AuditLocation> addLocation({
    required String buildingId,
    required String level,
    required String locationName,
    required List<String> wifiTargets,
    required bool isActive,
  }) async {
    final temp = AuditLocation(
      id: '0',
      buildingId: buildingId,
      level: level,
      locationName: locationName,
      wifiTargets: wifiTargets,
      isActive: isActive,
    );
    final insertedId = await _dbHelper.addLocation(temp);
    final location = temp.copyWith(id: insertedId.toString());
    _locations.add(location);
    notifyListeners();
    return location;
  }

  Future<void> updateLocation(AuditLocation updated) async {
    final idx = _locations.indexWhere((l) => l.id == updated.id);
    if (idx == -1) {
      throw ArgumentError('Location with id ${updated.id} not found');
    }
    final rowsAffected = await _dbHelper.updateLocation(updated);
    if (rowsAffected == 0) {
      throw StateError(
        'Failed to update location: id ${updated.id} not found in database',
      );
    }
    _locations[idx] = updated;
    notifyListeners();
  }

  Future<void> toggleLocationActive(String locationId, bool isActive) async {
    final idx = _locations.indexWhere((l) => l.id == locationId);
    if (idx == -1) {
      throw ArgumentError('Location with id $locationId not found');
    }
    final updated = _locations[idx].copyWith(isActive: isActive);
    final rowsAffected = await _dbHelper.updateLocation(updated);
    if (rowsAffected == 0) {
      throw StateError(
        'Failed to toggle active for location: id $locationId not found in database',
      );
    }
    _locations[idx] = updated;
    notifyListeners();
  }

  Future<void> deleteLocation(String locationId) async {
    final rowsAffected = await _dbHelper.deleteLocation(locationId);
    if (rowsAffected == 0) {
      throw StateError(
        'Failed to delete location: id $locationId not found in database',
      );
    }
    _locations.removeWhere((l) => l.id == locationId);
    _recordsByLocation.remove(locationId);
    notifyListeners();
  }

  // ── Report File Actions ───────────────────────────────────────────────────────
  void addReportFile(ReportFileItem file) {
    _reportFiles.insert(0, file);
    notifyListeners();
  }

  Future<void> deleteReportFiles(List<String> filePaths) async {
    final selected = _reportFiles
        .where((file) => filePaths.contains(file.filePath))
        .toList();
    final deletedPaths = <String>[];
    for (final report in selected) {
      await _storageService.deleteFile(report.filePath);
      if (report.id != null) {
        final rowsDeleted = await _dbHelper.deleteReport(report.id!);
        if (rowsDeleted == 0) {
          throw StateError(
            'Report history entry no longer exists: ${report.fileName}',
          );
        }
      }
      deletedPaths.add(report.filePath);
    }
    if (deletedPaths.isNotEmpty) {
      _reportFiles.removeWhere((file) => deletedPaths.contains(file.filePath));
      notifyListeners();
    }
  }

  // ── Saved Checklist Actions ───────────────────────────────────────────────────
  Future<void> deleteSavedChecklist(int checklistId) async {
    final rowsAffected = await _dbHelper.deleteSavedChecklist(checklistId);
    if (rowsAffected == 0) {
      throw StateError('Checklist with id $checklistId not found in database.');
    }
    _savedChecklists.removeWhere((c) => c.id == checklistId);
    notifyListeners();
  }

  // ── Template Layout Export & Import ──────────────────────────────────────────
  String exportTemplateLayoutJson() {
    final layout = TemplateLayout(
      exportedAt: DateTime.now().toIso8601String(),
      buildings: _buildings,
      locations: _locations,
    );
    return layout.toJsonString();
  }

  Future<void> importTemplateLayout({
    required TemplateLayout layout,
    required bool replaceExisting,
  }) async {
    if (replaceExisting) {
      await _dbHelper.importTemplateReplace(
        buildings: layout.buildings,
        locations: layout.locations,
      );
    } else {
      await _dbHelper.importTemplateMerge(
        buildings: layout.buildings,
        locations: layout.locations,
      );
    }
    await loadTemplates(forceReload: true);
  }
}
