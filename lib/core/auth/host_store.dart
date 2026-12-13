import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/models.dart';

class PairedHost {
  PairedHost({
    required this.base,
    required this.token,
    required this.name,
    required this.role,
    this.deviceId,
    this.version = '',
  });

  final String base;
  final String token;
  final String name;
  final Role role;
  final String? deviceId;
  final String version;

  String get id => base;

  Json toJson() => {
    'base': base,
    'token': token,
    'name': name,
    'role': role.name,
    'device_id': deviceId,
    'version': version,
  };

  factory PairedHost.fromJson(Json j) => PairedHost(
    base: j['base'] as String? ?? '',
    token: j['token'] as String? ?? '',
    name: j['name'] as String? ?? '',
    role: parseRole(j['role']),
    deviceId: j['device_id'] as String?,
    version: j['version'] as String? ?? '',
  );
}

abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureSecretStore implements SecretStore {
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class MemorySecretStore implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Paired hosts and the active one, kept in the platform keystore.
class HostStore {
  HostStore(this._store);

  final SecretStore _store;
  static const _hostsKey = 'hosts.v1';
  static const _activeKey = 'active_host.v1';

  List<PairedHost> hosts = [];
  String? activeId;

  PairedHost? get active {
    for (final h in hosts) {
      if (h.id == activeId) return h;
    }
    return hosts.isEmpty ? null : hosts.first;
  }

  Future<void> load() async {
    final raw = await _store.read(_hostsKey);
    hosts = [];
    if (raw != null) {
      try {
        final list = jsonDecode(raw);
        if (list is List) {
          hosts = list.whereType<Map>().map((m) => PairedHost.fromJson(m.cast<String, dynamic>())).toList();
        }
      } catch (_) {
        hosts = [];
      }
    }
    activeId = await _store.read(_activeKey);
  }

  Future<void> upsert(PairedHost host, {bool activate = true}) async {
    hosts = [...hosts.where((h) => h.id != host.id), host];
    if (activate) activeId = host.id;
    await _save();
  }

  Future<void> remove(String id) async {
    hosts = hosts.where((h) => h.id != id).toList();
    if (activeId == id) activeId = hosts.isEmpty ? null : hosts.first.id;
    await _save();
  }

  /// Small app preferences ride along in the same store.
  Future<String?> pref(String key) => _store.read('pref.$key');

  Future<void> setPref(String key, String value) => _store.write('pref.$key', value);

  Future<void> activate(String id) async {
    activeId = id;
    await _save();
  }

  Future<void> _save() async {
    await _store.write(_hostsKey, jsonEncode(hosts.map((h) => h.toJson()).toList()));
    if (activeId == null) {
      await _store.delete(_activeKey);
    } else {
      await _store.write(_activeKey, activeId!);
    }
  }
}
