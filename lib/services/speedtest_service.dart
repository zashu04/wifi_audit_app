import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cronet_http/cronet_http.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

const bool kSpeedLog = true;

class LibreSpeedServer {
  final String name;
  final Uri base;
  final String dlPath;
  final String ulPath;
  final String pingPath;

  const LibreSpeedServer({
    required this.name,
    required this.base,
    this.dlPath = 'backend/garbage.php',
    this.ulPath = 'backend/empty.php',
    this.pingPath = 'backend/empty.php',
  });

  Uri get download => base.resolve(dlPath);
  Uri get upload => base.resolve(ulPath);
  Uri get ping => base.resolve(pingPath);

  factory LibreSpeedServer.fromJson(Map<String, dynamic> json) {
    String readString(String key, {String? defaultValue}) {
      final value = json[key];
      if (value == null && defaultValue != null) return defaultValue;
      if (value is! String) {
        throw FormatException('LibreSpeed server field "$key" must be text.');
      }
      return value;
    }

    var server = readString('server').trim();
    if (server.startsWith('//')) server = 'https:$server';
    if (!server.startsWith('https://')) {
      throw const FormatException('LibreSpeed server must use HTTPS.');
    }

    var base = Uri.parse(server);
    if (base.scheme != 'https' || base.host.isEmpty) {
      throw const FormatException('LibreSpeed server must use HTTPS.');
    }
    if (!base.path.endsWith('/')) {
      base = base.replace(path: '${base.path}/');
    }

    return LibreSpeedServer(
      name: readString('name'),
      base: base,
      dlPath: readString('dlURL', defaultValue: 'backend/garbage.php'),
      ulPath: readString('ulURL', defaultValue: 'backend/empty.php'),
      pingPath: readString('pingURL', defaultValue: 'backend/empty.php'),
    );
  }
}

class StaticDownloadServer {
  final String name;
  final Uri fileUri;

  const StaticDownloadServer({
    required this.name,
    required this.fileUri,
  });
}

class _DownloadCandidate {
  final String name;
  final Uri downloadUri;
  final Uri? warmUri;
  final bool isCloudflare;
  final bool isStaticFile;
  final bool isLastResort;
  final double pingMs;

  const _DownloadCandidate({
    required this.name,
    required this.downloadUri,
    required this.warmUri,
    required this.isCloudflare,
    required this.isStaticFile,
    required this.isLastResort,
    required this.pingMs,
  });
}

class SpeedtestResult {
  final double pingMs;
  final double downloadMbps;
  final double uploadMbps;

  const SpeedtestResult({
    required this.pingMs,
    required this.downloadMbps,
    required this.uploadMbps,
  });
}

class _TimeSample {
  final int timestampMs;
  final int totalBytes;

  const _TimeSample(this.timestampMs, this.totalBytes);
}

class SpeedtestService {
  SpeedtestService({http.Client? client})
    : this._(
        client ?? http.Client(),
        ownsClient: client == null,
        measurementDuration: _defaultMeasurementDuration,
        parallelConnections: _defaultParallelConnections,
        downloadBytesPerRequest: _defaultDownloadBytesPerRequest,
        uploadBytesPerRequest: _defaultUploadBytesPerRequest,
      );

  SpeedtestService.forTesting({
    required http.Client client,
    required Duration measurementDuration,
    required int parallelConnections,
    required int downloadBytesPerRequest,
    required int uploadBytesPerRequest,
  }) : this._(
         client,
         ownsClient: false,
         measurementDuration: measurementDuration,
         parallelConnections: parallelConnections,
         downloadBytesPerRequest: downloadBytesPerRequest,
         uploadBytesPerRequest: uploadBytesPerRequest,
       );

  SpeedtestService._(
    this._client, {
    required this._ownsClient,
    required Duration measurementDuration,
    required int parallelConnections,
    required int downloadBytesPerRequest,
    required int uploadBytesPerRequest,
  }) : _measurementDuration = measurementDuration,
       _parallelConnections = parallelConnections,
       _downloadBytesPerRequest = downloadBytesPerRequest,
       _uploadBytesPerRequest = uploadBytesPerRequest {
    if (measurementDuration <= Duration.zero) {
      throw ArgumentError.value(measurementDuration, 'measurementDuration');
    }
    if (parallelConnections < 1) {
      throw ArgumentError.value(parallelConnections, 'parallelConnections');
    }
    if (downloadBytesPerRequest < 1) {
      throw ArgumentError.value(
        downloadBytesPerRequest,
        'downloadBytesPerRequest',
      );
    }
    if (uploadBytesPerRequest < 1) {
      throw ArgumentError.value(uploadBytesPerRequest, 'uploadBytesPerRequest');
    }
  }

  static final Uri _serverListUri = Uri.parse(
    'https://librespeed.org/backend-servers/servers.php',
  );
  static final LibreSpeedServer _fallbackServer = LibreSpeedServer(
    name: 'Cloudflare Edge Anycast',
    base: Uri.parse('https://speed.cloudflare.com/'),
    dlPath: '__down?bytes=50000000',
    ulPath: '__up',
    pingPath: '__down?bytes=0',
  );

  /// Hardcoded guaranteed backup servers so failover works even if
  /// the remote server list endpoint is unreachable or times out.
  static final List<LibreSpeedServer> _builtInBackupServers = [
    LibreSpeedServer(
      name: 'LibreSpeed Tokyo, Japan (A573)',
      base: Uri.parse('https://librespeed.a573.net/'),
      dlPath: 'backend/garbage.php',
      ulPath: 'backend/empty.php',
      pingPath: 'backend/empty.php',
    ),
    LibreSpeedServer(
      name: 'LibreSpeed Amsterdam (Clouvider)',
      base: Uri.parse('https://ams.speedtest.clouvider.net/backend/'),
      dlPath: 'garbage.php',
      ulPath: 'empty.php',
      pingPath: 'empty.php',
    ),
  ];

  static final List<StaticDownloadServer> _staticDownloadCandidates = [
    StaticDownloadServer(
      name: 'Hetzner Singapore',
      fileUri: Uri(scheme: 'https', host: 'sin-speed.hetzner.com', path: '/1GB.bin'),
    ),
    StaticDownloadServer(
      name: 'Vultr Singapore',
      fileUri: Uri(scheme: 'https', host: 'sgp-ping.vultr.com', path: '/vultr.com.1000MB.bin'),
    ),
    StaticDownloadServer(
      name: 'Linode Singapore',
      fileUri: Uri(scheme: 'https', host: 'speedtest.singapore.linode.com', path: '/1GB-singapore.bin'),
    ),
  ];

  static const int _minStaticFileBytes = 50 * 1024 * 1024; // 50 MB
  static const Duration _serverCacheTtl = Duration(minutes: 5);
  static const List<int> _cloudflareByteSizes = [50000000, 25000000];

  static const Duration _defaultMeasurementDuration = Duration(seconds: 8);
  static const int _defaultParallelConnections = 3;
  static const int _defaultDownloadBytesPerRequest =
      50000000; // 50MB stream per connection
  static const int _defaultUploadBytesPerRequest = 2000000; // 2MB payload
  static const Duration _requestTimeout = Duration(seconds: 25);

  // ── Adaptive download settings ─────────────────────────────────────────────
  static const int _downloadInitialConnections = 6;
  // Note: HTTP 429 depends on request count, not TCP connection count.
  static const int _downloadMaxConnections = 8;
  static const int _downloadConnectionStep = 2; // add 2 lanes per step
  static const double _downloadScaleGain = 0.05; // need +5% to add more
  static const Duration _downloadMaxDuration = Duration(seconds: 10);
  static const Duration _downloadMinDuration = Duration(seconds: 6);
  static const Duration _downloadSampleInterval = Duration(milliseconds: 200);
  static const Duration _downloadScaleInterval = Duration(milliseconds: 1000);
  static const int _downloadStableSamples = 12; // 12 x 200ms = 2.4s window
  static const double _downloadStableTolerance = 0.05; // within 5%
  static const double _downloadTrimFraction = 0.10; // trim 10% each side

  final http.Client _client;
  final bool _ownsClient;
  final Duration _measurementDuration;
  final int _parallelConnections;
  final int _downloadBytesPerRequest;
  final int _uploadBytesPerRequest;
  bool _isTesting = false;

  double? _lastDownloadMbps;
  double? _lastUploadMbps;
  List<LibreSpeedServer> _servers = [_fallbackServer];
  List<_DownloadCandidate> _downloadCandidates = [];
  bool _serversReady = false;
  DateTime? _serverCacheTimestamp;
  int _cloudflareWorkingBytes = 50000000;
  int _cloudflareRequestsThisRun = 0;

  bool get isTesting => _isTesting;
  double? get lastDownloadMbps => _lastDownloadMbps;
  double? get lastUploadMbps => _lastUploadMbps;
  String get serverName => _servers.first.name;

  Uri _bust(Uri uri, [Map<String, String> extra = const {}]) {
    return uri.replace(
      queryParameters: {
        ...uri.queryParameters,
        ...extra,
        'r': DateTime.now().microsecondsSinceEpoch.toString(),
      },
    );
  }

  Future<void> pickBestServer() async {
    final candidates = <LibreSpeedServer>[
      _fallbackServer,
      ..._builtInBackupServers,
    ];

    var fetchedCount = 0;
    try {
      final response = await _client
          .get(_serverListUri)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is! Map<String, dynamic>) continue;
            try {
              final server = LibreSpeedServer.fromJson(entry);
              fetchedCount++;
              if (!candidates.any((candidate) => candidate.base == server.base)) {
                candidates.add(server);
              }
            } on FormatException {
              // Ignore invalid or non-HTTPS server entries.
            }
          }
        }
        if (kSpeedLog) {
          debugPrint('[Servers] list fetch: ok, $fetchedCount servers (https only)');
        }
      } else if (kSpeedLog) {
        debugPrint('[Servers] list fetch: failed (HTTP ${response.statusCode})');
      }
    } on Object catch (e) {
      if (kSpeedLog) {
        debugPrint('[Servers] list fetch: failed ($e)');
      }
      // Keep _fallbackServer and _builtInBackupServers
    }

    final resultsFuture = Future.wait(candidates.map(_quickPing));
    final staticFuture = Future.wait(
      _staticDownloadCandidates.map(_probeStaticServer),
    );
    final results = await resultsFuture;
    final staticResults = await staticFuture;

    final reachable = results.where((result) => result.value.isFinite).toList()
      ..sort((left, right) {
        // Guarantee Cloudflare Anycast Edge stays first if reachable
        final leftIsCloudflare = left.key.base == _fallbackServer.base;
        final rightIsCloudflare = right.key.base == _fallbackServer.base;
        if (leftIsCloudflare && !rightIsCloudflare) return -1;
        if (rightIsCloudflare && !leftIsCloudflare) return 1;
        return left.value.compareTo(right.value);
      });
    if (reachable.isEmpty) {
      // If ping check was blocked, still retain fallback servers
      _servers = candidates;
    } else {
      _servers = reachable.map((result) => result.key).toList();
    }

    // Build unified download candidate list:
    // 1. Cloudflare first (if reachable, or fallback if all failed)
    // 2. Static-file servers + non-backup LibreSpeed servers sorted by ping
    // 3. Built-in backup LibreSpeed servers (Tokyo, Amsterdam) last
    final downloadList = <_DownloadCandidate>[];
    for (final entry in reachable) {
      final s = entry.key;
      final isCf = s.base == _fallbackServer.base;
      final isBackup = _builtInBackupServers.any((b) => b.base == s.base);
      downloadList.add(
        _DownloadCandidate(
          name: s.name,
          downloadUri: s.download,
          warmUri: isCf ? null : s.ping,
          isCloudflare: isCf,
          isStaticFile: false,
          isLastResort: isBackup,
          pingMs: entry.value,
        ),
      );
    }
    for (final s in staticResults) {
      if (s != null) downloadList.add(s);
    }
    downloadList.sort((a, b) {
      if (a.isCloudflare && !b.isCloudflare) return -1;
      if (b.isCloudflare && !a.isCloudflare) return 1;
      if (a.isLastResort && !b.isLastResort) return 1;
      if (b.isLastResort && !a.isLastResort) return -1;
      return a.pingMs.compareTo(b.pingMs);
    });
    if (downloadList.isEmpty) {
      downloadList.add(
        _DownloadCandidate(
          name: _fallbackServer.name,
          downloadUri: _fallbackServer.download,
          warmUri: null,
          isCloudflare: true,
          isStaticFile: false,
          isLastResort: false,
          pingMs: double.infinity,
        ),
      );
    }
    _downloadCandidates = downloadList;
    _serversReady = true;
    _serverCacheTimestamp = DateTime.now();
  }

  Future<MapEntry<LibreSpeedServer, double>> _quickPing(
    LibreSpeedServer server,
  ) async {
    final isCf = server.base == _fallbackServer.base;
    try {
      if (isCf) _cloudflareRequestsThisRun++;
      final timer = Stopwatch()..start();
      final response = await _client
          .get(_bust(server.ping))
          .timeout(const Duration(seconds: 2));
      timer.stop();
      if (response.statusCode != 200 && response.statusCode != 204) {
        if (kSpeedLog) {
          debugPrint('[Candidate] name=${server.name} ping=failed reason=HTTP ${response.statusCode} valid=no');
        }
        return MapEntry(server, double.infinity);
      }
      final pingMs = timer.elapsedMicroseconds / 1000.0;
      if (kSpeedLog) {
        debugPrint('[Candidate] name=${server.name} ping=${pingMs.toStringAsFixed(1)}ms status=${response.statusCode} valid=yes');
      }
      return MapEntry(server, pingMs);
    } on Object catch (e) {
      if (kSpeedLog) {
        debugPrint('[Candidate] name=${server.name} ping=failed reason=$e valid=no');
      }
      return MapEntry(server, double.infinity);
    }
  }

  Future<_DownloadCandidate?> _probeStaticServer(
    StaticDownloadServer server,
  ) async {
    try {
      final timer = Stopwatch()..start();
      http.StreamedResponse response;
      try {
        final headReq = http.Request('HEAD', server.fileUri);
        response = await _client.send(headReq).timeout(const Duration(seconds: 2));
        await response.stream.drain<void>().catchError((_) {});
        if (response.statusCode != 200 && response.statusCode != 206) {
          final rangeReq = http.Request('GET', server.fileUri)
            ..headers['Range'] = 'bytes=0-0';
          response = await _client.send(rangeReq).timeout(const Duration(seconds: 2));
          await response.stream.drain<void>().catchError((_) {});
        }
      } catch (_) {
        final rangeReq = http.Request('GET', server.fileUri)
          ..headers['Range'] = 'bytes=0-0';
        response = await _client.send(rangeReq).timeout(const Duration(seconds: 2));
        await response.stream.drain<void>().catchError((_) {});
      }
      timer.stop();

      final status = response.statusCode;
      if (status != 200 && status != 206) {
        if (kSpeedLog) {
          debugPrint('[Candidate] name=${server.name} ping=failed reason=HTTP $status valid=no');
        }
        return null;
      }

      int? totalLength;
      final contentRange = response.headers['content-range'];
      if (contentRange != null) {
        final slashIdx = contentRange.lastIndexOf('/');
        if (slashIdx != -1) {
          totalLength = int.tryParse(contentRange.substring(slashIdx + 1).trim());
        }
      }
      totalLength ??= int.tryParse(response.headers['content-length'] ?? '');

      if (totalLength == null || totalLength < _minStaticFileBytes) {
        if (kSpeedLog) {
          debugPrint('[Candidate] name=${server.name} ping=failed reason=length=${totalLength ?? "unknown"} (<50MB) valid=no');
        }
        return null;
      }

      final pingMs = timer.elapsedMicroseconds / 1000.0;
      if (kSpeedLog) {
        debugPrint('[Candidate] name=${server.name} ping=${pingMs.toStringAsFixed(1)}ms status=$status length=$totalLength valid=yes');
      }
      return _DownloadCandidate(
        name: server.name,
        downloadUri: server.fileUri,
        warmUri: null,
        isCloudflare: false,
        isStaticFile: true,
        isLastResort: false,
        pingMs: pingMs,
      );
    } on Object catch (e) {
      if (kSpeedLog) {
        debugPrint('[Candidate] name=${server.name} ping=failed reason=$e valid=no');
      }
      return null;
    }
  }

  void dispose() {
    _serversReady = false;
    _serverCacheTimestamp = null;
    _downloadCandidates = [];
    if (_ownsClient) _client.close();
  }

  Future<SpeedtestResult> runSpeedTest({
    required void Function(
      String phase,
      double currentSpeedMbps,
      double progress,
    )
    onProgress,
  }) async {
    if (_isTesting) {
      throw StateError('A speed test is already running.');
    }

    _isTesting = true;
    _lastDownloadMbps = null;
    _lastUploadMbps = null;
    _cloudflareRequestsThisRun = 0;

    try {
      final cacheExpired = _serverCacheTimestamp == null ||
          DateTime.now().difference(_serverCacheTimestamp!) >= _serverCacheTtl;
      if (!_serversReady || cacheExpired) {
        onProgress('Finding server...', 0, 0.02);
        await pickBestServer();
      }

      // ── 1. Ping Phase ───────────────────────────────────────────────────
      onProgress('Testing Ping...', 0, 0.05);
      final pingMs = await _measurePing();

      // ── 2. Download Phase ───────────────────────────────────────────────
      final downloadMbps = await _measureDownload(onProgress);
      _lastDownloadMbps = downloadMbps;

      // ── 3. Upload Phase ─────────────────────────────────────────────────
      final uploadMbps = await _measureUpload(onProgress);
      _lastUploadMbps = uploadMbps;

      onProgress(
        'Test Completed',
        uploadMbps > 0 ? uploadMbps : downloadMbps,
        1.0,
      );
      return SpeedtestResult(
        pingMs: pingMs,
        downloadMbps: downloadMbps,
        uploadMbps: uploadMbps,
      );
    } finally {
      _isTesting = false;
    }
  }

  Future<double> _measurePing() async {
    final pingUri = _servers.first.ping;
    final isCf = _servers.first.base == _fallbackServer.base;
    try {
      if (isCf) _cloudflareRequestsThisRun++;
      await _client.get(_bust(pingUri)).timeout(_requestTimeout);
    } on Object {
      // The warm-up request is not included in the measured samples.
    }

    final results = <double>[];
    for (var i = 0; i < 5; i++) {
      try {
        if (isCf) _cloudflareRequestsThisRun++;
        final timer = Stopwatch()..start();
        final response = await _client
            .get(_bust(pingUri))
            .timeout(_requestTimeout);
        timer.stop();
        if (response.statusCode == 200 || response.statusCode == 204) {
          results.add(timer.elapsedMicroseconds / 1000.0);
        }
      } on Object {
        // Failed requests are excluded; the test fails if no samples succeed.
      }
    }

    if (results.isEmpty) {
      throw StateError('Ping test received no successful responses.');
    }
    results.sort();
    return max(1.0, results[results.length ~/ 2]);
  }

  // ── Download Implementation ────────────────────────────────────────────────

  Future<double> _measureDownload(
    void Function(String phase, double currentSpeedMbps, double progress)
    onProgress,
  ) async {
    onProgress('Testing Download...', 0, 0.15);

    final candidates = _downloadCandidates.isNotEmpty
        ? _downloadCandidates
        : _servers
            .map(
              (s) => _DownloadCandidate(
                name: s.name,
                downloadUri: s.download,
                warmUri: s.base == _fallbackServer.base ? null : s.ping,
                isCloudflare: s.base == _fallbackServer.base,
                isStaticFile: false,
                isLastResort: _builtInBackupServers.any((b) => b.base == s.base),
                pingMs: double.infinity,
              ),
            )
            .toList();

    Object? lastError;
    for (var i = 0; i < candidates.length; i++) {
      final candidate = candidates[i];
      if (i > 0) {
        onProgress('Connecting to ${candidate.name}...', 0, 0.15);
      }

      if (candidate.isCloudflare) {
        final startIdx = _cloudflareByteSizes.indexOf(_cloudflareWorkingBytes);
        final sizesToTry = startIdx >= 0
            ? _cloudflareByteSizes.sublist(startIdx)
            : _cloudflareByteSizes;

        for (final cfBytes in sizesToTry) {
          try {
            final speed = await _executeDownloadTest(
              candidate.downloadUri,
              warmUri: null,
              serverName: candidate.name,
              isCloudflare: true,
              isStaticFile: false,
              bytesPerRequestOverride: cfBytes,
              maxConnectionsOverride: 6,
              attemptNumber: i + 1,
              onProgress: onProgress,
            );
            if (speed > 0) {
              if (_cloudflareWorkingBytes != cfBytes && kSpeedLog) {
                debugPrint('[Download] Cloudflare working size updated: $cfBytes bytes');
              }
              _cloudflareWorkingBytes = cfBytes;
              return speed;
            }
          } on _DownloadRateLimitException catch (e) {
            lastError = e;
            if (kSpeedLog) {
              debugPrint('[Download] ${candidate.name}: 429 before data, waiting 1500ms and retrying with 2 lanes...');
            }
            await Future<void>.delayed(const Duration(milliseconds: 1500));
            try {
              final retrySpeed = await _executeDownloadTest(
                candidate.downloadUri,
                warmUri: null,
                serverName: candidate.name,
                isCloudflare: true,
                isStaticFile: false,
                bytesPerRequestOverride: cfBytes,
                initialConnectionsOverride: 2,
                maxConnectionsOverride: 2,
                attemptNumber: i + 1,
                onProgress: onProgress,
              );
              if (retrySpeed > 0) {
                _cloudflareWorkingBytes = cfBytes;
                return retrySpeed;
              }
            } catch (retryError) {
              lastError = retryError;
              if (kSpeedLog) {
                debugPrint('[Download] skip server=${candidate.name} reason=$retryError');
              }
            }
            break; // 429 on retry -> fail over to next server
          } catch (e) {
            lastError = e;
            if (kSpeedLog) {
              debugPrint('[Download] Cloudflare bytes=$cfBytes failed: $e');
            }
            // Try next smaller Cloudflare size if available
          }
        }
        if (kSpeedLog) {
          debugPrint('[Download] skip server=${candidate.name} reason=$lastError');
        }
        continue;
      }

      try {
        final speed = await _executeDownloadTest(
          candidate.downloadUri,
          warmUri: candidate.warmUri,
          serverName: candidate.name,
          isCloudflare: false,
          isStaticFile: candidate.isStaticFile,
          attemptNumber: i + 1,
          onProgress: onProgress,
        );
        if (speed > 0) return speed;
      } on _DownloadRateLimitException catch (e) {
        lastError = e;
        if (kSpeedLog) {
          debugPrint('[Download] ${candidate.name}: 429 before data, waiting 1500ms and retrying with 2 lanes...');
        }
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        try {
          final retrySpeed = await _executeDownloadTest(
            candidate.downloadUri,
            warmUri: candidate.warmUri,
            serverName: candidate.name,
            isCloudflare: false,
            isStaticFile: candidate.isStaticFile,
            initialConnectionsOverride: 2,
            maxConnectionsOverride: 2,
            attemptNumber: i + 1,
            onProgress: onProgress,
          );
          if (retrySpeed > 0) return retrySpeed;
        } catch (retryError) {
          lastError = retryError;
          if (kSpeedLog) {
            debugPrint('[Download] skip server=${candidate.name} reason=$retryError');
          }
        }
      } catch (e) {
        lastError = e;
        if (kSpeedLog) {
          debugPrint('[Download] skip server=${candidate.name} reason=$e');
        }
      }
    }

    throw StateError(
      'Download test failed on all endpoints. Last error: $lastError',
    );
  }

  /// Adaptive download test:
  ///  1. Warms up TCP+TLS connections in parallel before starting the timer (LibreSpeed only).
  ///  2. Starts with 6 connections and adds 2 more while throughput keeps
  ///     growing (stops scaling after 2 consecutive windows with <5% gain).
  ///  3. Samples speed every 200 ms (per-interval Mbps).
  ///  4. Stops early when speed is stable after _downloadMinDuration, or at
  ///     maxMs (_downloadMaxDuration, or min with _measurementDuration in tests).
  ///  5. Final result = best contiguous 15-sample (3s) window average after
  ///     ramp-up, falling back to trimmed mean or sustained average if shorter.
  ({http.Client client, String clientType}) _createDownloadClient() {
    if (Platform.isAndroid) {
      try {
        final engine = CronetEngine.build(
          cacheMode: CacheMode.disabled,
          enableHttp2: true,
          enableQuic: true,
        );
        return (
          client: CronetClient.fromCronetEngine(engine, closeEngine: true),
          clientType: 'cronet',
        );
      } catch (e) {
        if (kSpeedLog) {
          debugPrint('[Download] Cronet init failed, falling back to IOClient: $e');
        }
      }
    }
    return (
      client: IOClient(
        HttpClient()
          ..maxConnectionsPerHost = 16
          ..connectionTimeout = const Duration(seconds: 5)
          ..idleTimeout = const Duration(seconds: 15)
          ..autoUncompress = false,
      ),
      clientType: 'io',
    );
  }

  Future<double> _executeDownloadTest(
    Uri baseUri, {
    Uri? warmUri,
    String? serverName,
    bool isCloudflare = false,
    bool isStaticFile = false,
    int? bytesPerRequestOverride,
    int? initialConnectionsOverride,
    int? maxConnectionsOverride,
    int attemptNumber = 1,
    required void Function(String, double, double) onProgress,
  }) async {
    final created = _ownsClient ? _createDownloadClient() : null;
    final http.Client client = created?.client ?? _client;
    final clientType = created?.clientType ?? 'injected';
    if (kSpeedLog) {
      debugPrint('[Download] client=$clientType');
    }

    var requestCount = 0;
    var rateLimitCount = 0;
    var restarts = 0;
    var stopReason = 'unknown';
    int? firstStatus;
    int? firstTtfbMs;
    Object? firstError;
    var loggedAttempt = false;

    try {
      final bytesPerRequest = bytesPerRequestOverride ?? _downloadBytesPerRequest;
      final initialConnections =
          initialConnectionsOverride ?? _downloadInitialConnections;
      var maxConnections =
          maxConnectionsOverride ??
          max(_parallelConnections, _downloadMaxConnections);

      // Connection warm-up (before the timer starts, LibreSpeed only)
      if (warmUri != null && !isCloudflare && !isStaticFile) {
        final warmCount = min(initialConnections, maxConnections);
        await Future.wait(
          List.generate(warmCount, (_) async {
            requestCount++;
            try {
              final req = http.Request('GET', _bust(warmUri))
                ..headers['Accept-Encoding'] = 'identity'
                ..headers['Cache-Control'] = 'no-cache';
              final resp = await client
                  .send(req)
                  .timeout(const Duration(seconds: 3));
              await resp.stream.drain<void>();
            } catch (_) {
              // Ignore warm-up errors
            }
          }),
        );
      }

      if (kSpeedLog) {
        debugPrint('[Download] chosen=${serverName ?? baseUri.host}');
      }

      final timer = Stopwatch()..start();
      var totalBytes = 0;
      var stopWorkers = false;
      var activeLanes = 0;
      var spawnedLanes = 0;

      final maxMs = _ownsClient
          ? _downloadMaxDuration.inMilliseconds
          : min(
              _measurementDuration.inMilliseconds,
              _downloadMaxDuration.inMilliseconds,
            );
      final minMs = min(_downloadMinDuration.inMilliseconds, maxMs);
      final downloadDeadline = Duration(milliseconds: maxMs);

      // Ramp-up exclusion (samples before this time are ignored; 1500ms for 10s)
      final rampUpMs = (maxMs * 0.15).clamp(500, 1500).toInt();
      var rampUpBytes = 0;
      var rampUpCaptured = false;

      final done = Completer<void>();
      final stopSignal = Completer<void>();
      final workers = <Future<void>>[];
      final laneBytes = List<int>.filled(maxConnections, 0);

      // Per-interval speed samples (Mbps) collected after ramp-up
      final samples = <double>[];
      var lastTickMs = 0;
      var lastTickBytes = 0;
      var filteredSpeedMbps = 0.0;
      double? lastReportedSpeed;

      // Dynamic connection scaling state
      var scalingDone = false;
      var weakWindows = 0;
      var lastScaleCheckMs = 0;
      var lastScaleBytes = 0;
      var lastScaleChangeMs = 0;
      double? prevWindowSpeed;

      Future<void> worker(int lane) async {
        activeLanes++;
        try {
          while (!stopWorkers && timer.elapsedMilliseconds < maxMs) {
            final Uri uri;
            if (isStaticFile) {
              uri = _bust(baseUri);
            } else {
              final Map<String, String> extraParams = {};
              if (baseUri.queryParameters.containsKey('bytes')) {
                extraParams['bytes'] = '$bytesPerRequest';
              } else {
                final ckSize = (bytesPerRequest / 1048576).ceil().clamp(1, 100);
                extraParams['ckSize'] = '$ckSize';
              }
              uri = _bust(baseUri, extraParams);
            }

            requestCount++;
            if (isCloudflare) _cloudflareRequestsThisRun++;

            final reqTimer = Stopwatch()..start();
            final http.StreamedResponse response;
            try {
              final request = http.Request('GET', uri)
                ..headers['Accept-Encoding'] = 'identity'
                ..headers['Cache-Control'] = 'no-cache';
              response = await client.send(request).timeout(_requestTimeout);
              reqTimer.stop();
              firstStatus ??= response.statusCode;
              firstTtfbMs ??= reqTimer.elapsedMilliseconds;
            } catch (e) {
              reqTimer.stop();
              firstError ??= e;
              if (totalBytes > 0) break;
              rethrow;
            }

            if (response.statusCode == 429) {
              rateLimitCount++;
              await response.stream.drain<void>().catchError((_) {});
              if (totalBytes > 0) {
                // Mid-test 429: stop only this lane quietly and cap maxConnections.
                maxConnections = min(maxConnections, max(1, activeLanes - 1));
                break;
              } else {
                stopWorkers = true;
                throw const _DownloadRateLimitException();
              }
            }

            if (response.statusCode != 200) {
              firstError ??= 'HTTP ${response.statusCode}';
              if (totalBytes == 0) {
                throw StateError('HTTP ${response.statusCode}');
              }
              break;
            }

            if (stopWorkers || timer.elapsedMilliseconds >= maxMs) {
              await response.stream.listen((_) {}).cancel();
              break;
            }

            await _readStreamUntilDeadline(
              response.stream,
              timer,
              deadline: downloadDeadline,
              stopSignal: stopSignal.future,
              onChunk: (chunkBytes) {
                if (stopWorkers) return;
                totalBytes += chunkBytes;
                if (lane < laneBytes.length) {
                  laneBytes[lane] += chunkBytes;
                }
              },
            );
          }
        } catch (e) {
          firstError ??= e;
          if (totalBytes == 0) {
            stopWorkers = true;
            stopReason = 'error: $e';
            if (!done.isCompleted) done.completeError(e);
          }
        } finally {
          activeLanes--;
          // All lanes ended on their own (e.g. server closed)
          if (activeLanes == 0 && !done.isCompleted && !stopWorkers) {
            if (totalBytes > 0 &&
                timer.elapsedMilliseconds < minMs &&
                timer.elapsedMilliseconds < maxMs &&
                restarts < 2) {
              restarts++;
              final toSpawn = min(initialConnections, maxConnections);
              for (var i = 0; i < toSpawn; i++) {
                workers.add(worker(spawnedLanes));
                spawnedLanes++;
              }
            } else if (totalBytes > 0) {
              stopReason = timer.elapsedMilliseconds >= maxMs
                  ? 'max duration'
                  : 'lanes ended';
              done.complete();
            }
          }
        }
      }

      void spawn(int count) {
        for (var i = 0; i < count && spawnedLanes < maxConnections; i++) {
          workers.add(worker(spawnedLanes));
          spawnedLanes++;
        }
      }

      bool isStable() {
        if (samples.length < _downloadStableSamples) return false;
        final last = samples.sublist(samples.length - _downloadStableSamples);
        final avg = last.reduce((a, b) => a + b) / last.length;
        if (avg <= 0) return false;
        var maxDev = 0.0;
        for (final s in last) {
          maxDev = max(maxDev, (s - avg).abs());
        }
        return (maxDev / avg) < _downloadStableTolerance;
      }

      void tick() {
        if (done.isCompleted) return;

        final nowMs = timer.elapsedMilliseconds;
        final dtMs = nowMs - lastTickMs;
        if (dtMs <= 0) return;

        if (!rampUpCaptured && nowMs >= rampUpMs) {
          rampUpBytes = totalBytes;
          rampUpCaptured = true;
        }

        // Per-interval speed (Mbps)
        final instantSpeed =
            ((totalBytes - lastTickBytes) * 8.0) / (dtMs * 1000.0);
        lastTickMs = nowMs;
        lastTickBytes = totalBytes;

        if (nowMs >= rampUpMs) {
          samples.add(instantSpeed);
        }

        // Smooth exponential filter for the gauge only
        if (filteredSpeedMbps == 0.0) {
          filteredSpeedMbps = instantSpeed;
        } else {
          filteredSpeedMbps = 0.65 * filteredSpeedMbps + 0.35 * instantSpeed;
        }

        final progress =
            (0.15 + 0.50 * (nowMs / maxMs)).clamp(0.15, 0.65).toDouble();
        if (lastReportedSpeed == null ||
            (filteredSpeedMbps - lastReportedSpeed!).abs() > 1.0) {
          lastReportedSpeed = filteredSpeedMbps;
          onProgress('Testing Download...', filteredSpeedMbps, progress);
        }

        // ── Dynamic connection scaling (check about once per second) ──────
        if (!scalingDone &&
            (nowMs - lastScaleCheckMs) >= _downloadScaleInterval.inMilliseconds) {
          final windowMs = nowMs - lastScaleCheckMs;
          final windowSpeed =
              ((totalBytes - lastScaleBytes) * 8.0) / (windowMs * 1000.0);
          final canScale =
              spawnedLanes < maxConnections && nowMs < maxMs * 0.70;

          if (kSpeedLog) {
            debugPrint(
              '[Download] t=${(nowMs / 1000).toStringAsFixed(1)}s '
              'lanes=$activeLanes/$maxConnections '
              'speed=${windowSpeed.toStringAsFixed(1)} Mbps',
            );
          }

          if (canScale &&
              (prevWindowSpeed == null ||
                  windowSpeed > prevWindowSpeed! * (1.0 + _downloadScaleGain))) {
            weakWindows = 0;
            spawn(_downloadConnectionStep);
            lastScaleChangeMs = nowMs;
          } else {
            weakWindows++;
            if (weakWindows >= 2 || !canScale) {
              scalingDone = true;
            }
          }
          prevWindowSpeed = windowSpeed;
          lastScaleCheckMs = nowMs;
          lastScaleBytes = totalBytes;
        }

        // ── Stop conditions ───────────────────────────────────────────────
        if (nowMs >= maxMs) {
          stopReason = 'max duration';
          done.complete();
        } else if (nowMs >= minMs &&
            scalingDone &&
            (nowMs - lastScaleChangeMs) >= 1500 &&
            isStable()) {
          stopReason = 'stable';
          done.complete();
        }
      }

      // Spawn all initial lanes at t=0 (no stagger).
      spawn(min(initialConnections, maxConnections));

      final ticker = Timer.periodic(_downloadSampleInterval, (_) => tick());
      try {
        await done.future;
      } finally {
        ticker.cancel();
        stopWorkers = true;
        if (!stopSignal.isCompleted) stopSignal.complete();
        timer.stop();
      }

      // Wait for all lanes to close cleanly (errors already handled above).
      await Future.wait(workers.map((w) => w.catchError((_) {})));

      if (kSpeedLog && !loggedAttempt) {
        loggedAttempt = true;
        debugPrint(
          '[Download] try=$attemptNumber server=${serverName ?? baseUri.host} '
          'uri=$baseUri status=${firstStatus ?? "none"} '
          'ttfb=${firstTtfbMs ?? -1}ms bytes=$totalBytes '
          'error=${firstError ?? "none"}',
        );
      }

      if (totalBytes <= 0) {
        throw StateError('Download test received no data.');
      }

      // ── Final result: best contiguous 15-sample (3s) window average ─────
      // Finds the highest-throughput 3-second steady-state window after ramp-up
      // so transient dips do not dilute the measured line speed.
      double finalMbps;
      if (samples.length >= 15) {
        var bestSum = 0.0;
        var windowSum = 0.0;
        for (var i = 0; i < samples.length; i++) {
          windowSum += samples[i];
          if (i >= 15) {
            windowSum -= samples[i - 15];
          }
          if (i >= 14 && windowSum > bestSum) {
            bestSum = windowSum;
          }
        }
        finalMbps = bestSum / 15.0;
      } else if (samples.length >= 5) {
        final sorted = [...samples]..sort();
        final trim = (sorted.length * _downloadTrimFraction).floor();
        final trimmed = sorted.sublist(trim, sorted.length - trim);
        finalMbps = trimmed.reduce((a, b) => a + b) / trimmed.length;
      } else {
        // Fallback (very short test): sustained average after ramp-up
        final totalMs = timer.elapsedMilliseconds;
        if (rampUpCaptured && totalMs > rampUpMs && totalBytes > rampUpBytes) {
          final sustainedBytes = totalBytes - rampUpBytes;
          final sustainedMs = totalMs - rampUpMs;
          finalMbps = (sustainedBytes * 8.0) / (sustainedMs * 1000.0);
        } else {
          finalMbps = (totalBytes * 8.0) / (totalMs * 1000.0);
        }
      }

      if (kSpeedLog) {
        final elapsedMs = timer.elapsedMilliseconds;
        final avgMbps = elapsedMs > 0
            ? (totalBytes * 8.0) / (elapsedMs * 1000.0)
            : 0.0;
        debugPrint(
          '[Download] cloudflareRequests=$_cloudflareRequestsThisRun '
          'requests=$requestCount restarts=$restarts 429s=$rateLimitCount '
          'stop=$stopReason final=${finalMbps.toStringAsFixed(1)} Mbps '
          'elapsedMs=$elapsedMs totalBytes=$totalBytes '
          'avgMbps=${avgMbps.toStringAsFixed(1)} laneBytes=$laneBytes',
        );
      }

      return finalMbps;
    } finally {
      if (_ownsClient) {
        client.close();
      }
    }
  }

  // ── Upload Implementation ──────────────────────────────────────────────────

  Future<double> _measureUpload(
    void Function(String phase, double currentSpeedMbps, double progress)
    onProgress,
  ) async {
    onProgress('Testing Upload...', 0, 0.65);

    for (final server in _servers) {
      try {
        final speed = await _executeUploadTest(
          server.upload,
          onProgress: onProgress,
        );
        if (speed > 0) return speed;
      } catch (_) {
        // Continue to the next upload endpoint.
      }
    }

    // If upload endpoints fail completely or return 0, report 0 gracefully
    return 0.0;
  }

  Future<double> _executeUploadTest(
    Uri uploadUri, {
    required void Function(String, double, double) onProgress,
  }) async {
    final timer = Stopwatch()..start();
    final uploadBody = Uint8List(_uploadBytesPerRequest);
    var totalBytes = 0;
    var stopWorkers = false;
    var hitRateLimit = false;

    final samples = <_TimeSample>[];
    var filteredSpeedMbps = 0.0;
    var lastUiUpdateMs = 0;

    final rampUpMs = (_measurementDuration.inMilliseconds * 0.15)
        .clamp(500, 1200)
        .toInt();
    var rampUpBytes = 0;
    var rampUpCaptured = false;

    void sampleAndReport({bool force = false}) {
      final nowMs = timer.elapsedMilliseconds;
      if (nowMs <= 0) return;

      if (!rampUpCaptured && nowMs >= rampUpMs) {
        rampUpBytes = totalBytes;
        rampUpCaptured = true;
      }

      samples.add(_TimeSample(nowMs, totalBytes));

      while (samples.length > 1 && (nowMs - samples.first.timestampMs) > 1000) {
        samples.removeAt(0);
      }

      final oldest = samples.first;
      final dtMs = nowMs - oldest.timestampMs;
      final dbBytes = totalBytes - oldest.totalBytes;

      if (dtMs >= 150 && dbBytes > 0) {
        final instantSpeed = (dbBytes * 8.0) / (dtMs * 1000.0);
        if (filteredSpeedMbps == 0.0) {
          filteredSpeedMbps = instantSpeed;
        } else {
          filteredSpeedMbps = 0.65 * filteredSpeedMbps + 0.35 * instantSpeed;
        }
      }

      if (!force && (nowMs - lastUiUpdateMs) < 80) return;
      lastUiUpdateMs = nowMs;

      final progress =
          (0.65 +
                  0.35 *
                      (timer.elapsedMicroseconds /
                          _measurementDuration.inMicroseconds))
              .clamp(0.65, 1.0)
              .toDouble();

      final displaySpeed = filteredSpeedMbps > 0
          ? filteredSpeedMbps
          : (totalBytes > 0 ? (totalBytes * 8.0) / (nowMs * 1000.0) : 0.0);

      onProgress('Testing Upload...', displaySpeed, progress);
    }

    Future<void> worker(int lane) async {
      try {
        while (!stopWorkers && timer.elapsed < _measurementDuration) {
          final request = http.Request('POST', _bust(uploadUri))
            ..headers['Content-Type'] = 'application/octet-stream'
            ..bodyBytes = uploadBody;
          final response = await _client.send(request).timeout(_requestTimeout);
          await response.stream.drain<void>().timeout(_requestTimeout);

          if (response.statusCode >= 200 && response.statusCode < 300) {
            totalBytes += _uploadBytesPerRequest;
            sampleAndReport();
          } else if (response.statusCode == 429) {
            hitRateLimit = true;
            stopWorkers = true;
            throw StateError('Rate limited (HTTP 429)');
          } else {
            break;
          }
        }
      } catch (e) {
        if (totalBytes == 0 || hitRateLimit) {
          stopWorkers = true;
          rethrow;
        }
      }
    }

    await Future.wait(
      List.generate(_parallelConnections, (lane) => worker(lane)),
    );
    timer.stop();
    sampleAndReport(force: true);

    if (totalBytes <= 0) {
      throw StateError('Upload received no data.');
    }

    final totalMs = timer.elapsedMilliseconds;
    if (rampUpCaptured && totalMs > rampUpMs && totalBytes > rampUpBytes) {
      final sustainedBytes = totalBytes - rampUpBytes;
      final sustainedMs = totalMs - rampUpMs;
      return (sustainedBytes * 8.0) / (sustainedMs * 1000.0);
    }

    return (totalBytes * 8.0) / (totalMs * 1000.0);
  }

  // ── Stream Reader Helper ───────────────────────────────────────────────────

  Future<int> _readStreamUntilDeadline(
    Stream<List<int>> stream,
    Stopwatch timer, {
    required void Function(int chunkBytes) onChunk,
    Future<void>? stopSignal, // optional: cancel early (used by download)
    Duration? deadline,
  }) async {
    final effectiveDeadline = deadline ?? _measurementDuration;
    final completer = Completer<void>();
    var receivedBytes = 0;
    Timer? deadlineTimer;
    late StreamSubscription<List<int>> subscription;

    void complete() {
      deadlineTimer?.cancel();
      if (!completer.isCompleted) completer.complete();
    }

    subscription = stream.listen(
      (chunk) {
        if (timer.elapsed >= effectiveDeadline) {
          unawaited(subscription.cancel().then((_) => complete()));
          return;
        }
        receivedBytes += chunk.length;
        onChunk(chunk.length);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!completer.isCompleted) {
          deadlineTimer?.cancel();
          completer.completeError(error, stackTrace);
        }
      },
      onDone: complete,
      cancelOnError: true,
    );

    // Early stop (e.g. speed already stable)
    stopSignal?.then((_) {
      if (!completer.isCompleted) {
        unawaited(subscription.cancel().then((_) => complete()));
      }
    });

    final remaining = effectiveDeadline - timer.elapsed;
    if (completer.isCompleted) {
      return receivedBytes;
    }
    if (remaining <= Duration.zero) {
      await subscription.cancel();
      complete();
    } else {
      deadlineTimer = Timer(remaining, () {
        unawaited(subscription.cancel().then((_) => complete()));
      });
    }

    await completer.future.timeout(_requestTimeout);
    return receivedBytes;
  }
}

class _DownloadRateLimitException implements Exception {
  const _DownloadRateLimitException();

  @override
  String toString() => 'Rate limited (HTTP 429)';
}
