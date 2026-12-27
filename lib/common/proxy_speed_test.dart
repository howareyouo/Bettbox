import 'dart:async';
import 'dart:io';

const defaultProxySpeedTestUrl = 'https://cachefly.cachefly.net/50mb.test';
const defaultProxySpeedTestTimeout = Duration(seconds: 10);
const defaultProxySpeedTestMaxBytes = 50 * 1024 * 1024;

class SpeedTestCancelToken {
  bool _cancelled = false;
  final Set<HttpClient> _clients = {};

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    for (final client in List<HttpClient>.of(_clients)) {
      client.close(force: true);
    }
    _clients.clear();
  }

  void _attach(HttpClient client) {
    if (_cancelled) {
      client.close(force: true);
    } else {
      _clients.add(client);
    }
  }

  void _detach(HttpClient client) => _clients.remove(client);
}

double _windowSpeed(List<(int, int)> samples, int nowMs, int currentBytes) {
  const windowMs = 1000;
  while (samples.length > 1 && nowMs - samples[1].$1 >= windowMs) {
    samples.removeAt(0);
  }
  if (samples.isEmpty || nowMs - samples.first.$1 < 300) return 0;
  final spanMs = nowMs - samples.first.$1;
  if (spanMs <= 0) return 0;
  final rate = (currentBytes - samples.first.$2) * 1000 / spanMs;
  return rate > 0 ? rate : 0;
}

Future<double> measureDownloadSpeed({
  required String url,
  String? proxy,
  Duration timeout = defaultProxySpeedTestTimeout,
  int maxBytes = defaultProxySpeedTestMaxBytes,
  SpeedTestCancelToken? cancelToken,
  void Function(double bytesPerSecond)? onProgress,
}) async {
  if (cancelToken?.isCancelled == true) {
    throw StateError('Speed test cancelled');
  }
  final client = HttpClient()..connectionTimeout = timeout;
  client.autoUncompress = false;
  client.findProxy = (_) => proxy ?? 'DIRECT';
  cancelToken?._attach(client);
  final stopwatch = Stopwatch()..start();
  Timer? deadlineTimer;
  Timer? progressTimer;
  final samples = <(int, int)>[];
  var bytes = 0;
  var peakSpeed = 0.0;
  var finished = false;

  double currentSpeed() {
    final nowMs = stopwatch.elapsedMilliseconds;
    final window = _windowSpeed(samples, nowMs, bytes);
    if (window > peakSpeed) peakSpeed = window;
    if (peakSpeed > 0) return peakSpeed;
    final elapsedSec = stopwatch.elapsedMicroseconds / 1000000;
    return elapsedSec > 0 ? bytes / elapsedSec : 0;
  }

  try {
    final request = await client.getUrl(Uri.parse(url));
    request.headers.set(HttpHeaders.userAgentHeader, 'Bettbox-SpeedTest');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok &&
        response.statusCode != HttpStatus.partialContent) {
      throw HttpException(
        'Unexpected status ${response.statusCode}',
        uri: Uri.parse(url),
      );
    }

    final completer = Completer<double>();
    void completeWithResult() {
      if (completer.isCompleted) return;
      completer.complete(currentSpeed());
    }

    StreamSubscription<List<int>>? subscription;
    deadlineTimer = Timer(timeout, () {
      client.close(force: true);
      if (cancelToken?.isCancelled == true) {
        if (!completer.isCompleted) {
          completer.completeError(StateError('Speed test cancelled'));
        }
        return;
      }
      if (bytes >= 64 * 1024 && stopwatch.elapsedMilliseconds >= 500) {
        completeWithResult();
      } else if (!completer.isCompleted) {
        completer.completeError(
          TimeoutException('Speed test timed out', timeout),
        );
      }
    });

    progressTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (bytes == 0 || cancelToken?.isCancelled == true) return;
      final window = _windowSpeed(
        samples,
        stopwatch.elapsedMilliseconds,
        bytes,
      );
      if (window > 0) {
        onProgress?.call(window);
      } else {
        final elapsedSec = stopwatch.elapsedMicroseconds / 1000000;
        if (elapsedSec > 0) onProgress?.call(bytes / elapsedSec);
      }
    });

    subscription = response.listen(
      (chunk) {
        if (finished) return;
        bytes += chunk.length;
        samples.add((stopwatch.elapsedMilliseconds, bytes));
        if (bytes >= maxBytes) {
          finished = true;
          client.close(force: true);
          completeWithResult();
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (completer.isCompleted) return;
        if (cancelToken?.isCancelled == true) {
          completer.completeError(error, stackTrace);
          return;
        }
        if (bytes >= 64 * 1024 && stopwatch.elapsedMilliseconds >= 500) {
          completeWithResult();
        } else {
          completer.completeError(error, stackTrace);
        }
      },
      onDone: () {
        if (bytes == 0) {
          if (!completer.isCompleted) {
            completer.completeError(const HttpException('Empty response'));
          }
          return;
        }
        completeWithResult();
      },
      cancelOnError: true,
    );

    try {
      return await completer.future;
    } finally {
      await subscription.cancel();
    }
  } finally {
    finished = true;
    deadlineTimer?.cancel();
    progressTimer?.cancel();
    cancelToken?._detach(client);
    client.close(force: true);
  }
}
