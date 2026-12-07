class ReportFileItem {
  final int? id;
  final String fileName;
  final String filePath;
  final String fileType; // "xlsx" | "pdf"
  final String fileSize;
  final DateTime createdDate;

  ReportFileItem({
    this.id,
    required this.fileName,
    required this.filePath,
    required this.fileType,
    required this.fileSize,
    required this.createdDate,
  });
}
