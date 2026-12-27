import 'dart:async';
import 'dart:convert';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/common/common.dart';
import 'package:bett_box/common/proxy_identity.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/state.dart';

import 'package:flutter/foundation.dart' show ChangeNotifier, immutable;
import 'package:flutter/painting.dart' show TextSpan;

class DelayTestCoordinator extends ChangeNotifier {
  String? _testingGroupName;
  int _epoch = 0;

  String? get testingGroupName => _testingGroupName;

  int get epoch => _epoch;

  bool get isTesting => _testingGroupName != null;

  bool isTestingGroup(String groupName) => _testingGroupName == groupName;

  Future<bool> run(String groupName, Future<void> Function() action) async {
    if (isTesting) {
      return false;
    }

    final epoch = _epoch;
    _testingGroupName = groupName;
    notifyListeners();
    try {
      await action();
      return true;
    } finally {
      if (epoch == _epoch) {
        _testingGroupName = null;
        notifyListeners();
      }
    }
  }

  void cancel() {
    _epoch++;
    if (_testingGroupName == null) return;
    _testingGroupName = null;
    notifyListeners();
  }
}

final delayTestCoordinator = DelayTestCoordinator();

typedef ProxySpeedEntry = ({double? speed, bool running, bool failed});

double? validProxySpeed(ProxySpeedEntry? entry) {
  if (entry == null || entry.running || entry.failed) return null;
  final speed = entry.speed;
  return speed != null && speed > 0 ? speed : null;
}

class SpeedTestCoordinator extends ChangeNotifier {
  SpeedTestCoordinator({
    Future<String> Function(String key)? readStore,
    Future<void> Function(String key, Map<String, double> data)? writeStore,
    Future<bool> Function()? isCoreReady,
  }) : _readStore =
           readStore ?? ((key) => clashCore.storeGet(StoreSpace.toolbox, key)),
       _writeStore =
           writeStore ??
           ((key, data) async {
             await clashCore.storeSet(StoreSpace.toolbox, key, data);
           }),
       _isCoreReady =
           isCoreReady ??
           (() async {
             try {
               return await Future<bool>.value(clashCore.isInit)
                   .timeout(const Duration(seconds: 2));
             } catch (_) {
               return false;
             }
           }) {
    proxyIdentityRegistry.addListener(_onIdentityRegistryChanged);
  }

  static const concurrency = proxySpeedFastConcurrency;
  static const _storageKey = 'proxy_speed_results';
  static const _maxPersisted = 1024;

  final Future<String> Function(String key) _readStore;
  final Future<void> Function(String key, Map<String, double> data) _writeStore;
  final Future<bool> Function() _isCoreReady;

  String? _testingGroupName;
  int _epoch = 0;
  int _completedCount = 0;
  int _totalCount = 0;
  final Map<String, ProxySpeedEntry> _entries = {};
  final Map<String, ProxySpeedEntry> _singleSortFrozen = {};
  final Map<String, double> _persisted = {};
  Future<void> _writeChain = Future.value();
  Future<void>? _restoring;
  bool _restored = false;
  SpeedTestCancelToken? _cancelToken;
  final Set<SpeedTestCancelToken> _singleTokens = {};
  bool _proxyHeld = false;

  String? get testingGroupName => _testingGroupName;

  bool get isTesting => _testingGroupName != null;

  bool isTestingGroup(String groupName) => _testingGroupName == groupName;

  bool get hasSingleSortFrozen => _singleSortFrozen.isNotEmpty;

  int get epoch => _epoch;

  int get completedCount => _completedCount;

  int get totalCount => _totalCount;

  double? get progress =>
      _totalCount > 0 ? _completedCount / _totalCount : null;

  ProxySpeedEntry? entryOf(String proxyName) {
    final entry = _entries[proxyName];
    if (entry != null) return entry;
    final speed = _persistedSpeedOf(proxyName);
    if (speed == null) return null;
    return (speed: speed, running: false, failed: false);
  }

  ProxySpeedEntry? sortEntryOf(String proxyName) =>
      _singleSortFrozen[proxyName] ?? entryOf(proxyName);

  Iterable<String> get snapshotNames {
    final names = <String>{..._entries.keys};
    for (final name in proxyIdentityRegistry.names) {
      if (_persistedSpeedOf(name) != null) {
        names.add(name);
      }
    }
    for (final key in _persisted.keys) {
      if (!proxyIdentityRegistry.isId(key)) {
        names.add(key);
      }
    }
    return names.toList();
  }

  double? _persistedSpeedOf(String proxyName) {
    final id = proxyIdentityRegistry.idOf(proxyName);
    if (id != null) {
      final speed = _persisted[id];
      if (speed != null) return speed;
    }
    return _persisted[proxyName];
  }

  Future<void> ensureLoaded() {
    if (_restored) return Future.value();
    return _restoring ??= _restorePersisted().whenComplete(() {
      _restoring = null;
    });
  }

  Future<void> _restorePersisted() async {
    for (var attempt = 0; attempt < 30; attempt++) {
      try {
        if (await _isCoreReady()) {
          final raw = await _readStore(_storageKey);
          if (!await _isCoreReady()) continue;
          final decoded = raw.isEmpty ? null : json.decode(raw);
          if (decoded != null && decoded is! Map) {
            _restored = true;
            return;
          }
          if (decoded is Map) {
            for (final entry in decoded.entries) {
              final key = entry.key;
              final value = entry.value;
              if (key is! String || value is! num || value <= 0) continue;
              _persisted.putIfAbsent(key, () => value.toDouble());
            }
            _restored = true;
            if (_migrateLegacyKeys()) {
              _schedulePersist();
            }
            notifyListeners();
            return;
          }
          _restored = true;
          return;
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  void _onIdentityRegistryChanged() {
    if (!_restored) return;
    if (_migrateLegacyKeys()) {
      _schedulePersist();
    }
    notifyListeners();
  }

  bool _migrateLegacyKeys() {
    var changed = false;
    for (final name in proxyIdentityRegistry.names) {
      final id = proxyIdentityRegistry.idOf(name);
      if (id == null) continue;
      final legacy = _persisted[name];
      if (legacy == null) continue;
      _persisted.remove(name);
      _persisted[id] = _persisted[id] ?? legacy;
      changed = true;
    }
    return changed;
  }

  void _schedulePersist() {
    _writeChain = _writeChain.then((_) async {
      try {
        await ensureLoaded();
        if (!_restored) return;
        final snapshot = Map<String, double>.of(_persisted);
        await _writeStore(_storageKey, snapshot);
      } catch (_) {}
    });
  }

  void _recordPersisted(String name, double speed) {
    final key = proxyIdentityRegistry.idOf(name) ?? name;
    _persisted.remove(key);
    _persisted[key] = speed;
    while (_persisted.length > _maxPersisted) {
      _persisted.remove(_persisted.keys.first);
    }
    _schedulePersist();
  }

  Future<bool> run(
    String groupName,
    List<String> proxyNames,
    Future<void> Function(SpeedTestCancelToken token, int epoch, int port)
    action,
  ) async {
    if (isTesting) {
      return false;
    }
    await ensureLoaded();
    if (isTesting) {
      return false;
    }
    final epoch = ++_epoch;
    _testingGroupName = groupName;
    _completedCount = 0;
    _totalCount = proxyNames.length;
    final token = SpeedTestCancelToken();
    for (final single in _singleTokens) {
      single.cancel();
    }
    _singleTokens.clear();
    _cancelToken = token;
    for (final name in proxyNames) {
      _entries[name] = (speed: null, running: true, failed: false);
    }
    _clearSingleSortFrozen();
    notifyListeners();
    try {
      _proxyHeld = true;
      final port = await clashCore.startToolProxy();
      if (token.isCancelled || epoch != _epoch) {
        return true;
      }
      if (port <= 0) {
        _markAllFailed(proxyNames);
        return false;
      }
      await action(token, epoch, port);
      return true;
    } finally {
      if (epoch == _epoch) {
        _testingGroupName = null;
        _totalCount = 0;
        _cancelToken = null;
        for (final name in proxyNames) {
          final entry = _entries[name];
          if (entry != null && entry.running) {
            _entries[name] = (
              speed: entry.speed,
              running: false,
              failed: entry.failed || entry.speed == null,
            );
          }
        }
        notifyListeners();
      }
      if (_proxyHeld) {
        _proxyHeld = false;
        unawaited(clashCore.stopToolProxy());
      }
    }
  }

  void updateProgress(String name, double speed) {
    if (!_entries.containsKey(name)) return;
    _entries[name] = (speed: speed, running: true, failed: false);
    notifyListeners();
  }

  void setSpeed(
    String name,
    double? speed, {
    bool running = false,
    bool failed = false,
  }) {
    final previous = _entries[name];
    _entries[name] = (speed: speed, running: running, failed: failed);
    if (previous?.running == true && !running) {
      _completedCount++;
    }
    if (!running && !failed && speed != null && speed > 0) {
      _recordPersisted(name, speed);
      final id = proxyIdentityRegistry.idOf(name);
      if (id != null) {
        for (final alias in proxyIdentityRegistry.namesOf(id)) {
          if (alias == name) continue;
          final entry = _entries[alias];
          if (entry != null && !entry.running) {
            _entries[alias] = (speed: speed, running: false, failed: false);
          }
        }
      }
    }
    notifyListeners();
  }

  void clearEntry(String name) {
    if (_entries.remove(name) != null) notifyListeners();
  }

  void _markAllFailed(List<String> names) {
    for (final name in names) {
      setSpeed(name, null, failed: true);
    }
  }

  void _clearSingleSortFrozen([String? name]) {
    if (name != null) {
      if (_singleSortFrozen.remove(name) != null) notifyListeners();
      return;
    }
    if (_singleSortFrozen.isNotEmpty) {
      _singleSortFrozen.clear();
      notifyListeners();
    }
  }

  Future<bool> runSingle(
    String name,
    Future<void> Function(SpeedTestCancelToken token, int port) action,
  ) async {
    if (isTesting || _entries[name]?.running == true) {
      return false;
    }
    await ensureLoaded();
    if (isTesting || _entries[name]?.running == true) {
      return false;
    }
    final token = SpeedTestCancelToken();
    final previous = entryOf(name);
    _singleSortFrozen[name] = previous == null
        ? (speed: null, running: false, failed: true)
        : (speed: previous.speed, running: false, failed: previous.failed);
    _singleTokens.add(token);
    setSpeed(name, null, running: true);
    var startedPort = false;
    try {
      final port = await clashCore.startToolProxy();
      startedPort = true;
      if (token.isCancelled || _entries[name]?.running != true) return false;
      if (port <= 0) {
        _clearSingleSortFrozen(name);
        setSpeed(name, null, failed: true);
        return false;
      }
      await action(token, port);
      return true;
    } finally {
      _singleTokens.remove(token);
      _clearSingleSortFrozen(name);
      if (startedPort) unawaited(clashCore.stopToolProxy());
      final entry = _entries[name];
      if (entry != null && entry.running) {
        _entries[name] = (
          speed: entry.speed,
          running: false,
          failed: entry.failed || entry.speed == null,
        );
        notifyListeners();
      }
    }
  }

  void cancel() {
    _epoch++;
    for (final token in _singleTokens) {
      token.cancel();
    }
    _singleTokens.clear();
    _singleSortFrozen.clear();
    final hadState = _testingGroupName != null || _entries.isNotEmpty;
    _cancelToken?.cancel();
    _cancelToken = null;
    _testingGroupName = null;
    _completedCount = 0;
    _totalCount = 0;
    _entries.clear();
    if (hadState) notifyListeners();
  }
}

final speedTestCoordinator = SpeedTestCoordinator();

@immutable
class DelayTestTarget {
  final String name;
  final String url;

  const DelayTestTarget({required this.name, required this.url});

  @override
  bool operator ==(Object other) {
    return other is DelayTestTarget && other.name == name && other.url == url;
  }

  @override
  int get hashCode => Object.hash(name, url);
}

class DelayTestRequestPool {
  final Map<DelayTestTarget, Future<Delay>> _pendingRequests = {};

  int get pendingCount => _pendingRequests.length;

  Future<Delay>? pendingRequest(DelayTestTarget target) =>
      _pendingRequests[target];

  Future<Delay> run(DelayTestTarget target, Future<Delay> Function() action) {
    final pendingRequest = _pendingRequests[target];
    if (pendingRequest != null) {
      return pendingRequest;
    }

    final request = action();
    _pendingRequests[target] = request;
    return request.whenComplete(() {
      if (identical(_pendingRequests[target], request)) {
        _pendingRequests.remove(target);
      }
    });
  }

  void clear() => _pendingRequests.clear();
}

final _delayTestRequestPool = DelayTestRequestPool();

void cancelDelayTests() {
  delayTestCoordinator.cancel();
  speedTestCoordinator.cancel();
  _delayTestRequestPool.clear();
}

double get listHeaderHeight {
  final measure = globalState.measure;
  return 20 + measure.titleMediumHeight + 4 + measure.bodyMediumHeight;
}

double getItemHeight(ProxyCardType proxyCardType) {
  final measure = globalState.measure;
  final baseHeight =
      16 + measure.bodyMediumHeight * 2 + measure.bodySmallHeight + 8 + 4;
  return switch (proxyCardType) {
    ProxyCardType.expand =>
      baseHeight - measure.bodySmallHeight + measure.labelSmallHeight * 2 + 4,
    ProxyCardType.shrink => baseHeight,
    ProxyCardType.min => baseHeight - measure.bodyMediumHeight,
  };
}

Future<void> proxyDelayTest(Proxy proxy, [String? testUrl]) async {
  if (isNonTestableProxy(proxy)) return;
  final appController = globalState.appController;
  final state = appController.getProxyCardState(proxy.name);
  final url = appController.getRealTestUrl(
    state.testUrl.getSafeValue(testUrl ?? ''),
  );
  if (state.proxyName.isEmpty) {
    return;
  }
  await _testProxyDelay(DelayTestTarget(name: state.proxyName, url: url));
  appController.addSortNum();
}

Future<Delay> _testProxyDelay(DelayTestTarget target) {
  final epoch = delayTestCoordinator.epoch;
  return _delayTestRequestPool.run(target, () async {
    final appController = globalState.appController;
    appController.setDelay(Delay(url: target.url, name: target.name, value: 0));
    final delay = await clashCore.getDelay(target.url, target.name);
    if (epoch == delayTestCoordinator.epoch) {
      appController.setDelay(delay);
    }
    return delay;
  });
}

class _DelayProgressListener with AppMessageListener {
  final Future<void> Function() onDelayUpdated;

  _DelayProgressListener(this.onDelayUpdated);

  @override
  void onDelays(List<Delay> delays) {
    unawaited(onDelayUpdated());
  }
}

Future<void> _testProxyDelays(
  Iterable<DelayTestTarget> targets, {
  Future<void> Function()? onDelayUpdated,
}) async {
  final appController = globalState.appController;
  final epoch = delayTestCoordinator.epoch;
  final pending = <Future<Delay>>[];
  final batch = <DelayTestTarget>[];
  for (final target in targets) {
    final request = _delayTestRequestPool.pendingRequest(target);
    if (request != null) {
      pending.add(request);
    } else {
      batch.add(target);
    }
  }
  final listener = batch.isNotEmpty && onDelayUpdated != null
      ? _DelayProgressListener(onDelayUpdated)
      : null;
  if (listener != null) clashMessage.addListener(listener);
  try {
    if (batch.isNotEmpty) {
      for (final target in batch) {
        appController.setDelay(
          Delay(url: target.url, name: target.name, value: 0),
        );
      }
      final results = clashCore
          .getDelays([
            for (final target in batch) (name: target.name, url: target.url),
          ], concurrency: globalState.config.proxiesStyle.concurrencyLimit)
          .then(
            (delays) => {
              for (final delay in delays)
                DelayTestTarget(name: delay.name, url: delay.url): delay,
            },
            onError: (Object e) {
              commonPrint.warn('Batch delay test failed: $e');
              return <DelayTestTarget, Delay>{};
            },
          );
      for (final target in batch) {
        pending.add(
          _delayTestRequestPool.run(target, () async {
            final delay =
                (await results)[target] ??
                Delay(name: target.name, url: target.url, value: -1);
            if (epoch == delayTestCoordinator.epoch) {
              appController.setDelay(delay);
            }
            return delay;
          }),
        );
      }
    }
    await Future.wait(pending);
  } finally {
    if (listener != null) clashMessage.removeListener(listener);
  }
  await onDelayUpdated?.call();
}

bool _isNonTestableProxyName(String proxyName) {
  final name = proxyName.toUpperCase();
  return name == 'REJECT' || name == 'REJECT-DROP' || name == 'PASS';
}

bool _isNonTestableProxyType(String proxyType) {
  return proxyType.toUpperCase() == 'REMATCH';
}

bool isNonTestableProxy(Proxy proxy) {
  return _isNonTestableProxyName(proxy.name) ||
      _isNonTestableProxyType(proxy.type);
}

const _nestedTestDelay = Duration(seconds: 1);

Future<void> delayTest(
  List<Proxy> proxies, {
  String? testUrl,
  String? groupName,
  Future<void> Function()? onDelayUpdated,
}) async {
  Future<void> runTest() async {
    final appController = globalState.appController;
    final epoch = delayTestCoordinator.epoch;
    final currentGroups = appController.getCurrentGroups();
    final group = currentGroups.getGroup(groupName ?? '');
    final testProxies = group?.all ?? proxies;
    final testNested = group != null && group.type != GroupType.Selector;
    final targets = <DelayTestTarget>{};
    final nestedTargets = <DelayTestTarget>{};
    for (final proxy in testProxies) {
      if (isNonTestableProxy(proxy)) {
        continue;
      }
      final state = appController.getProxyCardState(proxy.name);
      final url = appController.getRealTestUrl(
        state.testUrl.getSafeValue(testUrl ?? ''),
      );
      final name = state.proxyName;
      if (name.isEmpty ||
          _isNonTestableProxyName(name) ||
          (currentGroups.getGroup(name) == null &&
              currentGroups.getRematchProxy(name) != null)) {
        continue;
      }
      targets.add(DelayTestTarget(name: name, url: url));
      if (testNested && name != proxy.name) {
        nestedTargets.add(
          DelayTestTarget(
            name: proxy.name,
            url: appController.getRealTestUrl(testUrl),
          ),
        );
      }
    }
    await _testProxyDelays(targets, onDelayUpdated: onDelayUpdated);
    appController.addSortNum();
    if (nestedTargets.isEmpty) return;
    await Future<void>.delayed(_nestedTestDelay);
    if (epoch != delayTestCoordinator.epoch) return;
    await _testProxyDelays(nestedTargets, onDelayUpdated: onDelayUpdated);
  }

  if (groupName == null || groupName.isEmpty) {
    await runTest();
    return;
  }
  await delayTestCoordinator.run(groupName, runTest);
}

bool _isNonTestableProxyCard(Proxy proxy, List<Group> currentGroups) {
  if (isNonTestableProxy(proxy)) return true;
  final appController = globalState.appController;
  final state = appController.getProxyCardState(proxy.name);
  final name = state.proxyName;
  return name.isEmpty ||
      _isNonTestableProxyName(name) ||
      (currentGroups.getGroup(name) == null &&
          currentGroups.getRematchProxy(name) != null);
}

String? _resolvedSpeedTestProxyName(Proxy proxy) {
  final state = globalState.appController.getProxyCardState(proxy.name);
  final name = state.proxyName;
  if (name.isEmpty || _isNonTestableProxyName(name)) return null;
  return name;
}

String _proxySpeedTestUrl(ProxiesStyle style) {
  final url = style.proxySpeedTestUrl.trim();
  return url.isEmpty ? defaultProxySpeedTestUrl : url;
}

Duration _proxySpeedTestDuration(ProxiesStyle style) {
  return Duration(seconds: style.proxySpeedTestDuration.clamp(1, 600));
}

int _proxySpeedTestMaxBytes(ProxiesStyle style) {
  return style.proxySpeedTestMaxSize.clamp(1, 4096) * 1024 * 1024;
}

Future<void> _measureAndRecordProxySpeed({
  required String name,
  required SpeedTestCancelToken token,
  required int port,
  required ProxiesStyle style,
  required bool Function() isCancelled,
  bool slowLane = false,
  void Function()? onSlow,
}) async {
  try {
    final speed = await measureDownloadSpeed(
      url: _proxySpeedTestUrl(style),
      proxy: clashCore.toolProxyRoute(name, port),
      timeout: _proxySpeedTestDuration(style),
      maxBytes: _proxySpeedTestMaxBytes(style),
      cancelToken: token,
      slowCheckAfter: slowLane
          ? Duration(seconds: style.proxySpeedTestSlowCheck.clamp(1, 60))
          : Duration.zero,
      slowThresholdBytesPerSecond:
          style.proxySpeedTestSlowThreshold.clamp(1, 1000) * 1024.0 * 1024,
      onSlow: slowLane ? onSlow : null,
      onProgress: (liveSpeed) {
        if (!isCancelled()) {
          speedTestCoordinator.updateProgress(name, liveSpeed);
        }
      },
    );
    if (!isCancelled()) speedTestCoordinator.setSpeed(name, speed);
  } catch (_) {
    if (!isCancelled()) {
      speedTestCoordinator.setSpeed(name, null, failed: true);
    }
  }
}

Future<void> proxySpeedTest(Proxy proxy) async {
  if (speedTestCoordinator.isTesting) return;
  if (isNonTestableProxy(proxy)) return;
  final name = _resolvedSpeedTestProxyName(proxy);
  if (name == null) return;
  final style = globalState.config.proxiesStyle;
  await speedTestCoordinator.runSingle(name, (token, port) async {
    await _measureAndRecordProxySpeed(
      name: name,
      token: token,
      port: port,
      style: style,
      isCancelled: () => token.isCancelled,
    );
  });
}

Future<void> speedTest(
  List<Proxy> proxies, {
  String? groupName,
  bool confirmMobileData = true,
}) async {
  if (speedTestCoordinator.isTesting) return;
  if (confirmMobileData && await utils.isCellularNetwork()) {
    final confirmed = await globalState.showMessage(
      message: TextSpan(text: appLocalizations.speedTestMobileDataTip),
      confirmText: appLocalizations.speedTestStart,
    );
    if (confirmed != true) return;
  }
  final currentGroups = globalState.appController.getCurrentGroups();
  final testProxies = (groupName != null && groupName.isNotEmpty)
      ? currentGroups.getGroup(groupName)?.all ?? proxies
      : proxies;
  final names = <String>{};
  for (final proxy in testProxies) {
    if (_isNonTestableProxyCard(proxy, currentGroups)) continue;
    final name = _resolvedSpeedTestProxyName(proxy);
    if (name != null) names.add(name);
  }
  final resolved = names.toList();
  if (resolved.isEmpty) return;
  await _runSpeedTestBatch(
    groupName != null && groupName.isNotEmpty
        ? groupName
        : '__proxy_speed_single__',
    resolved,
  );
}

Future<void> _runSpeedTestBatch(String groupName, List<String> names) async {
  await speedTestCoordinator.run(groupName, names, (token, epoch, port) async {
    final style = globalState.config.proxiesStyle;
    bool isCancelled() =>
        token.isCancelled || epoch != speedTestCoordinator.epoch;
    await runSpeedTestQueue<String>(
      items: names,
      token: token,
      isCancelled: isCancelled,
      fastConcurrency: style.proxySpeedTestFastLane.clamp(1, 32),
      slowConcurrency: style.proxySpeedTestSlowLane.clamp(1, 64),
      task: (name, _, onSlow) => _measureAndRecordProxySpeed(
        name: name,
        token: token,
        port: port,
        style: style,
        isCancelled: isCancelled,
        slowLane: true,
        onSlow: onSlow,
      ),
    );
  });
}

double getScrollToSelectedOffset({
  required String groupName,
  required List<Proxy> proxies,
}) {
  final appController = globalState.appController;
  final columns = appController.getProxiesColumns();
  final proxyCardType = globalState.config.proxiesStyle.cardType;
  final selectedProxyName = appController.getSelectedProxyName(groupName);
  final findSelectedIndex = proxies.indexWhere(
    (proxy) => proxy.name == selectedProxyName,
  );
  final selectedIndex = findSelectedIndex != -1 ? findSelectedIndex : 0;
  final rows = (selectedIndex / columns).floor();
  return rows * getItemHeight(proxyCardType) + (rows - 1) * 8;
}
