import 'package:bett_box/views/proxies/common.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tracks completed speed test count and resets on cancel', () {
    final coordinator = SpeedTestCoordinator();

    coordinator.setSpeed('a', null, running: true);
    coordinator.setSpeed('b', null, running: true);
    expect(coordinator.completedCount, 0);

    coordinator.setSpeed('a', 1024);
    expect(coordinator.completedCount, 1);

    coordinator.setSpeed('a', 2048);
    expect(coordinator.completedCount, 1);

    coordinator.setSpeed('b', null, failed: true);
    expect(coordinator.completedCount, 2);

    coordinator.cancel();
    expect(coordinator.completedCount, 0);
    expect(coordinator.totalCount, 0);
    expect(coordinator.progress, isNull);
  });
}
