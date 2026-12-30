import 'package:bett_box/common/proxy_speed_test.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('queue never exceeds fixed concurrency and runs all items', () async {
    final started = <int>[];
    var maxConcurrent = 0;
    var currentConcurrent = 0;

    await runSpeedTestQueue<int>(
      items: List<int>.generate(20, (i) => i),
      isCancelled: () => false,
      concurrency: 3,
      task: (item) async {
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
      isCancelled: () => false,
      concurrency: 1,
      task: (item) async {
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
    var cancelled = false;
    var startedCount = 0;

    await runSpeedTestQueue<int>(
      items: List<int>.generate(50, (i) => i),
      isCancelled: () => cancelled,
      concurrency: 3,
      task: (item) async {
        startedCount++;
        if (startedCount == 6) cancelled = true;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      },
    );

    expect(startedCount, lessThan(50));
  });
}
