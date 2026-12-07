import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';

class StorageService {
  static final StorageService instance = StorageService._init();
  StorageService._init({Directory? reportDirectory})
    : _reportDirectoryOverride = reportDirectory;

  final Directory? _reportDirectoryOverride;

  factory StorageService.forTesting(Directory reportDirectory) =>
      StorageService._init(reportDirectory: reportDirectory);

  Future<Directory> getAuditReportsDirectory() async {
    if (_reportDirectoryOverride != null) {
      if (!await _reportDirectoryOverride.exists()) {
        await _reportDirectoryOverride.create(recursive: true);
      }
      return _reportDirectoryOverride;
    }

    Directory baseDir;
    try {
      if (Platform.isAndroid) {
        final extDir = await getExternalStorageDirectory();
        baseDir = extDir ?? await getApplicationDocumentsDirectory();
      } else {
        baseDir = await getApplicationDocumentsDirectory();
      }
    } catch (_) {
      baseDir = await getApplicationDocumentsDirectory();
    }

    final reportsDir = Directory(p.join(baseDir.path, 'WiFiAudits'));
    if (!await reportsDir.exists()) {
      await reportsDir.create(recursive: true);
    }
    return reportsDir;
  }

  Future<Directory> getEvidenceDirectory() async {
    final baseDir = await getAuditReportsDirectory();
    final evidenceDir = Directory(p.join(baseDir.path, 'evidence'));
    if (!await evidenceDir.exists()) {
      await evidenceDir.create(recursive: true);
    }
    return evidenceDir;
  }

  Future<String> saveEvidenceImage({
    required Uint8List bytes,
    required String locationName,
    required String networkType,
  }) async {
    final dir = await getEvidenceDirectory();
    final sanitizedLoc = locationName
        .replaceAll(RegExp(r'[^\w\s-]'), '_')
        .replaceAll(' ', '_');
    final sanitizedNet = networkType.replaceAll(' ', '_');
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final filename = 'evidence_${sanitizedLoc}_${sanitizedNet}_$timestamp.png';
    final filePath = p.join(dir.path, filename);

    final file = File(filePath);
    await file.writeAsBytes(bytes);
    return filePath;
  }

  Future<OpenResult> openFile(String filePath) async {
    return await OpenFilex.open(filePath);
  }

  Future<void> shareFiles(List<String> filePaths, {String? text}) async {
    for (final filePath in filePaths) {
      if (!await File(filePath).exists()) {
        throw FileSystemException('Report file does not exist', filePath);
      }
    }
    final xFiles = filePaths.map((path) => XFile(path)).toList();
    await SharePlus.instance.share(
      ShareParams(files: xFiles, text: text ?? 'Wi-Fi Audit Reports'),
    );
  }

  Future<bool> deleteFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) return false;
    await file.delete();
    return true;
  }

  /// Exports a template JSON string to a file and opens the system share dialog.
  Future<String> exportAndShareTemplate(String jsonContent, {String? baseName}) async {
    final dir = await getAuditReportsDirectory();
    final dateStr = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final fileName = '${baseName ?? "wifi_template"}_$dateStr.json';
    final filePath = p.join(dir.path, fileName);

    final file = File(filePath);
    await file.writeAsString(jsonContent);

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(filePath, mimeType: 'application/json', name: fileName)],
        text: 'Wi-Fi Audit Template Layout ($fileName)',
      ),
    );
    return filePath;
  }

  /// Opens the native document/file picker to pick a template layout JSON file.
  Future<String?> pickAndReadTemplateFile() async {
    final pickedFile = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['json', 'wiat'],
    );

    if (pickedFile == null) {
      return null;
    }

    try {
      final bytes = await pickedFile.readAsBytes();
      return utf8.decode(bytes);
    } catch (_) {
      if (pickedFile.path != null) {
        final file = File(pickedFile.path!);
        if (await file.exists()) {
          return await file.readAsString();
        }
      }
    }
    return null;
  }
}
