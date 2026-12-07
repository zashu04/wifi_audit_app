class BuildingSheet {
  final String id;
  final String name;

  BuildingSheet({
    required this.id,
    required this.name,
  });

  BuildingSheet copyWith({
    String? id,
    String? name,
  }) {
    return BuildingSheet(
      id: id ?? this.id,
      name: name ?? this.name,
    );
  }

  Map<String, dynamic> toMap() {
    final parsedId = int.tryParse(id);
    return {
      'id':? parsedId,
      'name': name,
    };
  }

  factory BuildingSheet.fromMap(Map<String, dynamic> map) {
    return BuildingSheet(
      id: map['id'].toString(),
      name: map['name'] as String,
    );
  }
}
