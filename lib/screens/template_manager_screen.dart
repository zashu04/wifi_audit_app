import 'package:flutter/material.dart';

import '../controllers/audit_state_controller.dart';
import '../models/building_sheet.dart';
import '../models/audit_location.dart';
import '../models/template_layout.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';

class TemplateManagerScreen extends StatefulWidget {
  const TemplateManagerScreen({super.key});

  @override
  State<TemplateManagerScreen> createState() => _TemplateManagerScreenState();
}

class _TemplateManagerScreenState extends State<TemplateManagerScreen> {
  final AuditStateController _controller = AuditStateController.instance;
  final StorageService _storageService = StorageService.instance;
  static const double _buildingSwipeThreshold = 60;
  double _horizontalDragDistance = 0;
  bool _isProcessingTemplate = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onStateChange);
    if (!_controller.hasLoaded) {
      _controller.loadTemplates();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onStateChange);
    super.dispose();
  }

  void _onStateChange() {
    if (mounted) setState(() {});
  }

  void _changeBuilding(int direction) {
    final buildings = _controller.buildings;
    if (buildings.length < 2) return;

    final currentIndex = buildings.indexWhere(
      (building) => building.id == _controller.selectedBuildingId,
    );
    final nextIndex = currentIndex + direction;
    if (currentIndex == -1 || nextIndex < 0 || nextIndex >= buildings.length) {
      return;
    }

    _controller.selectBuilding(buildings[nextIndex].id);
  }

  Future<void> _exportTemplateLayout() async {
    if (_isProcessingTemplate) return;
    if (_controller.buildings.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No buildings to export. Add buildings first.')),
      );
      return;
    }

    setState(() => _isProcessingTemplate = true);
    try {
      final jsonStr = _controller.exportTemplateLayoutJson();
      await _storageService.exportAndShareTemplate(jsonStr);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.successGreen,
          content: Text('Template layout exported for sharing.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _isProcessingTemplate = false);
    }
  }

  Future<void> _importTemplateLayout() async {
    if (_isProcessingTemplate) return;
    setState(() => _isProcessingTemplate = true);
    try {
      final content = await _storageService.pickAndReadTemplateFile();
      if (!mounted) return;
      if (content == null || content.trim().isEmpty) {
        return; // user cancelled
      }

      TemplateLayout layout;
      try {
        layout = TemplateLayout.fromJsonString(content);
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Invalid template file: $e')),
        );
        return;
      }

      if (layout.buildings.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('The selected file contains no buildings.')),
        );
        return;
      }

      _showImportOptionsDialog(layout);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Import failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _isProcessingTemplate = false);
    }
  }

  void _showImportOptionsDialog(TemplateLayout layout) {
    final bldgCount = layout.buildings.length;
    final locCount = layout.locations.length;

    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'IMPORT TEMPLATE LAYOUT',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: AppTheme.textPrimary,
            letterSpacing: 0.3,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Found $bldgCount building(s) and $locCount location(s) in the layout file.',
              style: const TextStyle(
                fontSize: 13,
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'How would you like to import this template?',
              style: TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.background,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Text(
                    '• Merge: Keep your existing buildings and add new ones from file.',
                    style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                  ),
                  SizedBox(height: 4),
                  Text(
                    '• Replace All: Clear existing buildings & locations and load this template layout completely.',
                    style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            child: const Text(
              'CANCEL',
              style: TextStyle(color: AppTheme.textSecondary, fontWeight: FontWeight.w700),
            ),
            onPressed: () => Navigator.pop(ctx),
          ),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: AppTheme.primaryBlue, width: 1.2),
            ),
            child: const Text(
              'MERGE',
              style: TextStyle(color: AppTheme.primaryBlue, fontWeight: FontWeight.w700),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              await _applyImport(layout: layout, replaceExisting: false);
            },
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryBlue,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text(
              'REPLACE ALL',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              await _applyImport(layout: layout, replaceExisting: true);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _applyImport({
    required TemplateLayout layout,
    required bool replaceExisting,
  }) async {
    setState(() => _isProcessingTemplate = true);
    try {
      await _controller.importTemplateLayout(
        layout: layout,
        replaceExisting: replaceExisting,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.successGreen,
          content: Text(
            replaceExisting
                ? 'Template replaced (${layout.buildings.length} buildings loaded).'
                : 'Template merged successfully.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to import layout: $e')),
      );
    } finally {
      if (mounted) setState(() => _isProcessingTemplate = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final buildings = _controller.buildings;
    final selectedBuilding = _controller.selectedBuilding;
    final locations = _controller.locationsForSelectedBuilding;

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
              'TEMPLATE MANAGER',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
                letterSpacing: 0.5,
              ),
            ),
            Text(
              'Customize Buildings & Locations',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          // [Import Layout] Button
          IconButton(
            tooltip: 'Import Layout from Phone Storage',
            icon: const Icon(Icons.file_download_outlined, color: AppTheme.primaryBlue),
            onPressed: _isProcessingTemplate ? null : _importTemplateLayout,
          ),
          // [Export Layout] Button
          IconButton(
            tooltip: 'Export & Share Layout',
            icon: const Icon(Icons.share_outlined, color: AppTheme.primaryBlue),
            onPressed: _isProcessingTemplate ? null : _exportTemplateLayout,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // ── Buildings / Sheets Section ────────────────────────────────────
            Container(
              color: AppTheme.surface,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Label + [+ NEW BUILDING]
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'BUILDINGS / SHEETS',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textSecondary,
                          letterSpacing: 0.6,
                        ),
                      ),
                      // + NEW BUILDING Button
                      InkWell(
                        onTap: _showAddBuildingDialog,
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: AppTheme.primaryBlue,
                              width: 1.2,
                            ),
                          ),
                          child: const Text(
                            '+ NEW BUILDING',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.primaryBlue,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Building pills
                  if (buildings.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'No buildings yet. Tap "+ NEW BUILDING" to get started.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    )
                  else
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: buildings.map((b) {
                          final isSelected =
                              b.id == _controller.selectedBuildingId;
                          return Padding(
                            padding: const EdgeInsets.only(right: 8.0),
                            child: InkWell(
                              onTap: () => _controller.selectBuilding(b.id),
                              borderRadius: BorderRadius.circular(20),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? AppTheme.primaryBlue
                                      : AppTheme.surface,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: isSelected
                                        ? AppTheme.primaryBlue
                                        : AppTheme.border,
                                    width: 1.2,
                                  ),
                                ),
                                child: Text(
                                  isSelected ? '${b.name} (Active)' : b.name,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: isSelected
                                        ? Colors.white
                                        : AppTheme.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),

                  // Inline actions for selected building
                  if (selectedBuilding != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        InkWell(
                          onTap: () =>
                              _showRenameBuildingDialog(selectedBuilding),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            child: Text(
                              '[ Rename ]',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () => _confirmDeleteBuilding(selectedBuilding),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            child: Text(
                              '[ Delete ]',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            const Divider(height: 1, color: AppTheme.border),

            // ── Configured Locations Header ───────────────────────────────────
            if (selectedBuilding != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'CONFIGURED AUDIT LOCATIONS (${selectedBuilding.name.toUpperCase()})',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textSecondary,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
              ),

            // ── Locations List ────────────────────────────────────────────────
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: (_) => _horizontalDragDistance = 0,
                onHorizontalDragUpdate: (details) {
                  _horizontalDragDistance += details.delta.dx;
                },
                onHorizontalDragEnd: (_) {
                  if (_horizontalDragDistance <= -_buildingSwipeThreshold) {
                    _changeBuilding(1);
                  } else if (_horizontalDragDistance >=
                      _buildingSwipeThreshold) {
                    _changeBuilding(-1);
                  }
                },
                child: buildings.isEmpty
                    ? _buildGettingStartedHint()
                    : locations.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.add_location_alt_outlined,
                              size: 48,
                              color: AppTheme.textMuted,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No locations in ${selectedBuilding?.name ?? "this building"}.',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Tap "+ ADD LOCATION" below to add rooms\nand configure the Wi-Fi SSIDs to audit.',
                              style: TextStyle(
                                color: AppTheme.textMuted,
                                fontSize: 12,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        itemCount: locations.length,
                        itemBuilder: (context, index) =>
                            _buildLocationCard(locations[index]),
                      ),
              ),
            ),

            // ── Bottom Add Location Button ─────────────────────────────────────
            if (selectedBuilding != null)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(
                    top: BorderSide(color: AppTheme.border, width: 1),
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.successGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      elevation: 0,
                    ),
                    onPressed: () => _showAddEditLocationModal(null),
                    child: Text(
                      '+ ADD LOCATION TO ${selectedBuilding.name.toUpperCase()}',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ── Location Card ────────────────────────────────────────────────────────────

  Widget _buildLocationCard(AuditLocation loc) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Row 1: Title + Active Switch
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${loc.level} - ${loc.locationName}',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: loc.isActive
                            ? AppTheme.textPrimary
                            : AppTheme.textMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    // Show the Wi-Fi SSIDs configured for this location
                    if (loc.wifiTargets.isEmpty)
                      const Text(
                        'No Wi-Fi SSIDs configured',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.failRed,
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: loc.wifiTargets
                            .map(
                              (ssid) => Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.primaryBlueLight,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: AppTheme.primaryBlue.withValues(
                                      alpha: 0.3,
                                    ),
                                    width: 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.wifi,
                                      size: 11,
                                      color: AppTheme.primaryBlue,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      ssid,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primaryBlue,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                            .toList(),
                      ),
                  ],
                ),
              ),

              // Active switch
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    loc.isActive ? 'ACTIVE' : 'GRAYED OUT\n/ INACTIVE',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: loc.isActive
                          ? AppTheme.successGreen
                          : AppTheme.textMuted,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Switch.adaptive(
                    value: loc.isActive,
                    activeTrackColor: AppTheme.successGreen,
                    onChanged: (active) async {
                      try {
                        await _controller.toggleLocationActive(loc.id, active);
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Failed to update location: $e'),
                            ),
                          );
                        }
                      }
                    },
                  ),
                ],
              ),
            ],
          ),

          const Divider(height: 16, color: AppTheme.borderLight),

          // Actions
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              InkWell(
                onTap: () => _showAddEditLocationModal(loc),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text(
                    '[ Edit ✎ ]',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () => _confirmDeleteLocation(loc),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text(
                    '[ Delete 🗑 ]',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.failRed,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Getting-Started Hint (no buildings yet) ───────────────────────────────────

  Widget _buildGettingStartedHint() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: AppTheme.primaryBlueLight,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.domain_add_rounded,
                size: 36,
                color: AppTheme.primaryBlue,
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Start by creating a building',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Tap "+ NEW BUILDING" above to add your first campus building (e.g. Block 1, ITIDI, Block 5).\n\nThen add rooms/floors and configure the Wi-Fi SSIDs to audit at each location.',
              style: TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  // ── Dialogs & Modals ─────────────────────────────────────────────────────────

  void _showAddBuildingDialog() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Add New Building',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'e.g. Block 1, ITIDI, Block 5',
          ),
        ),
        actions: [
          TextButton(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx),
          ),
          ElevatedButton(
            child: const Text('Create'),
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isNotEmpty) {
                Navigator.pop(ctx);
                try {
                  await _controller.addBuilding(name);
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Failed to add building: $e')),
                    );
                  }
                }
              }
            },
          ),
        ],
      ),
    );
  }

  void _showRenameBuildingDialog(BuildingSheet building) {
    final controller = TextEditingController(text: building.name);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Rename Building',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Building Name'),
        ),
        actions: [
          TextButton(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx),
          ),
          ElevatedButton(
            child: const Text('Save'),
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isNotEmpty) {
                Navigator.pop(ctx);
                try {
                  await _controller.renameBuilding(building.id, name);
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Failed to rename building: $e')),
                    );
                  }
                }
              }
            },
          ),
        ],
      ),
    );
  }

  void _confirmDeleteBuilding(BuildingSheet building) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Delete ${building.name}?',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        content: Text('All locations inside ${building.name} will be removed.'),
        actions: [
          TextButton(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.failRed),
            child: const Text('Delete'),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await _controller.deleteBuilding(building.id);
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Failed to delete building: $e')),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }

  void _confirmDeleteLocation(AuditLocation loc) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Delete Location?',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        content: Text('Are you sure you want to delete ${loc.locationName}?'),
        actions: [
          TextButton(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.failRed),
            child: const Text('Delete'),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await _controller.deleteLocation(loc.id);
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Failed to delete location: $e')),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }

  // ── Add / Edit Location Modal ────────────────────────────────────────────────

  void _showAddEditLocationModal(AuditLocation? existingLoc) {
    String selectedBuildingId =
        existingLoc?.buildingId ?? _controller.selectedBuildingId;
    final levelController = TextEditingController(
      text: existingLoc?.level ?? 'Level 1',
    );
    final nameController = TextEditingController(
      text: existingLoc?.locationName ?? '',
    );
    bool isActive = existingLoc?.isActive ?? true;

    // Wi-Fi SSID list — starts with existing targets or two defaults
    final List<TextEditingController> ssidControllers =
        (existingLoc?.wifiTargets ?? ['Protasco Wi-Fi', 'De Centrum Wi-Fi'])
            .map((s) => TextEditingController(text: s))
            .toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            void addSsidField() {
              setModalState(() {
                ssidControllers.add(TextEditingController());
              });
            }

            void removeSsidField(int index) {
              setModalState(() {
                ssidControllers[index].dispose();
                ssidControllers.removeAt(index);
              });
            }

            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 14,
                bottom: MediaQuery.of(context).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Grab handle
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppTheme.border,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Modal title
                    Text(
                      existingLoc != null
                          ? 'Edit Location'
                          : 'Add / Edit Location',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textPrimary,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const Text(
                      'Set audit parameters for this area',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Target Building Dropdown
                    DropdownButtonFormField<String>(
                      initialValue: selectedBuildingId,
                      decoration: const InputDecoration(
                        labelText: 'Target Building / Sheet',
                      ),
                      items: _controller.buildings.map((b) {
                        return DropdownMenuItem<String>(
                          value: b.id,
                          child: Text(b.name),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setModalState(() => selectedBuildingId = val);
                        }
                      },
                    ),
                    const SizedBox(height: 14),

                    // Floor / Level
                    TextField(
                      controller: levelController,
                      decoration: const InputDecoration(
                        labelText: 'Floor / Level',
                        hintText: 'Level 1',
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Location / Room Name
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Location / Room Name',
                        hintText: 'e.g. Sales Department',
                      ),
                    ),

                    const SizedBox(height: 20),

                    // ── Wi-Fi SSIDs to Audit ──────────────────────────────────
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'WI-FI SSIDs TO AUDIT',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textSecondary,
                            letterSpacing: 0.6,
                          ),
                        ),
                        // [ + Add SSID ] small button
                        InkWell(
                          onTap: addSsidField,
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: AppTheme.primaryBlue,
                                width: 1,
                              ),
                            ),
                            child: const Text(
                              '+ Add SSID',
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
                    const SizedBox(height: 6),
                    const Text(
                      'Add all the Wi-Fi network names (SSIDs) that must be tested at this location. They can be anything — Protasco Wi-Fi, De Centrum Wi-Fi, Corporate-5G, Guest-Network, etc.',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.textMuted,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),

                    // SSID input rows
                    ...ssidControllers.asMap().entries.map((entry) {
                      final i = entry.key;
                      final ctrl = entry.value;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: AppTheme.primaryBlueLight,
                                shape: BoxShape.circle,
                              ),
                              child: Center(
                                child: Text(
                                  '${i + 1}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.primaryBlue,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: ctrl,
                                decoration: InputDecoration(
                                  hintText: 'e.g. Protasco Wi-Fi',
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  suffixIcon: ssidControllers.length > 1
                                      ? IconButton(
                                          icon: const Icon(
                                            Icons.close,
                                            size: 16,
                                            color: AppTheme.failRed,
                                          ),
                                          onPressed: () => removeSsidField(i),
                                        )
                                      : null,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),

                    const SizedBox(height: 12),

                    // Active Checkbox
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: isActive,
                      activeColor: AppTheme.primaryBlue,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text(
                        'Active in daily checklist round',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onChanged: (val) {
                        setModalState(() => isActive = val ?? true);
                      },
                    ),

                    const SizedBox(height: 16),

                    // SAVE LOCATION button
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        elevation: 0,
                      ),
                      onPressed: () async {
                        final room = nameController.text.trim();
                        final floor = levelController.text.trim();
                        final ssids = ssidControllers
                            .map((c) => c.text.trim())
                            .where((s) => s.isNotEmpty)
                            .toList();

                        if (room.isEmpty || floor.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Please fill in the floor and room name.',
                              ),
                            ),
                          );
                          return;
                        }
                        if (ssids.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Add at least one Wi-Fi SSID to audit.',
                              ),
                            ),
                          );
                          return;
                        }

                        Navigator.pop(ctx);

                        try {
                          if (existingLoc != null) {
                            await _controller.updateLocation(
                              existingLoc.copyWith(
                                buildingId: selectedBuildingId,
                                level: floor,
                                locationName: room,
                                wifiTargets: ssids,
                                isActive: isActive,
                              ),
                            );
                          } else {
                            await _controller.addLocation(
                              buildingId: selectedBuildingId,
                              level: floor,
                              locationName: room,
                              wifiTargets: ssids,
                              isActive: isActive,
                            );
                          }
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Failed to save location: $e'),
                              ),
                            );
                          }
                        }

                        // Dispose extra controllers
                        for (final c in ssidControllers) {
                          c.dispose();
                        }
                      },
                      child: const Text(
                        'SAVE LOCATION',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),

                    const SizedBox(height: 10),

                    // Discard link
                    Center(
                      child: InkWell(
                        onTap: () {
                          for (final c in ssidControllers) {
                            c.dispose();
                          }
                          Navigator.pop(ctx);
                        },
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            'Discard / Cancel',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
