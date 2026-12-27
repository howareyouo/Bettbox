import 'dart:async';
import 'dart:io';

const defaultProxySpeedTestUrl = 'https://cachefly.cachefly.net/50mb.test';
const defaultProxySpeedTestDurationSeconds = 10;
const defaultProxySpeedTestTimeout = Duration(
  seconds: defaultProxySpeedTestDurationSeconds,
);
const defaultProxySpeedTestMaxSizeMB = 50;
const defaultProxySpeedTestMaxBytes =
    defaultProxySpeedTestMaxSizeMB * 1024 * 1024;
const defaultProxySpeedTestSlowCheckAfterSeconds = 3;
const defaultProxySpeedTestSlowThresholdMBps = 1;
const proxySpeedFastConcurrency = 3;
const proxySpeedSlowConcurrency = 8;
const proxySpeedSlowCheckAfter = Duration(
  seconds: defaultProxySpeedTestSlowCheckAfterSeconds,
);
const double proxySpeedSlowThresholdBytesPerSecond =
    defaultProxySpeedTestSlowThresholdMBps * 1024 * 1024;

Future<void> runSpeedTestQueue<T>({
  required List<T> items,
  required SpeedTestCancelToken token,
  required bool Function() isCancelled,
  required Future<void> Function(
    T item,
    SpeedTestCancelToken token,
    void Function() onSlow,
  )
  task,
  int fastConcurrency = proxySpeedFastConcurrency,
  int slowConcurrency = proxySpeedSlowConcurrency,
}) async {
  if (items.isEmpty || isCancelled() || token.isCancelled) return;
  final queue = List<T>.of(items);
  var activeFast = 0;
  var activeSlow = 0;
  final running = <Future<void>>{};

  void Function() schedule = () {};

  Future<void> runOne(T item) async {
    var inFastLane = true;
    activeFast++;
    void onSlow() {
      if (!inFastLane) return;
      inFastLane = false;
      activeFast--;
      activeSlow++;
      schedule();
    }

    try {
      if (!isCancelled() && !token.isCancelled) {
        await task(item, token, onSlow);
      }
    } catch (_) {
    } finally {
      if (inFastLane) {
        activeFast--;
      } else {
        activeSlow--;
      }
      schedule();
    }
  }

  schedule = () {
    if (isCancelled() || token.isCancelled) return;
    while (queue.isNotEmpty &&
        activeFast < fastConcurrency &&
        activeSlow < slowConcurrency) {
      final item = queue.removeAt(0);
      late final Future<void> f;
      f = runOne(item).whenComplete(() => running.remove(f));
      running.add(f);
    }
  };

  schedule();
  while (running.isNotEmpty) {
    await Future.any(List<Future<void>>.of(running));
  }
}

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

double averageSpeedWithoutStartup(
  List<(int, int)> allSamples, {
  required int totalMs,
  required int totalBytes,
  int startupMs = 2000,
  int minMeasureMs = 1500,
}) {
  if (totalMs <= 0 || totalBytes <= 0) return 0;
  final proportional = (totalMs * 0.25).round();
  var startMs = proportional < startupMs ? proportional : startupMs;
  final maxWarmupMs = totalMs - minMeasureMs;
  if (startMs > maxWarmupMs) startMs = maxWarmupMs;
  if (startMs < 0) startMs = 0;
  if (startMs >= totalMs) startMs = 0;

  double bytesAtStart = 0;
  if (startMs > 0 && allSamples.isNotEmpty) {
    if (startMs >= allSamples.last.$1) {
      bytesAtStart = allSamples.last.$2.toDouble();
    } else {
      var prevTime = 0;
      var prevBytes = 0;
      for (final sample in allSamples) {
        if (sample.$1 >= startMs) {
          final span = sample.$1 - prevTime;
          if (span > 0) {
            final ratio = (startMs - prevTime) / span;
            bytesAtStart = prevBytes + (sample.$2 - prevBytes) * ratio;
          } else {
            bytesAtStart = sample.$2.toDouble();
          }
          break;
        }
        prevTime = sample.$1;
        prevBytes = sample.$2;
      }
    }
  }

  if (bytesAtStart > totalBytes) bytesAtStart = totalBytes.toDouble();
  final spanSec = (totalMs - startMs) / 1000;
  final rate = spanSec > 0 ? (totalBytes - bytesAtStart) / spanSec : 0.0;
  if (rate > 0) return rate;
  final totalSec = totalMs / 1000;
  return totalSec > 0 ? totalBytes / totalSec : 0;
}

Future<double> measureDownloadSpeed({
  required String url,
  String? proxy,
  Duration timeout = defaultProxySpeedTestTimeout,
  int maxBytes = defaultProxySpeedTestMaxBytes,
  SpeedTestCancelToken? cancelToken,
  Duration slowCheckAfter = Duration.zero,
  double slowThresholdBytesPerSecond = proxySpeedSlowThresholdBytesPerSecond,
  void Function()? onSlow,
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
  Timer? slowTimer;
  final samples = <(int, int)>[];
  final windowSamples = <(int, int)>[];
  var bytes = 0;
  var finished = false;
  var firstByteUs = -1;

  if (slowCheckAfter > Duration.zero && onSlow != null) {
    slowTimer = Timer(slowCheckAfter, () {
      if (finished || cancelToken?.isCancelled == true) return;
      final elapsedMs = stopwatch.elapsedMilliseconds;
      final averageBps = elapsedMs > 0 ? bytes * 1000.0 / elapsedMs : 0.0;
      if (averageBps < slowThresholdBytesPerSecond) onSlow();
    });
  }

  int transferMs() {
    if (firstByteUs < 0) return 0;
    return stopwatch.elapsedMicroseconds - firstByteUs;
  }

  int nowTransferMs() =>
      (((stopwatch.elapsedMicroseconds - firstByteUs) / 1000).round()).clamp(
        1,
        1 << 31,
      );

  double currentSpeed() {
    final elapsedUs = transferMs();
    if (elapsedUs <= 0) return 0;
    return averageSpeedWithoutStartup(
      List<(int, int)>.of(samples),
      totalMs: (elapsedUs / 1000).ceil().clamp(1, 1 << 31),
      totalBytes: bytes,
    );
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
      if (bytes >= 64 * 1024 && transferMs() >= 300 * 1000) {
        completeWithResult();
      } else if (!completer.isCompleted) {
        completer.completeError(
          TimeoutException('Speed test timed out', timeout),
        );
      }
    });

    progressTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (bytes == 0 || firstByteUs < 0 || cancelToken?.isCancelled == true) {
        return;
      }
      final window = _windowSpeed(
        windowSamples,
        nowTransferMs(),
        bytes,
      );
      if (window > 0) {
        onProgress?.call(window);
      } else {
        final elapsedSec = transferMs() / 1000000;
        if (elapsedSec > 0) onProgress?.call(bytes / elapsedSec);
      }
    });

    subscription = response.listen(
      (chunk) {
        if (finished) return;
        if (firstByteUs < 0) {
          firstByteUs = stopwatch.elapsedMicroseconds;
          samples.add((0, 0));
          windowSamples.add((0, 0));
        }
        bytes += chunk.length;
        final nowMs = nowTransferMs();
        samples.add((nowMs, bytes));
        windowSamples.add((nowMs, bytes));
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
        if (bytes >= 64 * 1024 && transferMs() >= 300 * 1000) {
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
    slowTimer?.cancel();
    cancelToken?._detach(client);
    client.close(force: true);
  }
}
