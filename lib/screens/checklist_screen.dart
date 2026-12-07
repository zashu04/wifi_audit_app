import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../controllers/audit_state_controller.dart';
import '../models/building_sheet.dart';
import '../models/audit_location.dart';
import '../models/audit_record.dart';
import '../theme/app_theme.dart';
import 'analyzer_screen.dart';
import 'template_manager_screen.dart';

class ChecklistScreen extends StatefulWidget {
  const ChecklistScreen({super.key});

  @override
  State<ChecklistScreen> createState() => _ChecklistScreenState();
}

class _ChecklistScreenState extends State<ChecklistScreen>
    with WidgetsBindingObserver {
  final AuditStateController _controller = AuditStateController.instance;
  static const double _buildingSwipeThreshold = 60;
  bool _isSavingChecklist = false;
  double _horizontalDragDistance = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onStateChange);
    if (!_controller.hasLoaded) {
      _controller.loadTemplates();
    }
    _loadSavedChecklists();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onStateChange);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshTodayChecklist();
    }
  }

  void _onStateChange() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSavedChecklists() async {
    try {
      await _controller.loadSavedChecklists();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load saved checklists: $error')),
      );
    }
  }

  Future<void> _refreshTodayChecklist() async {
    if (!_controller.hasLoaded) return;
    try {
      await _controller.loadTodayAuditRecords();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not refresh today\'s checklist: $error')),
      );
    }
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

  Future<void> _saveChecklist(List<AuditLocation> allLocations) async {
    setState(() => _isSavingChecklist = true);
    try {
      await _controller.saveChecklist(
        buildings: _controller.buildings,
        locations: allLocations,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All building checklists saved to history.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save checklist: $error')),
      );
    } finally {
      if (mounted) setState(() => _isSavingChecklist = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = DateFormat('EEEE, MMM dd, yyyy').format(DateTime.now());
    final buildings = _controller.buildings;

    // ── Guard: No buildings configured yet ───────────────────────────────────
    if (buildings.isEmpty) {
      return _buildNoTemplateState(context, today);
    }

    final selectedBuilding = _controller.selectedBuilding;
    final locations = _controller.activeLocationsForSelectedBuilding;
    final allLocations = _controller.locations
        .where((location) => location.isActive)
        .toList();
    final todayDate = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final checklistSaved = _controller.savedChecklists.any(
      (checklist) =>
          DateFormat('yyyy-MM-dd').format(checklist.savedAt) == todayDate,
    );
    final allBuildingsComplete =
        allLocations.isNotEmpty &&
        allLocations.every(_controller.isLocationFullyAudited);

    // Progress
    int total = locations.length;
    int completed = 0;
    for (final loc in locations) {
      if (_controller.isLocationFullyAudited(loc)) completed++;
    }
    final progressFraction = total > 0
        ? (completed / total).clamp(0.0, 1.0)
        : 0.0;

    // Group by Level
    final Map<String, List<AuditLocation>> grouped = {};
    for (final loc in locations) {
      grouped.putIfAbsent(loc.level, () => []).add(loc);
    }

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
          children: [
            const Text(
              'AUDIT CHECKLIST',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
                letterSpacing: 0.5,
              ),
            ),
            Text(
              today,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: checklistSaved
                ? 'Checklist saved'
                : allBuildingsComplete
                ? 'Save all building checklists'
                : 'Complete all building checklists to save',
            icon: Icon(
              checklistSaved
                  ? Icons.bookmark_added_rounded
                  : Icons.save_outlined,
              color: checklistSaved
                  ? AppTheme.successGreen
                  : allBuildingsComplete
                  ? AppTheme.primaryBlue
                  : AppTheme.textMuted,
            ),
            onPressed:
                allBuildingsComplete && !_isSavingChecklist && !checklistSaved
                ? () => _saveChecklist(allLocations)
                : null,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // ── Building Filter Pills ──────────────────────────────────────────
            Container(
              color: AppTheme.surface,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: buildings.map((b) {
                    final isSelected = b.id == _controller.selectedBuildingId;
                    final label = isSelected ? '${b.name} (Active)' : b.name;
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
                            label,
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
            ),

            const Divider(height: 1, color: AppTheme.border),

            // ── Location List ──────────────────────────────────────────────────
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
                child: locations.isEmpty
                    ? _buildNoLocationsState(context, selectedBuilding)
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        itemCount: grouped.keys.length,
                        itemBuilder: (context, index) {
                          final level = grouped.keys.elementAt(index);
                          final levelLocs = grouped[level]!;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                  horizontal: 4,
                                ),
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
                              ...levelLocs.map(
                                (loc) =>
                                    _buildLocationCard(loc, selectedBuilding),
                              ),
                              const SizedBox(height: 8),
                            ],
                          );
                        },
                      ),
              ),
            ),

            // ── Bottom Progress Bar ────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: const BoxDecoration(
                color: AppTheme.surface,
                border: Border(
                  top: BorderSide(color: AppTheme.border, width: 1),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${selectedBuilding?.name ?? "Building"} Progress: $completed / $total Completed',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progressFraction,
                      minHeight: 5,
                      backgroundColor: AppTheme.borderLight,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        AppTheme.primaryBlue,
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

  // ── Empty States ────────────────────────────────────────────────────────────

  /// Shown when there are zero buildings in the system (first-time launch).
  Widget _buildNoTemplateState(BuildContext context, String today) {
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
          children: [
            const Text(
              'AUDIT CHECKLIST',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
                letterSpacing: 0.5,
              ),
            ),
            Text(
              today,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: AppTheme.primaryBlueLight,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.domain_add_rounded,
                  size: 40,
                  color: AppTheme.primaryBlue,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'No Audit Template Set Up',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              const Text(
                'You haven\'t configured any buildings or locations yet.\n\nGo to the Template Manager to add your campus buildings, floors, rooms, and the Wi-Fi SSIDs to audit at each location.',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.textSecondary,
                  height: 1.5,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              ElevatedButton.icon(
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: const Text('SET UP TEMPLATE MANAGER'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const TemplateManagerScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Shown when a building is selected but has no active locations.
  Widget _buildNoLocationsState(BuildContext context, BuildingSheet? building) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.meeting_room_outlined,
              size: 48,
              color: AppTheme.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              'No active locations in ${building?.name ?? "this building"}.',
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              icon: const Icon(Icons.add_location_alt_outlined, size: 16),
              label: const Text('Add locations in Template Manager'),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const TemplateManagerScreen(),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  // ── Location Card ────────────────────────────────────────────────────────────

  Widget _buildLocationCard(AuditLocation loc, BuildingSheet? building) {
    final records = _controller.getRecordsForLocation(loc.id);
    final needed = loc.totalNetworks;
    final completedCount = records.length;
    final isFullyDone = completedCount >= needed;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isFullyDone
              ? AppTheme.successGreen.withValues(alpha: 0.5)
              : AppTheme.border,
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Card header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    '${loc.level} - ${loc.locationName}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                _buildStatusPill(completedCount, needed, isFullyDone),
              ],
            ),
          ),

          const Divider(height: 1, color: AppTheme.borderLight),

          // Wi-Fi sub-items — one row per configured SSID
          ...loc.wifiTargets.asMap().entries.map((entry) {
            final ssidName = entry.value;
            final record = _controller.getRecordForLocationAndNetwork(
              loc.id,
              ssidName,
            );
            final isDone = record != null;
            final isLast = entry.key == loc.wifiTargets.length - 1;

            return Column(
              children: [
                _buildNetworkSubItem(
                  location: loc,
                  building: building,
                  ssidName: ssidName,
                  record: record,
                  isDone: isDone,
                ),
                if (!isLast)
                  const Divider(height: 1, color: AppTheme.borderLight),
              ],
            );
          }),
        ],
      ),
    );
  }

  Widget _buildStatusPill(int completed, int total, bool isFullyDone) {
    if (isFullyDone) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: AppTheme.successGreen,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Text(
          'COMPLETED ✓',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            letterSpacing: 0.5,
          ),
        ),
      );
    }
    final label = completed > 0 ? '$completed/$total COMPLETED' : 'PENDING →';
    final isPartial = completed > 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF59E0B), width: 1),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: isPartial ? const Color(0xFFD97706) : const Color(0xFFD97706),
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _buildNetworkSubItem({
    required AuditLocation location,
    required BuildingSheet? building,
    required String ssidName,
    required AuditRecord? record,
    required bool isDone,
  }) {
    return InkWell(
      onTap: () {
        if (building == null) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => AnalyzerScreen(
              location: location,
              building: building,
              initialSsid: ssidName,
            ),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: isDone ? AppTheme.successGreen : const Color(0xFFD97706),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                ssidName,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            if (isDone)
              Text(
                'Completed ✓ (${record!.telemetry.downloadMbps.toStringAsFixed(1)} Mbps)',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.successGreen,
                ),
              )
            else
              const Text(
                'Pending →',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFD97706),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
