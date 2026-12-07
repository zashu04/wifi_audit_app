class SavedChecklist {
  final int? id;
  final String buildingId;
  final String buildingName;
  final DateTime savedAt;
  final int completedLocations;
  final int totalLocations;
  final String snapshotJson;

  String get fileName =>
      'checklist_${savedAt.toIso8601String().substring(0, 10)}';

  const SavedChecklist({
    this.id,
    required this.buildingId,
    required this.buildingName,
    required this.savedAt,
    required this.completedLocations,
    required this.totalLocations,
    required this.snapshotJson,
  });

  SavedChecklist copyWith({int? id}) {
    return SavedChecklist(
      id: id ?? this.id,
      buildingId: buildingId,
      buildingName: buildingName,
      savedAt: savedAt,
      completedLocations: completedLocations,
      totalLocations: totalLocations,
      snapshotJson: snapshotJson,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'building_id': buildingId,
      'building_name': buildingName,
      'saved_date': savedAt.toIso8601String().substring(0, 10),
      'saved_at': savedAt.toIso8601String(),
      'completed_locations': completedLocations,
      'total_locations': totalLocations,
      'snapshot_json': snapshotJson,
    };
  }

  factory SavedChecklist.fromMap(Map<String, dynamic> map) {
    return SavedChecklist(
      id: map['id'] as int,
      buildingId: map['building_id'] as String,
      buildingName: map['building_name'] as String,
      savedAt: DateTime.parse(map['saved_at'] as String),
      completedLocations: map['completed_locations'] as int,
      totalLocations: map['total_locations'] as int,
      snapshotJson: map['snapshot_json'] as String,
    );
  }
}
