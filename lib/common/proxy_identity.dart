import 'package:bett_box/models/models.dart';
import 'package:flutter/foundation.dart';

class ProxyIdentityRegistry extends ChangeNotifier {
  final Map<String, String> _idByName = {};
  final Map<String, List<String>> _namesById = {};

  String? idOf(String name) => _idByName[name];

  bool isId(String value) => _namesById.containsKey(value);

  List<String> namesOf(String id) => _namesById[id] ?? const [];

  Iterable<String> get names => _idByName.keys;

  void updateGroups(Iterable<Group> groups) {
    final next = <String, String>{};
    for (final group in groups) {
      for (final proxy in group.all) {
        if (proxy.id.isNotEmpty) {
          next[proxy.name] = proxy.id;
        }
      }
    }
    if (mapEquals(next, _idByName)) return;
    _idByName
      ..clear()
      ..addAll(next);
    _namesById.clear();
    for (final entry in next.entries) {
      (_namesById[entry.value] ??= []).add(entry.key);
    }
    notifyListeners();
  }

  void clear() {
    if (_idByName.isEmpty && _namesById.isEmpty) return;
    _idByName.clear();
    _namesById.clear();
    notifyListeners();
  }
}

final proxyIdentityRegistry = ProxyIdentityRegistry();
