import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wifi_audit_app/models/saved_checklist.dart';
import 'package:wifi_audit_app/services/database_helper.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('test db open with ffi', () async {
    final db = await openDatabase(inMemoryDatabasePath, version: 1);
    expect(db.isOpen, isTrue);
    await db.close();
  });

  test('saves one checklist per building and date', () async {
    final dbHelper = DatabaseHelper.instance;
    await dbHelper.initCustomDB(inMemoryDatabasePath);
    addTearDown(dbHelper.close);

    final savedAt = DateTime(2026, 10, 22, 15);
    final checklist = SavedChecklist(
      buildingId: '1',
      buildingName: 'North Campus',
      savedAt: savedAt,
      completedLocations: 2,
      totalLocations: 2,
      snapshotJson: '[]',
    );

    final id = await dbHelper.saveChecklist(checklist);
    await dbHelper.saveChecklist(
      SavedChecklist(
        buildingId: '1',
        buildingName: 'North Campus Updated',
        savedAt: savedAt.add(const Duration(hours: 1)),
        completedLocations: 2,
        totalLocations: 2,
        snapshotJson: '[{"locationName":"Room 1"}]',
      ),
    );

    final history = await dbHelper.getSavedChecklists();
    expect(history, hasLength(1));
    expect(history.single.id, id);
    expect(history.single.buildingName, 'North Campus Updated');
    expect(history.single.snapshotJson, contains('Room 1'));
  });
}
