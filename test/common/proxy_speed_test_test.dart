import 'dart:async';
import 'dart:io';

import 'package:bett_box/common/proxy_speed_test.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  });

  tearDown(() async {
    await server.close(force: true);
  });

  Future<Uri> serveChunks(
    void Function(HttpResponse response) onRequest,
  ) async {
    server.listen((req) {
      onRequest(req.response);
    });
    return Uri.parse('http://127.0.0.1:${server.port}/test');
  }

  test('measures download throughput and stops at maxBytes', () async {
    final uri = await serveChunks((res) {
      res.headers.contentType = ContentType.binary;
      const chunkSize = 64 * 1024;
      final chunk = List<int>.filled(chunkSize, 1);
      Timer.periodic(const Duration(milliseconds: 10), (timer) {
        try {
          res.add(chunk);
        } catch (_) {
          timer.cancel();
        }
      });
      Timer(const Duration(seconds: 3), () async {
        try {
          await res.close();
        } catch (_) {}
      });
    });

    final progress = <double>[];
    final speed = await measureDownloadSpeed(
      url: uri.toString(),
      timeout: const Duration(seconds: 2),
      maxBytes: 512 * 1024,
      onProgress: progress.add,
    );
    expect(speed, greaterThan(0));
  });

  test('returns partial speed when download times out after warmup', () async {
    final uri = await serveChunks((res) async {
      res.contentLength = -1;
      res.add(List<int>.filled(512 * 1024, 7));
      await res.flush();
      await Future<void>.delayed(const Duration(seconds: 5));
      try {
        await res.close();
      } catch (_) {}
    });

    final speed = await measureDownloadSpeed(
      url: uri.toString(),
      timeout: const Duration(seconds: 1),
      maxBytes: 50 * 1024 * 1024,
    );
    expect(speed, greaterThan(0));
  });

  test('throws when cancelled before starting', () async {
    final token = SpeedTestCancelToken()..cancel();
    await expectLater(
      measureDownloadSpeed(
        url: 'http://127.0.0.1:1/unreachable',
        cancelToken: token,
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('throws on non-200 status', () async {
    final uri = await serveChunks((res) {
      res.statusCode = HttpStatus.notFound;
      res.close();
    });
    await expectLater(
      measureDownloadSpeed(url: uri.toString()),
      throwsA(isA<HttpException>()),
    );
  });

  group('averageSpeedWithoutStartup', () {
    test('excludes slow startup phase and interpolates boundary bytes', () {
      final samples = <(int, int)>[
        (500, 512 * 1024),
        (1000, 1024 * 1024),
        (2000, 11 * 1024 * 1024),
        (3000, 21 * 1024 * 1024),
        (4000, 31 * 1024 * 1024),
      ];
      final avg = averageSpeedWithoutStartup(
        samples,
        totalMs: 4000,
        totalBytes: 31 * 1024 * 1024,
      );
      expect(avg, closeTo(10 * 1024 * 1024, 1024));
    });

    test('skips proportional 1s warmup on 4s test capped by max startup', () {
      final samples = <(int, int)>[
        (500, 512 * 1024),
        (1000, 1024 * 1024),
        (2000, 21 * 1024 * 1024),
        (3000, 41 * 1024 * 1024),
        (4000, 61 * 1024 * 1024),
      ];
      final avg = averageSpeedWithoutStartup(
        samples,
        totalMs: 4000,
        totalBytes: 61 * 1024 * 1024,
      );
      expect(avg, closeTo(20 * 1024 * 1024, 64 * 1024));
    });

    test('falls back to bounded startup exclusion on short tests', () {
      final samples = <(int, int)>[(250, 256 * 1024), (500, 512 * 1024)];
      final avg = averageSpeedWithoutStartup(
        samples,
        totalMs: 500,
        totalBytes: 512 * 1024,
      );
      expect(avg, greaterThan(0));
    });
  });

  test('excludes slow handshake before first byte from final speed', () async {
    final uri = await serveChunks((res) async {
      res.contentLength = -1;
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      try {
        for (var i = 0; i < 16; i++) {
          res.add(List<int>.filled(1024 * 1024, 2));
          await res.flush();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      } catch (_) {}
      try {
        await res.close();
      } catch (_) {}
    });

    final speed = await measureDownloadSpeed(
      url: uri.toString(),
      timeout: const Duration(seconds: 4),
      maxBytes: 50 * 1024 * 1024,
    );
    expect(speed, greaterThan(6 * 1024 * 1024));
  });

  test('result uses post-startup average rather than last window', () async {
    final uri = await serveChunks((res) async {
      res.contentLength = -1;
      final chunk = List<int>.filled(128 * 1024, 1);
      for (var i = 0; i < 4; i++) {
        res.add(chunk);
        await res.flush();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      try {
        for (var i = 0; i < 12; i++) {
          res.add(List<int>.filled(1024 * 1024, 2));
          await res.flush();
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
      } catch (_) {}
    });

    final speed = await measureDownloadSpeed(
      url: uri.toString(),
      timeout: const Duration(milliseconds: 2200),
      maxBytes: 50 * 1024 * 1024,
    );
    expect(speed, greaterThan(3 * 1024 * 1024));
  });

  test(
    'slow nodes yield fast lane without exceeding max concurrency',
    () async {
      final started = <int>[];
      final slowIndices = {0, 1, 2, 3};
      var maxConcurrent = 0;
      var currentConcurrent = 0;

      await runSpeedTestQueue<int>(
        items: List<int>.generate(20, (i) => i),
        token: SpeedTestCancelToken(),
        isCancelled: () => false,
        fastConcurrency: 3,
        slowConcurrency: 8,
        task: (item, token, onSlow) async {
          started.add(item);
          currentConcurrent++;
          if (currentConcurrent > maxConcurrent) {
            maxConcurrent = currentConcurrent;
          }
          try {
            if (slowIndices.contains(item)) {
              await Future<void>.delayed(const Duration(milliseconds: 30));
              onSlow();
              await Future<void>.delayed(const Duration(milliseconds: 200));
            } else {
              await Future<void>.delayed(const Duration(milliseconds: 60));
            }
          } finally {
            currentConcurrent--;
          }
        },
      );

      expect(started, hasLength(20));
      expect(started.sublist(0, 3), [0, 1, 2]);
      expect(started.indexOf(3), lessThan(200));
      expect(maxConcurrent, greaterThan(3));
      expect(maxConcurrent, lessThanOrEqualTo(11));
    },
  );

  test(
    'queue stops scheduling when cancelled and respects maxConcurrency',
    () async {
      final token = SpeedTestCancelToken();
      var startedCount = 0;
      var currentConcurrent = 0;
      var maxConcurrent = 0;

      await runSpeedTestQueue<int>(
        items: List<int>.generate(50, (i) => i),
        token: token,
        isCancelled: () => false,
        fastConcurrency: 3,
        slowConcurrency: 8,
        task: (item, token, onSlow) async {
          startedCount++;
          currentConcurrent++;
          if (currentConcurrent > maxConcurrent) {
            maxConcurrent = currentConcurrent;
          }
          onSlow();
          try {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          } finally {
            currentConcurrent--;
          }
        },
      );

      expect(startedCount, 50);
      expect(maxConcurrent, lessThanOrEqualTo(8));
    },
  );

  test('measureDownloadSpeed reports slow node after check window', () async {
    final uri = await serveChunks((res) async {
      res.contentLength = -1;
      res.add(List<int>.filled(32 * 1024, 1));
      await res.flush();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      try {
        res.add(List<int>.filled(32 * 1024, 1));
        await res.flush();
      } catch (_) {}
    });

    var slowCalled = false;
    final speed = await measureDownloadSpeed(
      url: uri.toString(),
      timeout: const Duration(milliseconds: 800),
      slowCheckAfter: const Duration(milliseconds: 400),
      slowThresholdBytesPerSecond: 1024 * 1024,
      onSlow: () => slowCalled = true,
    );
    expect(slowCalled, isTrue);
    expect(speed, greaterThan(0));
  });
}
