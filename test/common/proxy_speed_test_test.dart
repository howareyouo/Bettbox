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

  group('endingWindowSpeed', () {
    test('uses last 1s of transfer and interpolates start boundary bytes', () {
      final samples = <(int, int)>[
        (0, 0),
        (500, 5 * 1024 * 1024),
        (1000, 10 * 1024 * 1024),
        (2000, 20 * 1024 * 1024),
        (3000, 40 * 1024 * 1024),
        (4000, 60 * 1024 * 1024),
      ];
      final rate = endingWindowSpeed(
        samples,
        totalMs: 4000,
        totalBytes: 60 * 1024 * 1024,
      );
      expect(rate, closeTo(20 * 1024 * 1024, 64 * 1024));
    });

    test('interpolates boundary between two samples', () {
      final samples = <(int, int)>[
        (0, 0),
        (800, 8 * 1024 * 1024),
        (1600, 24 * 1024 * 1024),
      ];
      final rate = endingWindowSpeed(
        samples,
        totalMs: 1600,
        totalBytes: 24 * 1024 * 1024,
      );
      expect(rate, closeTo(18 * 1024 * 1024, 64 * 1024));
    });

    test('uses whole transfer when shorter than 1s window', () {
      final samples = <(int, int)>[(250, 256 * 1024), (500, 512 * 1024)];
      final rate = endingWindowSpeed(
        samples,
        totalMs: 500,
        totalBytes: 512 * 1024,
      );
      expect(rate, closeTo(1024 * 1024, 64 * 1024));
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

  test('result reflects last window speed rather than startup average', () async {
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

  test('queue never exceeds fixed concurrency and runs all items', () async {
    final started = <int>[];
    var maxConcurrent = 0;
    var currentConcurrent = 0;

    await runSpeedTestQueue<int>(
      items: List<int>.generate(20, (i) => i),
      token: SpeedTestCancelToken(),
      isCancelled: () => false,
      concurrency: 3,
      task: (item, token) async {
        started.add(item);
        currentConcurrent++;
        if (currentConcurrent > maxConcurrent) {
          maxConcurrent = currentConcurrent;
        }
        try {
          await Future<void>.delayed(
            Duration(milliseconds: item.isEven ? 40 : 15),
          );
        } finally {
          currentConcurrent--;
        }
      },
    );

    expect(started, hasLength(20));
    expect(started.sublist(0, 3), [0, 1, 2]);
    expect(maxConcurrent, 3);
  });

  test('queue runs serially when concurrency is 1', () async {
    var currentConcurrent = 0;
    var maxConcurrent = 0;

    await runSpeedTestQueue<int>(
      items: List<int>.generate(10, (i) => i),
      token: SpeedTestCancelToken(),
      isCancelled: () => false,
      concurrency: 1,
      task: (item, token) async {
        currentConcurrent++;
        if (currentConcurrent > maxConcurrent) {
          maxConcurrent = currentConcurrent;
        }
        try {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        } finally {
          currentConcurrent--;
        }
      },
    );

    expect(maxConcurrent, 1);
  });

  test('queue stops scheduling when cancelled', () async {
    final token = SpeedTestCancelToken();
    var startedCount = 0;

    await runSpeedTestQueue<int>(
      items: List<int>.generate(50, (i) => i),
      token: token,
      isCancelled: () => token.isCancelled,
      concurrency: 3,
      task: (item, token) async {
        startedCount++;
        if (startedCount == 6) token.cancel();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      },
    );

    expect(startedCount, lessThan(50));
  });
}
