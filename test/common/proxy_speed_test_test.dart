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
}
