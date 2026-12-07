import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wifi_signal_strength_indicator/wifi_signal_strength_indicator.dart';

import '../controllers/audit_state_controller.dart';
import '../models/building_sheet.dart';
import '../models/audit_location.dart';
import '../models/wifi_telemetry.dart';
import '../services/speedtest_service.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';
import '../widgets/speed_gauge.dart';

class AnalyzerScreen extends StatefulWidget {
  final AuditLocation location;
  final BuildingSheet building;

  /// Which SSID name is initially in focus (matches one entry in location.wifiTargets).
  final String initialSsid;

  const AnalyzerScreen({
    super.key,
    required this.location,
    required this.building,
    required this.initialSsid,
  });

  @override
  State<AnalyzerScreen> createState() => _AnalyzerScreenState();
}

class _AnalyzerScreenState extends State<AnalyzerScreen> {
  final GlobalKey _repaintBoundaryKey = GlobalKey();
  final AuditStateController _controller = AuditStateController.instance;
  final SpeedtestService _speedtestService = SpeedtestService();
  final StorageService _storageService = StorageService.instance;

  late AuditLocation _currentLocation;
  late String _activeSsid; // the SSID currently being audited
  String _apStatus = 'PASS';
  bool _isTesting = false;
  bool _isSaving = false;
  Timer? _wifiInfoRefreshTimer;
  bool _wifiInfoRefreshInProgress = false;

  String _bssid = '';
  String _channel = '';
  int? _signalDbm;
  int? _pingMs;
  double? _currentSpeedMbps;
  double? _liveProgressSpeedMbps;
  double? _uploadMbps;
  String _speedTestStatus = 'Not tested';
  String? _speedTestError;
  WifiSignalInfo? _liveWifiInfo;
  int? _wifiSignalDbm;
  String? _wifiSsid;
  bool? _wifiConnected;
  bool _wifiInfoLoading = true;
  bool _wifiPermissionGranted = false;
  String? _wifiInfoError;
  bool _wifiPermissionPermanentlyDenied = false;
  bool _wifiPermissionRequestInProgress = false;

  bool get _supportsLiveWifiInfo =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  String _normalizeSsid(String? ssid) {
    if (ssid == null) return '';
    var s = ssid.trim();
    if (s.startsWith('"') && s.endsWith('"') && s.length >= 2) {
      s = s.substring(1, s.length - 1);
    }
    return s.trim().toLowerCase();
  }

  bool get _isSsidMismatch {
    if (_wifiConnected != true) return false;
    if (_wifiSsid == null ||
        _wifiSsid!.isEmpty ||
        _wifiSsid == '<unknown ssid>') {
      return false;
    }
    final live = _normalizeSsid(_wifiSsid);
    final target = _normalizeSsid(_activeSsid);
    return live.isNotEmpty && target.isNotEmpty && live != target;
  }

  @override
  void initState() {
    super.initState();
    _currentLocation = widget.location;
    _activeSsid = widget.initialSsid;
    _loadTelemetryForActive();
    _initializeWifiInfo();
  }

  @override
  void dispose() {
    _wifiInfoRefreshTimer?.cancel();
    _speedtestService.dispose();
    super.dispose();
  }

  Future<void> _initializeWifiInfo() async {
    if (!mounted) return;
    if (!_supportsLiveWifiInfo) {
      setState(() {
        _wifiInfoLoading = false;
        _wifiInfoError =
            'Live Wi-Fi information is supported on Android and iOS.';
      });
      return;
    }

    try {
      final permission = await Permission.locationWhenInUse.status;
      if (!mounted) return;
      _wifiPermissionPermanentlyDenied =
          permission.isPermanentlyDenied || permission.isRestricted;
      if (!permission.isGranted) {
        setState(() => _wifiInfoLoading = false);
        return;
      }
      setState(() {
        _wifiPermissionGranted = true;
        _wifiPermissionPermanentlyDenied = false;
      });
      await _refreshWifiInfo();
      _startWifiInfoPolling();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _wifiInfoLoading = false;
        _wifiInfoError = 'Could not check Wi-Fi access: $error';
      });
    }
  }

  Future<void> _requestWifiPermission() async {
    if (_wifiPermissionRequestInProgress) return;
    setState(() {
      _wifiInfoLoading = true;
      _wifiInfoError = null;
      _wifiPermissionRequestInProgress = true;
    });

    try {
      final permission = await Permission.locationWhenInUse.request();
      if (!mounted) return;
      if (!permission.isGranted) {
        setState(() {
          _wifiInfoLoading = false;
          _wifiPermissionRequestInProgress = false;
          _wifiPermissionPermanentlyDenied =
              permission.isPermanentlyDenied || permission.isRestricted;
          _wifiInfoError =
              permission.isPermanentlyDenied || permission.isRestricted
              ? 'Location permission is disabled. Enable it in system settings to read Wi-Fi details.'
              : 'Location permission is needed to read the connected Wi-Fi details.';
        });
        return;
      }

      setState(() {
        _wifiPermissionGranted = true;
        _wifiPermissionPermanentlyDenied = false;
        _wifiPermissionRequestInProgress = false;
      });
      await _refreshWifiInfo();
      _startWifiInfoPolling();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _wifiInfoLoading = false;
        _wifiPermissionRequestInProgress = false;
        _wifiInfoError = 'Could not request Wi-Fi access: $error';
      });
    }
  }

  Future<void> _refreshWifiInfo({bool showLoading = true}) async {
    if (_wifiInfoRefreshInProgress) return;
    _wifiInfoRefreshInProgress = true;
    if (showLoading) {
      setState(() {
        _wifiInfoLoading = true;
        _wifiInfoError = null;
      });
    }
    try {
      final connected = await WifiSignalStrength.isWifiConnected();
      final info = connected
          ? await WifiSignalStrength.getWifiSignalInfo()
          : null;
      final signalDbm = connected
          ? await WifiSignalStrength.getSignalStrength()
          : null;
      final ssid = connected ? await WifiSignalStrength.getWifiSSID() : null;
      if (!mounted) return;

      final validSsid =
          (connected &&
              ssid != null &&
              ssid.isNotEmpty &&
              ssid != '<unknown ssid>')
          ? ssid
          : null;

      // If connected Wi-Fi SSID matches one of the targets in this location, auto-select it
      if (validSsid != null &&
          _currentLocation.wifiTargets.contains(validSsid) &&
          _activeSsid != validSsid &&
          !_isTesting &&
          !_isSaving) {
        _activeSsid = validSsid;
        _loadTelemetryForActive();
      }

      setState(() {
        _wifiConnected = connected;
        _liveWifiInfo = info;
        _wifiSignalDbm = signalDbm;
        _wifiSsid = validSsid ?? ssid;
        _wifiInfoLoading = false;
        _wifiInfoError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _wifiInfoLoading = false;
        _wifiInfoError = 'Could not read Wi-Fi information: $error';
      });
    } finally {
      _wifiInfoRefreshInProgress = false;
    }
  }

  void _startWifiInfoPolling() {
    _wifiInfoRefreshTimer?.cancel();
    _wifiInfoRefreshTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_refreshWifiInfo(showLoading: false)),
    );
  }

  void _loadTelemetryForActive() {
    // Check if we have a previously saved record for this SSID
    final existing = _controller.getRecordForLocationAndNetwork(
      _currentLocation.id,
      _activeSsid,
    );

    if (existing != null) {
      _liveProgressSpeedMbps = null;
      _speedTestError = null;
      _bssid = existing.telemetry.bssid;
      _signalDbm = existing.telemetry.signalDbm;
      _pingMs = existing.telemetry.pingMs;
      _currentSpeedMbps = existing.telemetry.downloadMbps;
      _uploadMbps = existing.telemetry.uploadMbps;
      _speedTestStatus = 'Saved result';
      _channel = existing.telemetry.channel.startsWith('Ch ')
          ? existing.telemetry.channel
          : 'Ch ${existing.telemetry.channel}';
      _apStatus = existing.apStatus;
    } else {
      _liveProgressSpeedMbps = null;
      _speedTestError = null;
      _bssid = '';
      _channel = '';
      _signalDbm = null;
      _pingMs = null;
      _currentSpeedMbps = null;
      _uploadMbps = null;
      _speedTestStatus = 'Not tested';
      _apStatus = 'PASS';
    }
  }

  void _switchSsid(String ssid) {
    if (_isTesting || _isSaving || _activeSsid == ssid) return;
    setState(() {
      _activeSsid = ssid;
      _loadTelemetryForActive();
    });
  }

  Future<bool> _showSsidMismatchDialog() async {
    final liveSsid = _wifiSsid ?? 'Unknown';
    final result = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: const [
            Icon(Icons.warning_amber_rounded, color: AppTheme.warningAmber, size: 24),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'WRONG WI-FI NETWORK',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'The connected Wi-Fi does not match the registered SSID for this audit test.',
              style: TextStyle(
                fontSize: 13,
                color: AppTheme.textSecondary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        'Connected: ',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF92400E)),
                      ),
                      Expanded(
                        child: Text(
                          liveSsid,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFFB45309)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Text(
                        'Registered: ',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF92400E)),
                      ),
                      Expanded(
                        child: Text(
                          _activeSsid,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.primaryBlue),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Please connect to the correct Wi-Fi before testing, or tap "CONTINUE ANYWAY" to test anyway.',
              style: TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
                height: 1.3,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'CANCEL',
              style: TextStyle(
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.warningAmber,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'CONTINUE ANYWAY',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
            ),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _runSpeedTest() async {
    if (_isTesting || _isSaving) return;

    if (_isSsidMismatch) {
      final proceed = await _showSsidMismatchDialog();
      if (!proceed) return;
    }

    _wifiInfoRefreshTimer?.cancel();
    setState(() {
      _isTesting = true;
      _speedTestStatus = 'Starting test...';
      _speedTestError = null;
      _liveProgressSpeedMbps = null;
      _currentSpeedMbps = null;
      _uploadMbps = null;
      _pingMs = null;
    });

    try {
      final result = await _speedtestService.runSpeedTest(
        onProgress: (phase, currentSpeed, _) {
          if (!mounted) return;
          setState(() {
            _speedTestStatus = phase;
            // Update live gauge speed for BOTH Download and Upload phases
            _liveProgressSpeedMbps = currentSpeed;
            // Once download finishes, lock in download speed immediately in grid
            if (_speedtestService.lastDownloadMbps != null &&
                _currentSpeedMbps == null) {
              _currentSpeedMbps = _speedtestService.lastDownloadMbps;
            }
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _currentSpeedMbps = result.downloadMbps;
        _uploadMbps = result.uploadMbps;
        _pingMs = result.pingMs.round();
        _liveProgressSpeedMbps = null;
        _speedTestStatus = 'Test complete';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _liveProgressSpeedMbps = null;
        _speedTestStatus = 'Test failed';
        _speedTestError = 'Speed test failed: $error';
      });
    } finally {
      if (mounted) {
        setState(() => _isTesting = false);
        if (_wifiPermissionGranted) {
          _startWifiInfoPolling();
        }
      }
    }
  }

  Future<void> _onSavePressed() async {
    if (_isSaving || _isTesting) return;
    setState(() => _isSaving = true);

    final effectiveSsid =
        (_wifiSsid?.isNotEmpty == true && _wifiSsid != '<unknown ssid>')
        ? _wifiSsid!
        : _activeSsid;

    final telemetry = WifiTelemetry(
      ssid: effectiveSsid,
      bssid: _liveWifiInfo?.bssid ?? _bssid,
      signalDbm: _wifiSignalDbm ?? _liveWifiInfo?.dbm ?? _signalDbm ?? 0,
      pingMs: _pingMs ?? 0,
      downloadMbps: _currentSpeedMbps ?? 0,
      uploadMbps: _uploadMbps ?? 0,
      channel: _liveWifiInfo?.frequency == null
          ? _channel
          : '${_liveWifiInfo!.frequency} MHz',
    );

    String? evidenceImagePath;
    try {
      final renderObject = _repaintBoundaryKey.currentContext
          ?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary) {
        throw StateError('The audit evidence view is not ready to capture.');
      }

      final image = await renderObject.toImage(pixelRatio: 2);
      try {
        final imageData = await image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (imageData == null) {
          throw StateError('Could not encode the audit evidence image.');
        }
        evidenceImagePath = await _storageService.saveEvidenceImage(
          bytes: imageData.buffer.asUint8List(),
          locationName:
              '${_currentLocation.level}_${_currentLocation.locationName}',
          networkType: _activeSsid,
        );
      } finally {
        image.dispose();
      }

      await _controller.saveAuditRecord(
        locationId: _currentLocation.id,
        networkType: _activeSsid,
        telemetry: telemetry,
        apStatus: _apStatus,
        evidenceImagePath: evidenceImagePath,
      );
    } catch (error) {
      var message = 'Could not save audit: $error';
      if (evidenceImagePath != null) {
        try {
          await _storageService.deleteFile(evidenceImagePath);
        } catch (cleanupError) {
          message = '$message Evidence cleanup failed: $cleanupError';
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      return;
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
    if (!mounted) return;

    // Find the next un-audited SSID within this location
    final nextSsidInLoc = _nextPendingSsid();

    if (nextSsidInLoc != null) {
      // Still more SSIDs to audit in this location → switch tab
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.textPrimary,
          content: Text('$_activeSsid saved! Switching to $nextSsidInLoc...'),
          duration: const Duration(seconds: 1),
        ),
      );
      setState(() {
        _activeSsid = nextSsidInLoc;
        _loadTelemetryForActive();
      });
    } else {
      // All SSIDs for this location are done → post-save drawer
      _showPostSaveDrawer();
    }
  }

  /// Returns the first SSID in this location that has no saved record yet,
  /// or null when all are done.
  String? _nextPendingSsid() {
    for (final ssid in _currentLocation.wifiTargets) {
      if (ssid == _activeSsid) continue; // skip the one we just saved
      final rec = _controller.getRecordForLocationAndNetwork(
        _currentLocation.id,
        ssid,
      );
      if (rec == null) return ssid;
    }
    return null;
  }

  void _showPostSaveDrawer() {
    final nextLoc = _controller.getNextPendingLocation(_currentLocation.id);

    showModalBottomSheet(
      context: context,
      isDismissible: false,
      enableDrag: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.all(24),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Success header
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: const BoxDecoration(
                      color: AppTheme.successGreen,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.check,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Text(
                    'AUDIT SAVED SUCCESSFULLY',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${_currentLocation.level} - ${_currentLocation.locationName} saved to ${widget.building.name} report.',
                style: const TextStyle(
                  fontSize: 13,
                  color: AppTheme.textSecondary,
                ),
              ),

              const SizedBox(height: 24),

              Text(
                'CHOOSE NEXT DESTINATION IN ${widget.building.name.toUpperCase()}:',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textSecondary,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 12),

              // NEXT LOCATION button
              if (nextLoc != null)
                InkWell(
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _currentLocation = nextLoc;
                      _activeSsid = nextLoc.wifiTargets.isNotEmpty
                          ? nextLoc.wifiTargets.first
                          : '';
                      _loadTelemetryForActive();
                    });
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF2563EB), Color(0xFF10B981)],
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Center(
                      child: Text(
                        'NEXT: ${nextLoc.level} - ${nextLoc.locationName} →',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),

              if (nextLoc != null) const SizedBox(height: 10),

              // Pick Another Room
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(
                    color: AppTheme.primaryBlue,
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.pop(context);
                },
                child: Text(
                  'Pick Another Room in ${widget.building.name}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryBlue,
                  ),
                ),
              ),

              const SizedBox(height: 12),

              Center(
                child: TextButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.pop(context);
                  },
                  child: const Text(
                    'Change Block / Finish Round',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primaryBlue,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final today = DateFormat('MMM dd, yyyy')
        .format(DateTime.now())
        .toUpperCase();
    final targets = _currentLocation.wifiTargets;

    // How many have been saved?
    final totalCount = targets.length;
    final currentIndex = targets.indexOf(_activeSsid);
    final currentNum = currentIndex + 1;

    // Dynamic save button label
    final String saveLabel;
    final nextPending = _nextPendingSsid();
    if (nextPending != null) {
      saveLabel = 'SAVE & SWITCH TO $nextPending ($currentNum/$totalCount) →';
    } else if (totalCount > 1) {
      saveLabel = 'SAVE & COMPLETE LOCATION ($totalCount/$totalCount) →';
    } else {
      saveLabel = 'SAVE & NEXT LOCATION';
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
        title: Text(
          '${widget.building.name.toUpperCase()} › ${_currentLocation.locationName.toUpperCase()}',
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: AppTheme.textPrimary,
            letterSpacing: 0.3,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.primaryBlueLight,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  totalCount > 1 ? '$totalCount-SSID AREA' : 'SINGLE SSID',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.primaryBlue,
                    letterSpacing: 0.5,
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
            // ── SSID Selector Tabs ─────────────────────────────────────────────
            if (targets.length > 1)
              Container(
                color: AppTheme.surface,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: targets.asMap().entries.map((entry) {
                      final i = entry.key;
                      final ssid = entry.value;
                      final isActive = ssid == _activeSsid;
                      final isSaved =
                          _controller.getRecordForLocationAndNetwork(
                            _currentLocation.id,
                            ssid,
                          ) !=
                          null;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _buildSsidTab(
                          number: i + 1,
                          ssidName: ssid,
                          isActive: isActive,
                          isSaved: isSaved,
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),

            const Divider(height: 1, color: AppTheme.border),

            // ── Unified Wi-Fi & Speed Test Card ────────────────────────────────
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  RepaintBoundary(
                    key: _repaintBoundaryKey,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppTheme.border, width: 1.2),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.03),
                            offset: const Offset(0, 2),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 1. Unified Card Header (Auto Wi-Fi SSID, Connection Status & Refresh)
                          _buildCardHeader(),

                          // 2. Wi-Fi SSID Mismatch Warning Banner (if connected to wrong Wi-Fi)
                          if (_isSsidMismatch) _buildSsidMismatchBanner(),

                          // 3. Wi-Fi Access / Permission Prompt (if needed)
                          _buildPermissionBanner(),

                          const SizedBox(height: 18),

                          // 3. Speed Gauge (Animates on BOTH Download and Upload)
                          SpeedGauge(
                            currentSpeedMbps: _isTesting
                                ? _liveProgressSpeedMbps ?? _currentSpeedMbps
                                : _currentSpeedMbps,
                            statusText: _speedTestStatus,
                            size: 160,
                          ),

                          const SizedBox(height: 12),

                          // 4. [ TEST / RE-TEST ] pill
                          InkWell(
                            onTap: _isTesting || _isSaving
                                ? null
                                : _runSpeedTest,
                            borderRadius: BorderRadius.circular(20),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: AppTheme.primaryBlue,
                                  width: 1.3,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_isTesting) ...[
                                    const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppTheme.primaryBlue,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  Text(
                                    _isTesting
                                        ? 'TESTING...'
                                        : (_currentSpeedMbps != null
                                              ? 'RE-TEST'
                                              : 'TEST'),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryBlue,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          if (_speedTestError != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              _speedTestError!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppTheme.failRed,
                              ),
                            ),
                          ],

                          const SizedBox(height: 20),

                          // 5. Unified 6-Item Telemetry Grid (dBm, Ping, Download, Upload, BSSID, IP)
                          _buildUnifiedTelemetryGrid(),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // ── Bottom Save Sheet ──────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(
                  top: BorderSide(color: AppTheme.border, width: 1),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header
                  Text(
                    'SAVE TO REPORT (TODAY) - $today',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Location: ${_currentLocation.level} - ${_currentLocation.locationName}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  Text(
                    'Network: $_activeSsid',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),

                  const SizedBox(height: 12),

                  // PASS / FAIL toggle
                  Row(
                    children: [
                      const Text(
                        'AP STATUS:',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      _statusToggle('PASS', AppTheme.successGreen),
                      const SizedBox(width: 8),
                      _statusToggle('FAIL', AppTheme.failRed),
                    ],
                  ),

                  const SizedBox(height: 14),

                  // Save Button
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.successGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      elevation: 0,
                    ),
                    onPressed: _isTesting || _isSaving ? null : _onSavePressed,
                    child: Text(
                      _isSaving ? 'SAVING...' : saveLabel,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),

                  const SizedBox(height: 8),

                  Center(
                    child: InkWell(
                      onTap: () => Navigator.pop(context),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          'Discard / Cancel',
                          style: TextStyle(
                            fontSize: 12,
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
          ],
        ),
      ),
    );
  }

  // ── Unified Card Widgets ───────────────────────────────────────────────────

  Widget _buildCardHeader() {
    final effectiveDbm = _wifiSignalDbm ?? _liveWifiInfo?.dbm ?? _signalDbm;
    // Auto-display connected SSID from Wi-Fi plugin, falling back to current active target
    final displaySsid =
        (_wifiSsid != null &&
            _wifiSsid!.isNotEmpty &&
            _wifiSsid != '<unknown ssid>')
        ? _wifiSsid!
        : _activeSsid;

    return Row(
      children: [
        if (effectiveDbm != null)
          WifiSignalStrengthIndicator(
            rssi: effectiveDbm,
            style: WifiSignalStyle.bars,
            size: 26,
            staticColor: AppTheme.primaryBlue,
            animate: true,
          )
        else
          const Icon(Icons.wifi, size: 26, color: AppTheme.primaryBlue),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'WIFI: $displaySsid',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                  letterSpacing: -0.2,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (_wifiConnected != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: _isSsidMismatch
                  ? AppTheme.warningAmberLight
                  : (_wifiConnected!
                      ? AppTheme.successGreenLight
                      : AppTheme.failRedLight),
              borderRadius: BorderRadius.circular(12),
              border: _isSsidMismatch
                  ? Border.all(color: const Color(0xFFFDE68A), width: 1)
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isSsidMismatch) ...[
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 11,
                    color: Color(0xFFB45309),
                  ),
                  const SizedBox(width: 3),
                ],
                Text(
                  _isSsidMismatch
                      ? 'WRONG WIFI'
                      : (_wifiConnected! ? 'CONNECTED' : 'DISCONNECTED'),
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: _isSsidMismatch
                        ? const Color(0xFFB45309)
                        : (_wifiConnected!
                            ? AppTheme.successGreen
                            : AppTheme.failRed),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
        ],
        IconButton(
          tooltip: 'Refresh Wi-Fi information',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          onPressed: _wifiInfoLoading
              ? null
              : () => _refreshWifiInfo(showLoading: false),
          icon: const Icon(
            Icons.refresh_rounded,
            size: 20,
            color: AppTheme.primaryBlue,
          ),
        ),
      ],
    );
  }

  Widget _buildSsidMismatchBanner() {
    final liveSsid = _wifiSsid ?? 'Unknown';
    // Check if the currently connected SSID is one of the other targets for this location
    final matchingTargetIndex = _currentLocation.wifiTargets.indexWhere(
      (t) => _normalizeSsid(t) == _normalizeSsid(liveSsid),
    );
    final isOtherTargetInLocation = matchingTargetIndex != -1;
    final otherTargetName = isOtherTargetInLocation
        ? _currentLocation.wifiTargets[matchingTargetIndex]
        : null;

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFDE68A), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.warning_amber_rounded,
                  size: 16,
                  color: Color(0xFFD97706),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: RichText(
                  text: TextSpan(
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF92400E),
                      height: 1.35,
                    ),
                    children: [
                      const TextSpan(
                        text: 'Wrong Wifi: ',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const TextSpan(text: 'Connected to "'),
                      TextSpan(
                        text: liveSsid,  
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFB45309),
                        ),
                      ),
                      const TextSpan(text: '", correct Wifi registered SSID is "'),
                      TextSpan(
                        text: _activeSsid,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryBlue,
                        ),
                      ),
                      const TextSpan(text: '".'),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (isOtherTargetInLocation && otherTargetName != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: InkWell(
                onTap: () => _switchSsid(otherTargetName),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Switch test tab to "$otherTargetName" →',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryBlue,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPermissionBanner() {
    if (!_supportsLiveWifiInfo) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: const Text(
          'Live Wi-Fi details are supported on Android and iOS.',
          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
        ),
      );
    }
    if (_wifiPermissionGranted && _wifiInfoError != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            _wifiInfoError!,
            style: const TextStyle(fontSize: 11, color: AppTheme.failRed),
          ),
        ),
      );
    }
    if (!_wifiPermissionGranted) {
      return Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFBEB),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFFDE68A), width: 1),
        ),
        child: Row(
          children: [
            const Icon(Icons.info_outline, size: 16, color: Color(0xFFD97706)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _wifiInfoError ?? 'Permission needed to read BSSID & IP.',
                style: TextStyle(
                  fontSize: 11,
                  color: _wifiInfoError == null
                      ? const Color(0xFF92400E)
                      : AppTheme.failRed,
                ),
              ),
            ),
            TextButton(
              onPressed: _wifiInfoLoading
                  ? null
                  : _wifiPermissionPermanentlyDenied
                  ? () => openAppSettings()
                  : _requestWifiPermission,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                _wifiPermissionPermanentlyDenied ? 'SETTINGS' : 'ALLOW',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primaryBlue,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildUnifiedTelemetryGrid() {
    final effectiveDbm = _wifiSignalDbm ?? _liveWifiInfo?.dbm ?? _signalDbm;
    final bssid = _liveWifiInfo?.bssid ?? (_bssid.isNotEmpty ? _bssid : null);
    final ip = _liveWifiInfo?.ip;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border, width: 1),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      child: Column(
        children: [
          // Row 1: Performance metrics (DOWNLOAD, UPLOAD, PING)
          Row(
            children: [
              Expanded(
                child: _telemetryCol(
                  'DOWNLOAD',
                  _currentSpeedMbps == null
                      ? 'Unavailable'
                      : '${_currentSpeedMbps!.toStringAsFixed(1)} Mbps',
                  highlight: true,
                ),
              ),
              Container(width: 1, height: 32, color: AppTheme.border),
              Expanded(
                child: _telemetryCol(
                  'UPLOAD',
                  _uploadMbps == null
                      ? 'Unavailable'
                      : '${_uploadMbps!.toStringAsFixed(1)} Mbps',
                ),
              ),
              Container(width: 1, height: 32, color: AppTheme.border),
              Expanded(
                child: _telemetryCol(
                  'PING',
                  _pingMs == null ? 'Unavailable' : '$_pingMs ms',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: AppTheme.borderLight),
          const SizedBox(height: 12),
          // Row 2: Network details (SIGNAL in dBm, BSSID, IP ADDRESS)
          Row(
            children: [
              Expanded(
                child: _telemetryCol(
                  'SIGNAL (dBm)',
                  effectiveDbm == null ? 'Unavailable' : '$effectiveDbm dBm',
                ),
              ),
              Container(width: 1, height: 32, color: AppTheme.border),
              Expanded(
                child: _telemetryCol(
                  'BSSID',
                  bssid == null || bssid.isEmpty ? 'Unavailable' : bssid,
                ),
              ),
              Container(width: 1, height: 32, color: AppTheme.border),
              Expanded(
                child: _telemetryCol(
                  'IP ADDRESS',
                  ip == null || ip.isEmpty ? 'Unavailable' : ip,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _telemetryCol(String label, String value, {bool highlight = false}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w800,
            color: AppTheme.textSecondary,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: highlight ? AppTheme.primaryBlue : AppTheme.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _buildSsidTab({
    required int number,
    required String ssidName,
    required bool isActive,
    required bool isSaved,
  }) {
    if (isActive) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
        decoration: BoxDecoration(
          color: AppTheme.primaryBlue,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          '$number. $ssidName',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      );
    }

    return InkWell(
      onTap: () => _switchSsid(ssidName),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
        decoration: BoxDecoration(
          color: isSaved ? const Color(0xFFECFDF5) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSaved ? AppTheme.successGreen : AppTheme.border,
            width: 1.2,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$number. $ssidName',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isSaved ? AppTheme.successGreen : AppTheme.textSecondary,
              ),
            ),
            if (isSaved) ...[
              const SizedBox(width: 4),
              const Text(
                '✓',
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.successGreen,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _statusToggle(String label, Color color) {
    final isSelected = _apStatus == label;
    return InkWell(
      onTap: _isSaving || _isTesting
          ? null
          : () => setState(() => _apStatus = label),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? color : Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected ? color : AppTheme.border,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: isSelected ? Colors.white : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}
