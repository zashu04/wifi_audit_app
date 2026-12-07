import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';

import '../controllers/audit_state_controller.dart';
import '../models/report_file_item.dart';
import '../models/saved_checklist.dart';
import 'checklist_detail_screen.dart';
import '../services/report_generator.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final AuditStateController _controller = AuditStateController.instance;
  final ReportGenerator _reportGenerator = ReportGenerator();
  final StorageService _storageService = StorageService.instance;
  final Set<String> _selectedPaths = {};
  String? _dateFilter; // 'YYYY-MM-DD' or null
  bool _isGenerating = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onStateChange);
    _loadHistory();
  }

  @override
  void dispose() {
    _controller.removeListener(_onStateChange);
    super.dispose();
  }

  void _onStateChange() {
    if (mounted) setState(() {});
  }

  Future<void> _loadHistory() async {
    try {
      await _controller.loadSavedChecklists();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load saved checklists: $error')),
      );
    }
    try {
      await _controller.loadReportFiles();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load saved reports: $error')),
      );
    }
  }

  Future<void> _generateReport({required bool excel}) async {
    if (_isGenerating) return;
    setState(() => _isGenerating = true);
    final targetDate =
        _dateFilter ?? DateFormat('yyyy-MM-dd').format(DateTime.now());
    try {
      final report = excel
          ? await _reportGenerator.generateExcelReport(targetDate: targetDate)
          : await _reportGenerator.generatePdfReport(targetDate: targetDate);
      if (!mounted) return;
      if (report == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No active buildings are available for this report.'),
          ),
        );
        return;
      }
      await _controller.loadReportFiles(forceReload: true);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Generated ${report.fileName}')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not generate report: $error')),
      );
    } finally {
      if (mounted) setState(() => _isGenerating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allFiles = _controller.reportFiles;
    final savedChecklists = _controller.savedChecklists.where((checklist) {
      if (_dateFilter == null) return true;
      return DateFormat('yyyy-MM-dd').format(checklist.savedAt) == _dateFilter;
    }).toList();
    final filtered = _dateFilter == null
        ? allFiles
        : allFiles.where((f) {
            final fDate = DateFormat('yyyy-MM-dd').format(f.createdDate);
            return fDate == _dateFilter;
          }).toList();

    // Group reports by date (e.g., "09 OCT 2026").
    final Map<String, List<ReportFileItem>> grouped = {};
    for (final f in filtered) {
      final key = DateFormat('dd MMM yyyy').format(f.createdDate).toUpperCase();
      grouped.putIfAbsent(key, () => []).add(f);
    }

    final hasSelection = _selectedPaths.isNotEmpty;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_rounded,
            color: AppTheme.textPrimary,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Text(
              'AUDIT HISTORY',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
                letterSpacing: 0.5,
              ),
            ),
            Text(
              'Saved locally on this device',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          // [ 📅 Filter by Date ] Pill Button
          Padding(
            padding: const EdgeInsets.only(right: 12.0),
            child: Center(
              child: InkWell(
                onTap: _pickDateFilter,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: _dateFilter == null
                        ? AppTheme.background
                        : AppTheme.primaryBlueLight,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: _dateFilter == null
                          ? AppTheme.border
                          : AppTheme.primaryBlue,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.calendar_today_rounded,
                        size: 13,
                        color: _dateFilter == null
                            ? AppTheme.textPrimary
                            : AppTheme.primaryBlue,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _dateFilter ?? 'Filter by Date',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: _dateFilter == null
                              ? AppTheme.textPrimary
                              : AppTheme.primaryBlue,
                        ),
                      ),
                      if (_dateFilter != null) ...[
                        const SizedBox(width: 4),
                        InkWell(
                          onTap: () => setState(() => _dateFilter = null),
                          child: const Icon(
                            Icons.close,
                            size: 12,
                            color: AppTheme.primaryBlue,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isGenerating
                          ? null
                          : () => _generateReport(excel: true),
                      icon: const Icon(Icons.table_chart_outlined, size: 18),
                      label: const Text('Generate Excel'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isGenerating
                          ? null
                          : () => _generateReport(excel: false),
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      label: const Text('Generate PDF'),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: filtered.isEmpty && savedChecklists.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: const [
                          Icon(
                            Icons.folder_open_rounded,
                            size: 48,
                            color: AppTheme.textMuted,
                          ),
                          SizedBox(height: 10),
                          Text(
                            'No saved checklists or reports found.',
                            style: TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        if (savedChecklists.isNotEmpty) ...[
                          const Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: 8,
                              horizontal: 4,
                            ),
                            child: Text(
                              'SAVED CHECKLISTS',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.textSecondary,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ),
                          ...savedChecklists.map(_buildSavedChecklistCard),
                          const SizedBox(height: 8),
                        ],
                        ...grouped.entries.map((entry) {
                          final dateHeader = entry.key;
                          final files = entry.value;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                  horizontal: 4,
                                ),
                                child: Text(
                                  'REPORTS - $dateHeader',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.textSecondary,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                              ),
                              ...files.map((file) => _buildFileCard(file)),
                              const SizedBox(height: 8),
                            ],
                          );
                        }),
                      ],
                    ),
            ),

            // Bottom Multi-Selection Action Bar (Shown when 1+ files selected)
            if (hasSelection)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: const Border(
                    top: BorderSide(color: AppTheme.border, width: 1),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      offset: const Offset(0, -2),
                      blurRadius: 8,
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Text(
                      '${_selectedPaths.length} Selected',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    // Share Selected Button
                    ElevatedButton.icon(
                      icon: const Icon(Icons.share_outlined, size: 16),
                      label: Text('Share Selected (${_selectedPaths.length})'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                        elevation: 0,
                      ),
                      onPressed: _shareSelected,
                    ),
                    const SizedBox(width: 8),
                    // Delete Button
                    OutlinedButton.icon(
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        size: 16,
                        color: AppTheme.failRed,
                      ),
                      label: const Text(
                        'Delete',
                        style: TextStyle(color: AppTheme.failRed),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(
                          color: AppTheme.failRed,
                          width: 1.2,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      onPressed: _showDeleteConfirmationOverlay,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSavedChecklistCard(SavedChecklist checklist) {
    final savedDate = DateFormat('dd MMM yyyy, HH:mm')
        .format(checklist.savedAt);
    return InkWell(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ChecklistDetailScreen(checklist: checklist),
          ),
        );
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.border),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.checklist_rounded,
              color: AppTheme.primaryBlue,
              size: 24,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    checklist.fileName,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'All buildings • ${checklist.completedLocations}/${checklist.totalLocations} locations • $savedDate',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppTheme.textSecondary,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFileCard(ReportFileItem file) {
    final isSelected = _selectedPaths.contains(file.filePath);
    final isXlsx = file.fileType.toLowerCase() == 'xlsx';
    final timeStr = DateFormat('HH:mm').format(file.createdDate);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isSelected ? AppTheme.primaryBlue : AppTheme.border,
          width: isSelected ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          // Checkbox for selection
          Checkbox(
            value: isSelected,
            activeColor: AppTheme.primaryBlue,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
            onChanged: (val) {
              setState(() {
                if (val == true) {
                  _selectedPaths.add(file.filePath);
                } else {
                  _selectedPaths.remove(file.filePath);
                }
              });
            },
          ),
          const SizedBox(width: 4),

          // File Badge: [ XLSX ] (Green) or [ PDF ] (Red)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: isXlsx ? const Color(0xFFECFDF5) : const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: isXlsx ? AppTheme.successGreen : AppTheme.failRed,
                width: 1,
              ),
            ),
            child: Text(
              isXlsx ? 'XLSX' : 'PDF',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: isXlsx ? AppTheme.successGreen : AppTheme.failRed,
                letterSpacing: 0.5,
              ),
            ),
          ),
          const SizedBox(width: 12),

          // File Info: Name, size, time
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.fileName,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  '${file.fileSize} • $timeStr',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 8),

          // [ Open ] Button
          InkWell(
            onTap: () => _openReport(file),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.primaryBlueLight,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: AppTheme.primaryBlue.withValues(alpha: 0.3),
                  width: 1,
                ),
              ),
              child: const Text(
                'Open',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryBlue,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickDateFilter() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2025),
      lastDate: DateTime(2030),
    );
    if (picked != null) {
      setState(() {
        _dateFilter = DateFormat('yyyy-MM-dd').format(picked);
      });
    }
  }

  Future<void> _openReport(ReportFileItem file) async {
    try {
      final result = await _storageService.openFile(file.filePath);
      if (result.type != ResultType.done) {
        throw StateError(result.message);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open ${file.fileName}: $error')),
      );
    }
  }

  Future<void> _shareSelected() async {
    final files = _controller.reportFiles
        .where((file) => _selectedPaths.contains(file.filePath))
        .toList();
    if (files.isEmpty) return;
    try {
      await _storageService.shareFiles(
        files.map((file) => file.filePath).toList(),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not share selected reports: $error')),
      );
    }
  }

  void _showDeleteConfirmationOverlay() {
    final count = _selectedPaths.length;

    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5), // Darkened backdrop
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'DELETE FILES?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: AppTheme.textPrimary,
            letterSpacing: 0.3,
          ),
        ),
        content: Text(
          'Are you sure you want to permanently delete the $count selected files from your device storage?',
          style: const TextStyle(
            fontSize: 13,
            color: AppTheme.textSecondary,
            height: 1.4,
          ),
        ),
        actions: [
          // [ CANCEL ] Dark gray
          TextButton(
            child: const Text(
              'CANCEL',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            onPressed: () => Navigator.pop(ctx),
          ),
          // [ YES, DELETE ] Red
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.failRed,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: const Text(
              'YES, DELETE',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await _controller.deleteReportFiles(_selectedPaths.toList());
                if (!mounted) return;
                setState(() => _selectedPaths.clear());
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Deleted $count files.')),
                );
              } catch (error) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Could not delete selected reports: $error'),
                  ),
                );
              }
            },
          ),
        ],
      ),
    );
  }
}
