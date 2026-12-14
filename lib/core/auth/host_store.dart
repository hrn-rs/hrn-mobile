import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/models.dart';
import '../transport/routes.dart';

class PairedHost {
  PairedHost({
    required this.base,
    this.token = '',
    required this.name,
    required this.role,
    this.deviceId,
    this.version = '',
    this.hostUuid,
    this.routes = const RouteBook([]),
    this.lastRoute,
    this.pairedMs = 0,
  });

  /// Legacy hosts: the phone listener base. e2ee hosts: the page of the pair link.
  final String base;

  /// Legacy bearer; empty for e2ee hosts, whose key lives under [pskKey].
  final String token;
  final String name;
  final Role role;
  final String? deviceId;
  final String version;

  /// Set for pq-e2ee-v1 hosts.
  final String? hostUuid;
  final RouteBook routes;
  final HostRoute? lastRoute;
  final int pairedMs;

  bool get e2ee => hostUuid != null;

  String get id => e2ee ? 'e2ee:$hostUuid' : base;

  String? get pskKey => e2ee ? 'hrn.psk.$hostUuid' : null;

  PairedHost copyWith({String? name, RouteBook? routes, HostRoute? lastRoute, String? version}) => PairedHost(
    base: base,
    token: token,
    name: name ?? this.name,
    role: role,
    deviceId: deviceId,
    version: version ?? this.version,
    hostUuid: hostUuid,
    routes: routes ?? this.routes,
    lastRoute: lastRoute ?? this.lastRoute,
    pairedMs: pairedMs,
  );

  Json toJson() => {
    'base': base,
    if (!e2ee) 'token': token,
    'name': name,
    'role': role.name,
    'device_id': deviceId,
    'version': version,
    if (e2ee) ...{
      'host_uuid': hostUuid,
      'e2ee': true,
      'routes': routes.toJson(),
      'last_route': lastRoute?.toJson(),
      'paired_ms': pairedMs,
    },
  };

  factory PairedHost.fromJson(Json j) => PairedHost(
    base: j['base'] as String? ?? '',
    token: j['token'] as String? ?? '',
    name: j['name'] as String? ?? '',
    role: parseRole(j['role']),
    deviceId: j['device_id'] as String?,
    version: j['version'] as String? ?? '',
    hostUuid: j['e2ee'] == true ? j['host_uuid'] as String? : null,
    routes: RouteBook.parse(j['routes']),
    lastRoute: HostRoute.fromJson(j['last_route']),
    pairedMs: (j['paired_ms'] as num?)?.toInt() ?? 0,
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

/// Paired hosts and the active one, kept in the platform keystore (spec 8.2).
/// Schema v2 adds e2ee hosts; their PSK is a separate entry, `hrn.psk.<host_uuid>`.
class HostStore {
  HostStore(this._store);

  final SecretStore _store;
  static const _hostsV1 = 'hosts.v1';
  static const _activeV1 = 'active_host.v1';
  static const _hostsKey = 'hosts.v2';
  static const _activeKey = 'active_host.v2';

  List<PairedHost> hosts = [];
  String? activeId;

  PairedHost? get active {
    for (final h in hosts) {
      if (h.id == activeId) return h;
    }
    return hosts.isEmpty ? null : hosts.first;
  }

  Future<void> load() async {
    var raw = await _store.read(_hostsKey);
    activeId = await _store.read(_activeKey);
    var migrate = false;
    if (raw == null) {
      raw = await _store.read(_hostsV1);
      activeId = await _store.read(_activeV1);
      migrate = raw != null;
    }
    hosts = _decode(raw);
    if (migrate) {
      // v1 hosts are all legacy bearer hosts and keep their id (the base).
      await _save();
      await _store.delete(_hostsV1);
      await _store.delete(_activeV1);
    }
  }

  static List<PairedHost> _decode(String? raw) {
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        return list.whereType<Map>().map((m) => PairedHost.fromJson(m.cast<String, dynamic>())).toList();
      }
    } on FormatException {
      // A corrupt list is dropped; PSK entries stay until their host is paired again.
    }
    return [];
  }

  Future<void> upsert(PairedHost host, {bool activate = true}) async {
    hosts = [...hosts.where((h) => h.id != host.id), host];
    if (activate) activeId = host.id;
    await _save();
  }

  /// Replaces a host in place without changing the active one.
  Future<void> update(PairedHost host) async {
    hosts = [for (final h in hosts) h.id == host.id ? host : h];
    await _save();
  }

  Future<void> remove(String id) async {
    final gone = hosts.where((h) => h.id == id).firstOrNull;
    hosts = hosts.where((h) => h.id != id).toList();
    if (activeId == id) activeId = hosts.isEmpty ? null : hosts.first.id;
    final key = gone?.pskKey;
    if (key != null) await _store.delete(key);
    await _save();
  }

  Future<Uint8List?> readPsk(PairedHost host) async {
    final key = host.pskKey;
    if (key == null) return null;
    final v = await _store.read(key);
    if (v == null) return null;
    try {
      final b = base64Url.decode(base64Url.normalize(v));
      return b.length == 32 ? b : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> writePsk(String hostUuid, List<int> psk) =>
      _store.write('hrn.psk.$hostUuid', base64Url.encode(psk).replaceAll('=', ''));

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
