import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:wifi_audit_app/services/speedtest_service.dart';

class _FakeHttpClient extends http.BaseClient {
  final bool simulatePrimaryServerBlock;
  final bool failAllDownloads;
  var fallbackDownloadRequests = 0;
  var fallbackUploadRequests = 0;

  _FakeHttpClient({
    this.simulatePrimaryServerBlock = false,
    this.failAllDownloads = false,
  });

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final uri = request.url;

    if (uri.host == 'librespeed.org' &&
        uri.path == '/backend-servers/servers.php') {
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            '[{"name":"Fast test server",'
            '"server":"https://fast.speedtest.test/backend",'
            '"dlURL":"garbage.php","ulURL":"empty.php",'
            '"pingURL":"empty.php"}]',
          ),
        ),
        200,
      );
    }

    if (request.method == 'GET' &&
        (uri.path == '/backend/empty.php' || uri.path == '/__down')) {
      if (uri.host == 'speed.cloudflare.com' ||
          uri.host == 'ams.speedtest.clouvider.net') {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      if (uri.queryParameters['bytes'] == '0' ||
          uri.path == '/backend/empty.php') {
        return http.StreamedResponse(Stream.fromIterable([<int>[]]), 200);
      }
      if (failAllDownloads ||
          (simulatePrimaryServerBlock && uri.host == 'fast.speedtest.test')) {
        return http.StreamedResponse(
          Stream.fromIterable([<int>[]]),
          failAllDownloads ? 503 : 429,
        );
      }
      if (uri.host == 'speed.cloudflare.com' ||
          uri.host == 'ams.speedtest.clouvider.net') {
        fallbackDownloadRequests++;
      }
      final chunk = Uint8List(65536);
      final stream = Stream.fromIterable(List.generate(16, (_) => chunk));
      return http.StreamedResponse(stream, 200);
    }

    if (request.method == 'GET' && uri.path == '/backend/garbage.php') {
      if (uri.host == 'ams.speedtest.clouvider.net' ||
          uri.host == 'speed.cloudflare.com') {
        fallbackDownloadRequests++;
      }
      if (failAllDownloads ||
          (simulatePrimaryServerBlock && uri.host == 'fast.speedtest.test')) {
        return http.StreamedResponse(
          Stream.fromIterable([<int>[]]),
          failAllDownloads ? 503 : 429,
        );
      }
      final chunk = Uint8List(65536);
      final stream = Stream.fromIterable(List.generate(16, (_) => chunk));
      return http.StreamedResponse(stream, 200);
    }

    if (request.method == 'POST' &&
        (uri.path == '/backend/empty.php' || uri.path == '/__up')) {
      if (uri.host == 'speed.cloudflare.com' ||
          uri.host == 'ams.speedtest.clouvider.net') {
        fallbackUploadRequests++;
      }
      if (simulatePrimaryServerBlock && uri.host == 'fast.speedtest.test') {
        return http.StreamedResponse(Stream.fromIterable([<int>[]]), 429);
      }
      return http.StreamedResponse(
        Stream.fromIterable([utf8.encode('OK')]),
        200,
      );
    }

    return http.StreamedResponse(Stream.fromIterable([<int>[]]), 404);
  }
}

void main() {
  test('parses HTTPS LibreSpeed server URLs and rejects HTTP', () {
    final server = LibreSpeedServer.fromJson({
      'name': 'Test server',
      'server': ' //speedtest.test/backend ',
      'dlURL': 'garbage.php',
      'ulURL': 'empty.php',
      'pingURL': 'empty.php',
    });

    expect(server.base, Uri.parse('https://speedtest.test/backend/'));
    expect(
      server.download,
      Uri.parse('https://speedtest.test/backend/garbage.php'),
    );
    expect(
      () => LibreSpeedServer.fromJson({
        'name': 'Insecure server',
        'server': 'http://speedtest.test/',
      }),
      throwsFormatException,
    );
  });

  group('SpeedtestService', () {
    test(
      'runs successfully and reports progress for both download and upload',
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
      },
    );

    test(
      'fails over to the fallback server when the selected server rate limits',
      () async {
        final client = _FakeHttpClient(simulatePrimaryServerBlock: true);
        final service = SpeedtestService.forTesting(
          client: client,
          measurementDuration: const Duration(milliseconds: 500),
          parallelConnections: 2,
          downloadBytesPerRequest: 1000000,
          uploadBytesPerRequest: 100000,
        );

        final result = await service.runSpeedTest(onProgress: (_, _, _) {});

        // Download should still work via fallback CDN
        expect(client.fallbackDownloadRequests, greaterThan(0));
        expect(result.downloadMbps, greaterThan(0));
        // Upload should also work via fallback upload endpoint
        expect(client.fallbackUploadRequests, greaterThan(0));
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
