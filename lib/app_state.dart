import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import 'core/api/api_client.dart';
import 'core/auth/host_store.dart';
import 'core/auth/pair_link.dart';
import 'features/fleet/fleet_controller.dart';

class AppState extends ChangeNotifier {
  AppState(this.store, {this.clientFactory});

  final HostStore store;
  final ClientFactory? clientFactory;

  bool ready = false;
  HrnApi? api;
  FleetController? fleet;
  String? notice;
  ThemeMode themeMode = ThemeMode.system;

  PairedHost? get host => store.active;
  List<PairedHost> get hosts => store.hosts;

  Future<void> load() async {
    await store.load();
    themeMode = ThemeMode.values.asNameMap()[await store.pref('theme')] ?? ThemeMode.system;
    _connect();
    ready = true;
    notifyListeners();
  }

  void _connect() {
    fleet?.dispose();
    api?.close();
    fleet = null;
    api = null;
    final h = store.active;
    if (h == null) return;
    api = HrnApi(base: h.base, token: h.token, clientFactory: clientFactory);
    fleet = FleetController(api!, onUnauthorized: () => _revoked(h.id))..start();
  }

  Future<void> _revoked(String id) async {
    final h = store.hosts.where((x) => x.id == id).firstOrNull;
    await store.remove(id);
    notice = '${h?.name ?? 'The host'} no longer accepts this phone. Pair again.';
    _connect();
    notifyListeners();
  }

  static String get deviceName {
    if (kIsWeb) return 'Browser';
    if (Platform.isIOS) return 'iPhone';
    if (Platform.isAndroid) return 'Android phone';
    return 'Phone';
  }

  /// Redeems a pairing code on [target] and makes that host active.
  Future<void> pair(PairTarget target, String code) async {
    final pairing = HrnApi(base: target.base, clientFactory: clientFactory);
    try {
      final res = await pairing.pair(code.trim(), deviceName);
      await store.upsert(
        PairedHost(
          base: target.base,
          token: res.token,
          name: res.host.hostName.isEmpty ? Uri.parse(target.base).host : res.host.hostName,
          role: res.role,
          deviceId: res.deviceId,
          version: res.host.version,
        ),
      );
    } finally {
      pairing.close();
    }
    notice = null;
    _connect();
    notifyListeners();
  }

  Future<void> switchTo(String id) async {
    await store.activate(id);
    _connect();
    notifyListeners();
  }

  Future<void> forget(String id) async {
    if (store.active?.id == id) {
      try {
        await api?.logout();
      } on ApiError {
        // Already revoked or unreachable; forgetting locally is still right.
      }
    }
    await store.remove(id);
    _connect();
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == themeMode) return;
    themeMode = mode;
    notifyListeners();
    await store.setPref('theme', mode.name);
  }

  void resume() => fleet?.resume();

  @override
  void dispose() {
    fleet?.dispose();
    api?.close();
    super.dispose();
  }
}
