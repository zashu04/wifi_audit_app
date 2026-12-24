import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:wifi_audit_app/services/speedtest_service.dart';

class _FakeHttpClient extends http.BaseClient {
  static const _mirrorHosts = {
    'sin-speed.hetzner.com',
    'sgp-ping.vultr.com',
    'speedtest.singapore.linode.com',
  };

  final bool blockCloudflare;
  final bool blockMirrors;
  final bool failAllDownloads;

  final List<String> requestedHosts = [];
  var mirrorDownloadRequests = 0;
  var tokyoDownloadRequests = 0;
  var tokyoUploadRequests = 0;

  _FakeHttpClient({
    this.blockCloudflare = false,
    this.blockMirrors = false,
    this.failAllDownloads = false,
  });

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final uri = request.url;
    requestedHosts.add(uri.host);

    // Cloudflare Anycast
    if (uri.host == 'speed.cloudflare.com') {
      if (blockCloudflare) {
        return http.StreamedResponse(Stream.fromIterable([<int>[]]), 503);
      }
      if (request.method == 'GET' && uri.path == '/__down') {
        if (uri.queryParameters['bytes'] == '0') {
          return http.StreamedResponse(Stream.fromIterable([<int>[]]), 200);
        }
        if (failAllDownloads) {
          return http.StreamedResponse(Stream.fromIterable([<int>[]]), 503);
        }
        final chunk = Uint8List(65536);
        final stream = Stream.fromIterable(List.generate(16, (_) => chunk));
        return http.StreamedResponse(stream, 200);
      }
      if (request.method == 'POST' && uri.path == '/__up') {
        return http.StreamedResponse(
          Stream.fromIterable([utf8.encode('OK')]),
          200,
        );
      }
    }

    // Singapore static mirrors (download-only)
    if (_mirrorHosts.contains(uri.host) && request.method == 'GET') {
      if (request.headers['Range'] == 'bytes=0-0') {
        if (blockMirrors) {
          return http.StreamedResponse(Stream.fromIterable([<int>[]]), 503);
        }
        return http.StreamedResponse(
          Stream.value([0]),
          206,
          headers: {'content-range': 'bytes 0-0/1073741824'},
        );
      }
      if (blockMirrors || failAllDownloads) {
        return http.StreamedResponse(Stream.fromIterable([<int>[]]), 503);
      }
      mirrorDownloadRequests++;
      final chunk = Uint8List(65536);
      final stream = Stream.fromIterable(List.generate(16, (_) => chunk));
      return http.StreamedResponse(stream, 200);
    }

    // LibreSpeed Tokyo (A573) backup
    if (uri.host == 'librespeed.a573.net') {
      if (request.method == 'GET' && uri.path == '/backend/empty.php') {
        return http.StreamedResponse(Stream.fromIterable([<int>[]]), 200);
      }
      if (request.method == 'GET' && uri.path == '/backend/garbage.php') {
        if (failAllDownloads) {
          return http.StreamedResponse(Stream.fromIterable([<int>[]]), 503);
        }
        tokyoDownloadRequests++;
        final chunk = Uint8List(65536);
        final stream = Stream.fromIterable(List.generate(16, (_) => chunk));
        return http.StreamedResponse(stream, 200);
      }
      if (request.method == 'POST' && uri.path == '/backend/empty.php') {
        tokyoUploadRequests++;
        return http.StreamedResponse(
          Stream.fromIterable([utf8.encode('OK')]),
          200,
        );
      }
    }

    return http.StreamedResponse(Stream.fromIterable([<int>[]]), 404);
  }
}

void main() {
  group('SpeedtestService', () {
    test(
      'normal run succeeds and never contacts librespeed.org or clouvider',
      () async {
        final client = _FakeHttpClient();
        final service = SpeedtestService.forTesting(
          client: client,
          measurementDuration: const Duration(milliseconds: 500),
          parallelConnections: 2,
          downloadBytesPerRequest: 1000000,
          uploadBytesPerRequest: 100000,
        );

        final phases = <String>[];

        final result = await service.runSpeedTest(
          onProgress: (phase, currentSpeedMbps, progress) {
            phases.add(phase);
          },
        );

        expect(result.pingMs, greaterThanOrEqualTo(0));
        expect(result.downloadMbps, greaterThan(0));
        expect(result.uploadMbps, greaterThan(0));
        expect(phases, contains('Testing Ping...'));
        expect(phases, contains('Testing Download...'));
        expect(phases, contains('Testing Upload...'));
        expect(phases, contains('Test Completed'));
        expect(
          client.requestedHosts.any((h) => h.contains('librespeed.org')),
          isFalse,
        );
        expect(
          client.requestedHosts.any((h) => h.contains('clouvider')),
          isFalse,
        );
      },
    );

    test(
      'falls back to Singapore mirror for download and Tokyo for upload when Cloudflare is blocked',
      () async {
        final client = _FakeHttpClient(blockCloudflare: true);
        final service = SpeedtestService.forTesting(
          client: client,
          measurementDuration: const Duration(milliseconds: 500),
          parallelConnections: 2,
          downloadBytesPerRequest: 1000000,
          uploadBytesPerRequest: 100000,
        );

        final result = await service.runSpeedTest(onProgress: (_, _, _) {});

        expect(client.mirrorDownloadRequests, greaterThan(0));
        expect(result.downloadMbps, greaterThan(0));
        expect(client.tokyoUploadRequests, greaterThan(0));
        expect(result.uploadMbps, greaterThan(0));
      },
    );

    test(
      'falls back to Tokyo for download when Cloudflare and mirrors are blocked',
      () async {
        final client = _FakeHttpClient(
          blockCloudflare: true,
          blockMirrors: true,
        );
        final service = SpeedtestService.forTesting(
          client: client,
          measurementDuration: const Duration(milliseconds: 500),
          parallelConnections: 2,
          downloadBytesPerRequest: 1000000,
          uploadBytesPerRequest: 100000,
        );

        final result = await service.runSpeedTest(onProgress: (_, _, _) {});

        expect(client.mirrorDownloadRequests, 0);
        expect(client.tokyoDownloadRequests, greaterThan(0));
        expect(result.downloadMbps, greaterThan(0));
        expect(client.tokyoUploadRequests, greaterThan(0));
        expect(result.uploadMbps, greaterThan(0));
      },
    );

    test('fails clearly when all download endpoints are unavailable', () async {
      final client = _FakeHttpClient(failAllDownloads: true);
      final service = SpeedtestService.forTesting(
        client: client,
        measurementDuration: const Duration(milliseconds: 250),
        parallelConnections: 2,
        downloadBytesPerRequest: 1000000,
        uploadBytesPerRequest: 100000,
      );
      addTearDown(() {
        service.dispose();
        client.close();
      });

      await expectLater(
        service.runSpeedTest(onProgress: (_, _, _) {}),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Download test failed on all endpoints'),
          ),
        ),
      );
      expect(service.lastDownloadMbps, isNull);
      expect(service.isTesting, isFalse);
    });

    test('prevents running two tests concurrently', () async {
      final client = _FakeHttpClient();
      final service = SpeedtestService.forTesting(
        client: client,
        measurementDuration: const Duration(milliseconds: 500),
        parallelConnections: 1,
        downloadBytesPerRequest: 100000,
        uploadBytesPerRequest: 100000,
      );

      // Start the first test (don't await)
      final firstTest = service.runSpeedTest(onProgress: (_, _, _) {});

      // Starting a second test should throw
      expect(
        () => service.runSpeedTest(onProgress: (_, _, _) {}),
        throwsA(isA<StateError>()),
      );

      // Clean up
      await firstTest;
    });
  });
}
