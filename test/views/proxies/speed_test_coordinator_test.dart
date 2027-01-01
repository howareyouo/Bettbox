import 'dart:async';
import 'dart:convert';

import 'package:bett_box/common/proxy_identity.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/views/proxies/common.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'persists completed speeds and restores them after restart/cancel',
    () async {
      addTearDown(proxyIdentityRegistry.clear);
      proxyIdentityRegistry.updateGroups([
        const Group(
          type: GroupType.Selector,
          name: 'G',
          all: [
            Proxy(name: 'node-a', type: 'Vless', id: 'id-a'),
            Proxy(name: 'node-b', type: 'Vless', id: 'id-b'),
          ],
        ),
      ]);
      final store = <String, String>{};
      Future<String> readStore(String key) async => store[key] ?? '';
      Future<void> writeStore(String key, Map<String, double> data) async {
        store[key] = json.encode(data);
      }

      final first = SpeedTestCoordinator(
        readStore: readStore,
        writeStore: writeStore,
        isCoreReady: () async => true,
        cancelDownloadSpeedTest: () async {},
      );
      await first.ensureLoaded();
      first.setSpeed('node-a', null, running: true);
      first.setSpeed('node-a', 5 * 1024 * 1024);
      first.setSpeed('node-b', null, running: true);
      first.setSpeed('node-b', null, failed: true);
      await Future<void>.delayed(Duration.zero);

      first.cancel();
      expect(first.entryOf('node-a')?.speed, closeTo(5 * 1024 * 1024, 1));
      expect(first.entryOf('node-b'), isNull);

      final second = SpeedTestCoordinator(
        readStore: readStore,
        writeStore: writeStore,
        isCoreReady: () async => true,
      cancelDownloadSpeedTest: () async {},
      );
      await second.ensureLoaded();
      expect(second.entryOf('node-a')?.speed, closeTo(5 * 1024 * 1024, 1));
      expect(second.entryOf('node-a')?.failed, isFalse);
      expect(second.entryOf('node-a')?.running, isFalse);

      store['proxy_speed_results'] = '{"corrupt":';
      final third = SpeedTestCoordinator(
        readStore: readStore,
        writeStore: writeStore,
        isCoreReady: () async => true,
      cancelDownloadSpeedTest: () async {},
      );
      await third.ensureLoaded();
      expect(third.entryOf('node-a'), isNull);
    },
  );

  SpeedTestCoordinator memoryCoordinator() => SpeedTestCoordinator(
    readStore: (_) async => '',
    writeStore: (_, _) async {},
    isCoreReady: () async => true,
    cancelDownloadSpeedTest: () async {},
  );

  test('tracks completed speed test count and resets on cancel', () {
    final coordinator = memoryCoordinator();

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

  test('updateProgress keeps entry running without bumping completedCount', () {
    final coordinator = memoryCoordinator();
    coordinator.setSpeed('a', null, running: true);

    coordinator.updateProgress('a', 512 * 1024);
    var entry = coordinator.entryOf('a')!;
    expect(entry.speed, closeTo(512 * 1024, 1));
    expect(entry.running, isTrue);
    expect(entry.failed, isFalse);
    expect(coordinator.completedCount, 0);

    coordinator.updateProgress('a', 1024 * 1024);
    entry = coordinator.entryOf('a')!;
    expect(entry.speed, closeTo(1024 * 1024, 1));
    expect(entry.running, isTrue);
    expect(coordinator.completedCount, 0);

    coordinator.setSpeed('a', 1200 * 1024);
    entry = coordinator.entryOf('a')!;
    expect(entry.running, isFalse);
    expect(entry.speed, closeTo(1200 * 1024, 1));
    expect(coordinator.completedCount, 1);

    coordinator.cancel();
  });

  test(
    'persists speeds by proxy identity across rename and ignores legacy names',
    () async {
      addTearDown(proxyIdentityRegistry.clear);
      const oldGroup = Group(
        type: GroupType.Selector,
        name: 'G',
        all: [Proxy(name: 'Old Name', type: 'Vless', id: 'node-id-a')],
      );
      const renamedGroup = Group(
        type: GroupType.Selector,
        name: 'G',
        all: [Proxy(name: 'New Name', type: 'Vless', id: 'node-id-a')],
      );
      const legacyGroup = Group(
        type: GroupType.Selector,
        name: 'G',
        all: [
          Proxy(name: 'Old Name', type: 'Vless', id: 'node-id-a'),
          Proxy(name: 'Legacy Name', type: 'Vless', id: 'node-id-b'),
        ],
      );
      final store = <String, String>{
        'proxy_speed_results': json.encode({
          'Legacy Name': 2048.0,
          'stale': 64.0,
        }),
      };
      final coordinator = SpeedTestCoordinator(
        readStore: (key) async => store[key] ?? '',
        writeStore: (key, data) async => store[key] = json.encode(data),
        isCoreReady: () async => true,
      cancelDownloadSpeedTest: () async {},
      );
      await coordinator.ensureLoaded();

      proxyIdentityRegistry.updateGroups([legacyGroup]);
      expect(coordinator.entryOf('Legacy Name'), isNull);
      expect(coordinator.entryOf('Old Name'), isNull);
      await Future<void>.delayed(Duration.zero);
      Map<String, dynamic> stored() => Map<String, dynamic>.from(
        json.decode(store['proxy_speed_results']!) as Map,
      );
      expect(stored().containsKey('node-id-b'), isFalse);

      proxyIdentityRegistry.updateGroups([oldGroup]);
      coordinator.setSpeed('Old Name', 1024);
      await Future<void>.delayed(Duration.zero);
      expect(stored()['node-id-a'], 1024);
      expect(stored().containsKey('node-id-b'), isFalse);

      proxyIdentityRegistry.updateGroups([renamedGroup]);
      expect(coordinator.entryOf('New Name')?.speed, 1024);

      final restarted = SpeedTestCoordinator(
        readStore: (key) async => store[key] ?? '',
        writeStore: (key, data) async => store[key] = json.encode(data),
        isCoreReady: () async => true,
      cancelDownloadSpeedTest: () async {},
      );
      await restarted.ensureLoaded();
      expect(restarted.entryOf('New Name')?.speed, 1024);
    },
  );

  test(
    'retries restore until core store is ready and merges before write',
    () async {
      addTearDown(proxyIdentityRegistry.clear);
      proxyIdentityRegistry.updateGroups([
        const Group(
          type: GroupType.Selector,
          name: 'G',
          all: [
            Proxy(name: 'node-old', type: 'Vless', id: 'node-id-old'),
            Proxy(name: 'node-new', type: 'Vless', id: 'node-id-new'),
          ],
        ),
      ]);
      var coreReady = false;
      final persisted = <String, double>{'node-id-old': 3 * 1024 * 1024.0};
      final coordinator = SpeedTestCoordinator(
        isCoreReady: () async => coreReady,
        cancelDownloadSpeedTest: () async {},
        readStore: (_) async => json.encode(persisted),
        writeStore: (_, data) async {
          persisted
            ..clear()
            ..addAll(data);
        },
      );

      unawaited(coordinator.ensureLoaded());
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(coordinator.entryOf('node-old'), isNull);

      coreReady = true;
      await coordinator.ensureLoaded();
      expect(coordinator.entryOf('node-old')?.speed, 3 * 1024 * 1024);

      final secondCoordinator = SpeedTestCoordinator(
        isCoreReady: () async => true,
        cancelDownloadSpeedTest: () async {},
        readStore: (_) async =>
            json.encode({'node-id-old': 3 * 1024 * 1024.0}),
        writeStore: (_, data) async {
          persisted
            ..clear()
            ..addAll(data);
        },
      );
      secondCoordinator.setSpeed('node-new', 6 * 1024 * 1024);
      await secondCoordinator.ensureLoaded();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(
        persisted.keys,
        containsAll(['node-id-old', 'node-id-new']),
      );
    },
  );
}
