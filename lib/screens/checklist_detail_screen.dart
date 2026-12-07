import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../controllers/audit_state_controller.dart';
import '../models/saved_checklist.dart';
import '../services/report_generator.dart';
import '../theme/app_theme.dart';

class ChecklistDetailScreen extends StatefulWidget {
  final SavedChecklist checklist;

  const ChecklistDetailScreen({super.key, required this.checklist});

  @override
  State<ChecklistDetailScreen> createState() => _ChecklistDetailScreenState();
}

class _ChecklistDetailScreenState extends State<ChecklistDetailScreen> {
  final AuditStateController _controller = AuditStateController.instance;
  final ReportGenerator _reportGenerator = ReportGenerator();

  List<dynamic> _buildingsData = [];
  int _selectedBuildingIndex = 0;
  bool _isGenerating = false;

  @override
  void initState() {
    super.initState();
    _parseSnapshot();
  }

  void _parseSnapshot() {
    try {
      final decoded = jsonDecode(widget.checklist.snapshotJson);
      if (decoded is List) {
        _buildingsData = decoded;
      }
    } catch (_) {
      _buildingsData = [];
    }
  }

  Map<String, dynamic>? get _currentBuilding {
    if (_buildingsData.isEmpty || _selectedBuildingIndex >= _buildingsData.length) {
      return null;
    }
    return _buildingsData[_selectedBuildingIndex] as Map<String, dynamic>?;
  }

  Future<void> _exportReport({required bool excel}) async {
    if (_isGenerating) return;
    setState(() => _isGenerating = true);

    final dateStr = DateFormat('yyyy-MM-dd').format(widget.checklist.savedAt);
    try {
      final report = excel
          ? await _reportGenerator.generateExcelReport(targetDate: dateStr)
          : await _reportGenerator.generatePdfReport(targetDate: dateStr);

      if (!mounted) return;
      if (report == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No active buildings found for this checklist report.'),
          ),
        );
        return;
      }

      await _controller.loadReportFiles(forceReload: true);
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.successGreen,
          content: Text('Generated ${report.fileName}'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not generate report: $error')),
      );
    } finally {
      if (mounted) setState(() => _isGenerating = false);
    }
  }

  void _confirmDeleteChecklist() {
    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'DELETE CHECKLIST?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: AppTheme.textPrimary,
            letterSpacing: 0.3,
          ),
        ),
        content: Text(
          'Are you sure you want to permanently delete "${widget.checklist.fileName}" from history?',
          style: const TextStyle(
            fontSize: 13,
            color: AppTheme.textSecondary,
            height: 1.4,
          ),
        ),
        actions: [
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
              if (widget.checklist.id != null) {
                try {
                  await _controller.deleteSavedChecklist(widget.checklist.id!);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Deleted ${widget.checklist.fileName}'),
                    ),
                  );
                  Navigator.pop(context);
                } catch (error) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not delete checklist: $error')),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final savedDateStr = DateFormat('dd MMM yyyy, HH:mm').format(widget.checklist.savedAt);
    final currentBldg = _currentBuilding;
    final locations = (currentBldg?['locations'] as List<dynamic>?) ?? [];

    // Group locations by Level / Floor
    final Map<String, List<Map<String, dynamic>>> grouped = {};
    for (final locItem in locations) {
      if (locItem is Map<String, dynamic>) {
        final level = locItem['level']?.toString() ?? 'General';
        grouped.putIfAbsent(level, () => []).add(locItem);
      }
    }

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: AppTheme.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.checklist.fileName.toUpperCase(),
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
                letterSpacing: 0.3,
              ),
            ),
            Text(
              'Saved on $savedDateStr',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14.0),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.primaryBlueLight,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.primaryBlue.withValues(alpha: 0.3)),
                ),
                child: Text(
                  '${widget.checklist.completedLocations}/${widget.checklist.totalLocations} DONE',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.primaryBlue,
                    letterSpacing: 0.4,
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
            // ── Building Filter Tabs ──────────────────────────────────────────
            if (_buildingsData.isNotEmpty)
              Container(
                color: AppTheme.surface,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _buildingsData.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final bData = entry.value as Map<String, dynamic>;
                      final bName = bData['buildingName']?.toString() ?? 'Building ${idx + 1}';
                      final isSelected = idx == _selectedBuildingIndex;

                      return Padding(
                        padding: const EdgeInsets.only(right: 8.0),
                        child: InkWell(
                          onTap: () => setState(() => _selectedBuildingIndex = idx),
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            decoration: BoxDecoration(
                              color: isSelected ? AppTheme.primaryBlue : AppTheme.surface,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: isSelected ? AppTheme.primaryBlue : AppTheme.border,
                                width: 1.2,
                              ),
                            ),
                            child: Text(
                              bName,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                color: isSelected ? Colors.white : AppTheme.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),

            const Divider(height: 1, color: AppTheme.border),

            // ── Location & Telemetry List ─────────────────────────────────────
            Expanded(
              child: _buildingsData.isEmpty
                  ? const Center(
                      child: Text(
                        'No snapshot data found for this checklist.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: grouped.keys.length,
                      itemBuilder: (context, index) {
                        final level = grouped.keys.elementAt(index);
                        final levelLocs = grouped[level]!;

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                              child: Text(
                                level.toUpperCase(),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.textSecondary,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ),
                            ...levelLocs.map((loc) => _buildHistoricalLocationCard(loc)),
                            const SizedBox(height: 8),
                          ],
                        );
                      },
                    ),
            ),

            // ── Bottom Selective Export Bar with Delete Button ────────────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: AppTheme.border, width: 1)),
              ),
              child: Row(
                children: [
                  // Delete Button at the bottom left side of export excel
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      side: const BorderSide(color: AppTheme.failRed, width: 1.2),
                      foregroundColor: AppTheme.failRed,
                    ),
                    onPressed: _isGenerating ? null : _confirmDeleteChecklist,
                    icon: const Icon(Icons.delete_outline_rounded, size: 18, color: AppTheme.failRed),
                    label: const Text(
                      'Delete',
                      style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.failRed),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        side: const BorderSide(color: AppTheme.successGreen, width: 1.2),
                      ),
                      onPressed: _isGenerating ? null : () => _exportReport(excel: true),
                      icon: const Icon(Icons.table_chart_outlined, size: 18, color: AppTheme.successGreen),
                      label: const Text(
                        'Export Excel',
                        style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.successGreen),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        elevation: 0,
                      ),
                      onPressed: _isGenerating ? null : () => _exportReport(excel: false),
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      label: const Text(
                        'Export PDF',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoricalLocationCard(Map<String, dynamic> loc) {
    final locationName = loc['locationName']?.toString() ?? 'Unnamed Location';
    final networks = (loc['networks'] as List<dynamic>?) ?? [];

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Location Card Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    locationName,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                Text(
                  '${networks.where((n) => n['completed'] == true).length}/${networks.length} Audited',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppTheme.borderLight),

          // Network Test Rows
          ...networks.map((netItem) {
            final network = netItem as Map<String, dynamic>;
            final networkName = network['name']?.toString() ?? 'Wi-Fi';
            final isCompleted = network['completed'] == true;
            final apStatus = network['apStatus']?.toString() ?? 'PENDING';
            final telemetry = network['telemetry'] as Map<String, dynamic>?;
            final evidencePath = network['evidenceImagePath']?.toString();

            return Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: AppTheme.borderLight, width: 1)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.wifi_rounded,
                            size: 16,
                            color: isCompleted ? AppTheme.primaryBlue : AppTheme.textMuted,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            networkName,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: !isCompleted
                              ? const Color(0xFFF1F5F9)
                              : (apStatus == 'PASS'
                                  ? AppTheme.successGreenLight
                                  : AppTheme.failRedLight),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          isCompleted ? apStatus : 'NOT AUDITED',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: !isCompleted
                                ? AppTheme.textSecondary
                                : (apStatus == 'PASS'
                                    ? AppTheme.successGreen
                                    : AppTheme.failRed),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (isCompleted && telemetry != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.background,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.border, width: 1),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              _telemetryItem('DOWNLOAD', '${(telemetry['downloadMbps'] as num?)?.toStringAsFixed(1) ?? '--'} Mbps'),
                              _telemetryItem('UPLOAD', '${(telemetry['uploadMbps'] as num?)?.toStringAsFixed(1) ?? '--'} Mbps'),
                              _telemetryItem('PING', '${telemetry['pingMs'] ?? '--'} ms'),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              _telemetryItem('SIGNAL', '${telemetry['signalDbm'] ?? '--'} dBm'),
                              _telemetryItem('BSSID', telemetry['bssid']?.toString() ?? '--'),
                              _telemetryItem('CHANNEL', telemetry['channel']?.toString() ?? '--'),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (evidencePath != null && evidencePath.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      InkWell(
                        onTap: () => _viewEvidenceImage(evidencePath),
                        child: Row(
                          children: const [
                            Icon(Icons.image_outlined, size: 14, color: AppTheme.primaryBlue),
                            SizedBox(width: 4),
                            Text(
                              'View Captured Screenshot Evidence',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.primaryBlue,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _telemetryItem(String label, String value) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w700,
              color: AppTheme.textSecondary,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  void _viewEvidenceImage(String path) {
    final file = File(path);
    if (!file.existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Screenshot file does not exist on device storage.')),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.file(file),
            ),
          ],
        ),
      ),
    );
  }
}

