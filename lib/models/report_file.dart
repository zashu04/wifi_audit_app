class ReportFile {
  final int? id;
  final String fileName;
  final String filePath;
  final String fileType; // "xlsx" | "pdf"
  final String createdDate; // YYYY-MM-DD HH:mm:ss
  final double fileSizeMb;

  ReportFile({
    this.id,
    required this.fileName,
    required this.filePath,
    required this.fileType,
    required this.createdDate,
    required this.fileSizeMb,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'file_name': fileName,
      'file_path': filePath,
      'file_type': fileType,
      'created_date': createdDate,
      'file_size_mb': fileSizeMb,
    };
  }

  factory ReportFile.fromMap(Map<String, dynamic> map) {
    return ReportFile(
      id: map['id'] as int?,
      fileName: map['file_name'] as String,
      filePath: map['file_path'] as String,
      fileType: map['file_type'] as String,
      createdDate: map['created_date'] as String,
      fileSizeMb: (map['file_size_mb'] as num).toDouble(),
    );
  }
}
