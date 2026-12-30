const defaultProxySpeedTestUrl = 'https://cachefly.cachefly.net/50mb.test';
const defaultProxySpeedTestDurationSeconds = 10;
const defaultProxySpeedTestMaxSizeMB = 50;
const defaultProxySpeedTestMaxBytes =
    defaultProxySpeedTestMaxSizeMB * 1024 * 1024;
const proxySpeedDefaultConcurrency = 3;
const defaultProxySpeedTestStreams = 1;
const maxProxySpeedTestStreams = 8;

Future<void> runSpeedTestQueue<T>({
  required List<T> items,
  required bool Function() isCancelled,
  required Future<void> Function(T item) task,
  int concurrency = proxySpeedDefaultConcurrency,
}) async {
  if (items.isEmpty || isCancelled()) return;
  final queue = List<T>.of(items);
  final workerCount = concurrency.clamp(1, queue.length);

  Future<void> worker() async {
    while (queue.isNotEmpty && !isCancelled()) {
      final index = queue.indexWhere((_) => true);
      if (index < 0) return;
      final item = queue.removeAt(index);
      try {
        await task(item);
      } catch (_) {}
    }
  }

  await Future.wait(List.generate(workerCount, (_) => worker()));
}
