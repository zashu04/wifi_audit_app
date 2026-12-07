import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import '../models/building_sheet.dart';
import '../models/audit_location.dart';
import '../models/network_audit_record.dart';
import '../models/report_file.dart';
import '../models/saved_checklist.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  /// Internal constructor for custom instance/database testing.
  @visibleForTesting
  DatabaseHelper.withDatabase(Database db) {
    _database = db;
  }

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('wifi_audit.db');
    return _database!;
  }

  /// Closes any open database instance and resets the cached reference.
  Future<void> close() async {
    if (_database != null && _database!.isOpen) {
      await _database!.close();
    }
    _database = null;
  }

  /// Injects a database instance directly (for testing).
  @visibleForTesting
  void setDatabaseForTesting(Database? db) {
    _database = db;
  }

  /// Initializes a database at a specific path with a specific version (for testing migrations).
  @visibleForTesting
  Future<Database> initCustomDB(String path, {int version = 4}) async {
    await close();
    _database = await openDatabase(
      path,
      version: version,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
      onConfigure: _onConfigure,
    );
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 4,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
      onConfigure: _onConfigure,
    );
  }

  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE buildings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        display_order INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1
      )
    ''');

    if (version < 2) {
      // Legacy V1 locations schema (without wifi_targets)
      await db.execute('''
        CREATE TABLE locations (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          building_id INTEGER NOT NULL,
          level TEXT NOT NULL,
          location_name TEXT NOT NULL,
          is_dual_network INTEGER NOT NULL DEFAULT 1,
          is_active INTEGER NOT NULL DEFAULT 1,
          display_order INTEGER NOT NULL DEFAULT 0,
          FOREIGN KEY (building_id) REFERENCES buildings (id) ON DELETE CASCADE
        )
      ''');
    } else {
      // V2 locations schema with wifi_targets JSON column
      await db.execute('''
        CREATE TABLE locations (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          building_id INTEGER NOT NULL,
          level TEXT NOT NULL,
          location_name TEXT NOT NULL,
          wifi_targets TEXT NOT NULL DEFAULT '[]',
          is_dual_network INTEGER NOT NULL DEFAULT 1,
          is_active INTEGER NOT NULL DEFAULT 1,
          display_order INTEGER NOT NULL DEFAULT 0,
          FOREIGN KEY (building_id) REFERENCES buildings (id) ON DELETE CASCADE
        )
      ''');
    }

    await db.execute('''
      CREATE TABLE audit_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        location_id INTEGER NOT NULL,
        date TEXT NOT NULL,
        network_type TEXT NOT NULL,
        ssid TEXT NOT NULL,
        bssid TEXT NOT NULL,
        signal_dbm INTEGER NOT NULL,
        ping_ms REAL NOT NULL,
        download_mbps REAL NOT NULL,
        upload_mbps REAL NOT NULL,
        ${version >= 4 ? "channel TEXT NOT NULL DEFAULT ''," : ""}
        ap_status TEXT NOT NULL,
        evidence_image_path TEXT,
        timestamp TEXT NOT NULL,
        FOREIGN KEY (location_id) REFERENCES locations (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE reports_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        file_name TEXT NOT NULL,
        file_path TEXT NOT NULL,
        file_type TEXT NOT NULL,
        created_date TEXT NOT NULL,
        file_size_mb REAL NOT NULL
      )
    ''');

    if (version >= 3) {
      await _createSavedChecklistsTable(db);
    }

    await _seedInitialData(db, version: version);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _migrateToV2(db);
    }
    if (oldVersion < 3) {
      await _createSavedChecklistsTable(db);
    }
    if (oldVersion < 4) {
      await db.execute(
        "ALTER TABLE audit_records ADD COLUMN channel TEXT NOT NULL DEFAULT ''",
      );
    }
  }

  Future<void> _createSavedChecklistsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE saved_checklists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        building_id TEXT NOT NULL,
        building_name TEXT NOT NULL,
        saved_date TEXT NOT NULL,
        saved_at TEXT NOT NULL,
        completed_locations INTEGER NOT NULL,
        total_locations INTEGER NOT NULL,
        snapshot_json TEXT NOT NULL,
        UNIQUE (building_id, saved_date)
      )
    ''');
  }

  Future<void> _migrateToV2(Database db) async {
    // 1. Add wifi_targets column if missing
    final columns = await db.rawQuery('PRAGMA table_info(locations)');
    final hasWifiTargets = columns.any((c) => c['name'] == 'wifi_targets');
    if (!hasWifiTargets) {
      await db.execute(
        "ALTER TABLE locations ADD COLUMN wifi_targets TEXT NOT NULL DEFAULT '[]'",
      );
    }

    // 2. Safely populate wifi_targets for existing rows preserving data
    final dualTargetsJson = jsonEncode(['Protasco Wi-Fi', 'De Centrum Wi-Fi']);
    final singleTargetJson = jsonEncode(['Protasco Wi-Fi']);

    final hasDualCol = columns.any((c) => c['name'] == 'is_dual_network');
    if (hasDualCol) {
      await db.rawUpdate(
        'UPDATE locations SET wifi_targets = ? WHERE is_dual_network = 1 AND (wifi_targets IS NULL OR wifi_targets = "" OR wifi_targets = "[]")',
        [dualTargetsJson],
      );
      await db.rawUpdate(
        'UPDATE locations SET wifi_targets = ? WHERE (is_dual_network = 0 OR is_dual_network IS NULL) AND (wifi_targets IS NULL OR wifi_targets = "" OR wifi_targets = "[]")',
        [singleTargetJson],
      );
    } else {
      await db.rawUpdate(
        'UPDATE locations SET wifi_targets = ? WHERE wifi_targets IS NULL OR wifi_targets = "" OR wifi_targets = "[]"',
        [dualTargetsJson],
      );
    }
  }

  Future<void> _seedInitialData(Database db, {int version = 2}) async {
    // 1. Buildings
    final b1 = await db.insert('buildings', {
      'name': 'Block 1',
      'display_order': 0,
      'is_active': 1,
    });
    final b2 = await db.insert('buildings', {
      'name': 'ITIDI',
      'display_order': 1,
      'is_active': 1,
    });
    final b3 = await db.insert('buildings', {
      'name': 'Block 5',
      'display_order': 2,
      'is_active': 1,
    });

    final dualTargetsJson = jsonEncode(['Protasco Wi-Fi', 'De Centrum Wi-Fi']);
    final singleTargetJson = jsonEncode(['Protasco Wi-Fi']);

    // 2. Locations for Block 1
    await db.insert('locations', {
      'building_id': b1,
      'level': 'Level 1',
      'location_name': 'Sales Dept',
      if (version >= 2) 'wifi_targets': dualTargetsJson,
      'is_dual_network': 1,
      'is_active': 1,
      'display_order': 0,
    });
    await db.insert('locations', {
      'building_id': b1,
      'level': 'Level 1',
      'location_name': 'Meeting Room A',
      if (version >= 2) 'wifi_targets': singleTargetJson,
      'is_dual_network': 0,
      'is_active': 1,
      'display_order': 1,
    });
    await db.insert('locations', {
      'building_id': b1,
      'level': 'Level 2',
      'location_name': 'IT Office',
      if (version >= 2) 'wifi_targets': dualTargetsJson,
      'is_dual_network': 1,
      'is_active': 1,
      'display_order': 2,
    });
    await db.insert('locations', {
      'building_id': b1,
      'level': 'Level 2',
      'location_name': 'Server Room',
      if (version >= 2) 'wifi_targets': dualTargetsJson,
      'is_dual_network': 1,
      'is_active': 1,
      'display_order': 3,
    });

    // 3. Locations for ITIDI
    await db.insert('locations', {
      'building_id': b2,
      'level': 'Level 1',
      'location_name': 'Main Lobby',
      if (version >= 2) 'wifi_targets': dualTargetsJson,
      'is_dual_network': 1,
      'is_active': 1,
      'display_order': 0,
    });
    await db.insert('locations', {
      'building_id': b2,
      'level': 'Level 1',
      'location_name': 'Training Room 1',
      if (version >= 2) 'wifi_targets': dualTargetsJson,
      'is_dual_network': 1,
      'is_active': 1,
      'display_order': 1,
    });
    await db.insert('locations', {
      'building_id': b2,
      'level': 'Level 2',
      'location_name': 'Executive Suite',
      if (version >= 2) 'wifi_targets': singleTargetJson,
      'is_dual_network': 0,
      'is_active': 1,
      'display_order': 2,
    });

    // 4. Locations for Block 5
    await db.insert('locations', {
      'building_id': b3,
      'level': 'Level 1',
      'location_name': 'Engineering Lab',
      if (version >= 2) 'wifi_targets': dualTargetsJson,
      'is_dual_network': 1,
      'is_active': 1,
      'display_order': 0,
    });
    await db.insert('locations', {
      'building_id': b3,
      'level': 'Level 2',
      'location_name': 'Cafeteria',
      if (version >= 2) 'wifi_targets': dualTargetsJson,
      'is_dual_network': 1,
      'is_active': 1,
      'display_order': 1,
    });
  }

  // --- Buildings CRUD ---
  Future<List<BuildingSheet>> getBuildings({bool onlyActive = false}) async {
    final db = await database;
    final where = onlyActive ? 'is_active = 1' : null;
    final result = await db.query(
      'buildings',
      where: where,
      orderBy: 'display_order ASC, id ASC',
    );
    return result.map((e) => BuildingSheet.fromMap(e)).toList();
  }

  Future<int> addBuilding(String name) async {
    final db = await database;
    final maxOrder =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT MAX(display_order) FROM buildings'),
        ) ??
        0;
    return await db.insert('buildings', {
      'name': name,
      'display_order': maxOrder + 1,
      'is_active': 1,
    });
  }

  Future<int> updateBuilding(BuildingSheet building) async {
    final db = await database;
    final parsedId = int.tryParse(building.id) ?? building.id;
    final map = building.toMap()..remove('id');
    return await db.update(
      'buildings',
      map,
      where: 'id = ?',
      whereArgs: [parsedId],
    );
  }

  Future<int> deleteBuilding(dynamic id) async {
    final db = await database;
    final parsedId = int.tryParse(id.toString()) ?? id;
    return await db.delete('buildings', where: 'id = ?', whereArgs: [parsedId]);
  }

  // --- Locations CRUD ---
  Future<List<AuditLocation>> getLocationsForBuilding(
    dynamic buildingId, {
    bool onlyActive = false,
  }) async {
    final db = await database;
    final parsedBuildingId = int.tryParse(buildingId.toString()) ?? buildingId;
    String whereClause = 'building_id = ?';
    List<dynamic> whereArgs = [parsedBuildingId];
    if (onlyActive) {
      whereClause += ' AND is_active = 1';
    }
    final result = await db.query(
      'locations',
      where: whereClause,
      whereArgs: whereArgs,
      orderBy: 'level ASC, display_order ASC, id ASC',
    );
    return result.map((e) => AuditLocation.fromMap(e)).toList();
  }

  Future<List<AuditLocation>> getAllLocations({bool onlyActive = false}) async {
    final db = await database;
    final where = onlyActive ? 'is_active = 1' : null;
    final result = await db.query(
      'locations',
      where: where,
      orderBy: 'building_id ASC, level ASC, display_order ASC, id ASC',
    );
    return result.map((e) => AuditLocation.fromMap(e)).toList();
  }

  Future<int> addLocation(AuditLocation location) async {
    final db = await database;
    final map = location.toMap()..remove('id');
    if (!map.containsKey('display_order')) {
      final parsedBuildingId =
          int.tryParse(location.buildingId.toString()) ?? location.buildingId;
      final maxOrder =
          Sqflite.firstIntValue(
            await db.rawQuery(
              'SELECT MAX(display_order) FROM locations WHERE building_id = ?',
              [parsedBuildingId],
            ),
          ) ??
          0;
      map['display_order'] = maxOrder + 1;
    }
    return await db.insert('locations', map);
  }

  Future<int> updateLocation(AuditLocation location) async {
    final db = await database;
    final map = location.toMap()..remove('id');
    final parsedId = int.tryParse(location.id) ?? location.id;
    return await db.update(
      'locations',
      map,
      where: 'id = ?',
      whereArgs: [parsedId],
    );
  }

  Future<int> deleteLocation(dynamic id) async {
    final db = await database;
    final parsedId = int.tryParse(id.toString()) ?? id;
    return await db.delete('locations', where: 'id = ?', whereArgs: [parsedId]);
  }

  // --- Audit Records CRUD ---
  Future<List<NetworkAuditRecord>> getRecordsForDate(String date) async {
    final db = await database;
    final result = await db.query(
      'audit_records',
      where: 'date = ?',
      whereArgs: [date],
    );
    return result.map((e) => NetworkAuditRecord.fromMap(e)).toList();
  }

  Future<List<NetworkAuditRecord>> getRecordsForLocationAndDate(
    int locationId,
    String date,
  ) async {
    final db = await database;
    final result = await db.query(
      'audit_records',
      where: 'location_id = ? AND date = ?',
      whereArgs: [locationId, date],
    );
    return result.map((e) => NetworkAuditRecord.fromMap(e)).toList();
  }

  Future<int> saveOrUpdateRecord(NetworkAuditRecord record) async {
    final db = await database;
    return db.transaction((txn) async {
      final existing = await txn.query(
        'audit_records',
        columns: ['id'],
        where:
            'location_id = ? AND date = ? AND LOWER(network_type) = LOWER(?)',
        whereArgs: [record.locationId, record.date, record.networkType],
        orderBy: 'id ASC',
      );
      final map = record.toMap()..remove('id');
      if (existing.isNotEmpty) {
        final existingId = existing.first['id'] as int;
        if (existing.length > 1) {
          final duplicateIds = existing
              .skip(1)
              .map((row) => row['id'] as int)
              .toList();
          final placeholders = List.filled(duplicateIds.length, '?').join(',');
          await txn.delete(
            'audit_records',
            where: 'id IN ($placeholders)',
            whereArgs: duplicateIds,
          );
        }
        await txn.update(
          'audit_records',
          map,
          where: 'id = ?',
          whereArgs: [existingId],
        );
        return existingId;
      }
      return txn.insert('audit_records', map);
    });
  }

  Future<List<NetworkAuditRecord>> getRecordsForBuildingAndDate(
    int buildingId,
    String date,
  ) async {
    final db = await database;
    final result = await db.rawQuery(
      '''
      SELECT ar.* FROM audit_records ar
      INNER JOIN locations loc ON ar.location_id = loc.id
      WHERE loc.building_id = ? AND ar.date = ?
    ''',
      [buildingId, date],
    );
    return result.map((e) => NetworkAuditRecord.fromMap(e)).toList();
  }

  // --- Reports History ---
  Future<List<ReportFile>> getReports() async {
    final db = await database;
    final result = await db.query(
      'reports_history',
      orderBy: 'created_date DESC',
    );
    return result.map((e) => ReportFile.fromMap(e)).toList();
  }

  Future<int> addReport(ReportFile report) async {
    final db = await database;
    final map = report.toMap()..remove('id');
    return await db.insert('reports_history', map);
  }

  Future<int> deleteReport(int id) async {
    final db = await database;
    return await db.delete('reports_history', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> deleteReports(List<int> ids) async {
    if (ids.isEmpty) return 0;
    final db = await database;
    final placeholders = List.filled(ids.length, '?').join(',');
    return await db.delete(
      'reports_history',
      where: 'id IN ($placeholders)',
      whereArgs: ids,
    );
  }

  Future<List<SavedChecklist>> getSavedChecklists() async {
    final db = await database;
    final result = await db.query('saved_checklists', orderBy: 'saved_at DESC');
    return result.map((row) => SavedChecklist.fromMap(row)).toList();
  }

  Future<int> saveChecklist(SavedChecklist checklist) async {
    final db = await database;
    return db.transaction((txn) async {
      final existing = await txn.query(
        'saved_checklists',
        columns: ['id'],
        where: 'building_id = ? AND saved_date = ?',
        whereArgs: [
          checklist.buildingId,
          checklist.savedAt.toIso8601String().substring(0, 10),
        ],
        limit: 1,
      );
      final values = checklist.toMap()..remove('id');
      if (existing.isNotEmpty) {
        final id = existing.first['id'] as int;
        await txn.update(
          'saved_checklists',
          values,
          where: 'id = ?',
          whereArgs: [id],
        );
        return id;
      }
      return txn.insert('saved_checklists', values);
    });
  }

  Future<int> deleteSavedChecklist(int id) async {
    final db = await database;
    return await db.delete('saved_checklists', where: 'id = ?', whereArgs: [id]);
  }

  /// Imports a template layout replacing all existing buildings and locations.
  Future<void> importTemplateReplace({
    required List<BuildingSheet> buildings,
    required List<AuditLocation> locations,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('locations');
      await txn.delete('buildings');

      final Map<String, int> oldToNewBuildingIds = {};

      for (int i = 0; i < buildings.length; i++) {
        final b = buildings[i];
        final newId = await txn.insert('buildings', {
          'name': b.name,
          'display_order': i,
          'is_active': 1,
        });
        oldToNewBuildingIds[b.id] = newId;
      }

      for (int i = 0; i < locations.length; i++) {
        final loc = locations[i];
        final targetBuildingId = oldToNewBuildingIds[loc.buildingId] ??
            (buildings.isNotEmpty ? oldToNewBuildingIds[buildings.first.id]! : 1);

        await txn.insert('locations', {
          'building_id': targetBuildingId,
          'level': loc.level,
          'location_name': loc.locationName,
          'wifi_targets': jsonEncode(loc.wifiTargets),
          'is_dual_network': loc.wifiTargets.length > 1 ? 1 : 0,
          'is_active': loc.isActive ? 1 : 0,
          'display_order': i,
        });
      }
    });
  }

  /// Imports a template layout merging new buildings and locations with existing ones.
  Future<void> importTemplateMerge({
    required List<BuildingSheet> buildings,
    required List<AuditLocation> locations,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      final existingBuildings = await txn.query('buildings');
      final Map<String, int> buildingNameToId = {
        for (final row in existingBuildings)
          (row['name'] as String).toLowerCase(): row['id'] as int,
      };

      final Map<String, int> oldToNewBuildingIds = {};
      final maxOrder = Sqflite.firstIntValue(
            await txn.rawQuery('SELECT MAX(display_order) FROM buildings'),
          ) ??
          0;
      var currentOrder = maxOrder;

      for (final b in buildings) {
        final lower = b.name.toLowerCase();
        if (buildingNameToId.containsKey(lower)) {
          oldToNewBuildingIds[b.id] = buildingNameToId[lower]!;
        } else {
          currentOrder++;
          final newId = await txn.insert('buildings', {
            'name': b.name,
            'display_order': currentOrder,
            'is_active': 1,
          });
          buildingNameToId[lower] = newId;
          oldToNewBuildingIds[b.id] = newId;
        }
      }

      for (final loc in locations) {
        final targetBuildingId = oldToNewBuildingIds[loc.buildingId];
        if (targetBuildingId == null) continue;

        // Check if location with same name & level already exists in this building
        final existingLocs = await txn.query(
          'locations',
          where: 'building_id = ? AND LOWER(level) = LOWER(?) AND LOWER(location_name) = LOWER(?)',
          whereArgs: [targetBuildingId, loc.level, loc.locationName],
        );

        if (existingLocs.isEmpty) {
          final maxLocOrder = Sqflite.firstIntValue(
                await txn.rawQuery(
                  'SELECT MAX(display_order) FROM locations WHERE building_id = ?',
                  [targetBuildingId],
                ),
              ) ??
              0;
          await txn.insert('locations', {
            'building_id': targetBuildingId,
            'level': loc.level,
            'location_name': loc.locationName,
            'wifi_targets': jsonEncode(loc.wifiTargets),
            'is_dual_network': loc.wifiTargets.length > 1 ? 1 : 0,
            'is_active': loc.isActive ? 1 : 0,
            'display_order': maxLocOrder + 1,
          });
        }
      }
    });
  }
}