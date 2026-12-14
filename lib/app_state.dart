import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import 'core/api/api_client.dart';
import 'core/auth/host_store.dart';
import 'core/auth/pair_link.dart';
import 'core/transport/connection.dart';
import 'core/transport/pairing.dart';
import 'core/transport/pipe.dart';
import 'core/transport/racer.dart';
import 'core/transport/routes.dart';
import 'features/fleet/fleet_controller.dart';
import 'features/update/update_controller.dart';

class AppState extends ChangeNotifier {
  AppState(
    this.store, {
    this.clientFactory,
    this.opener,
    this.handshake,
    this.updates,
    this.backgroundGrace = const Duration(seconds: 20),
  });

  final HostStore store;
  final ClientFactory? clientFactory;
  final UpdateController? updates;

  /// Test seams for the e2ee transport.
  final PipeOpener? opener;
  final HandshakeStarter? handshake;

  /// A quick app switch keeps the session; after this the sockets close until resume.
  final Duration backgroundGrace;
  Timer? _toBackground;
  bool _background = false;

  bool ready = false;
  HrnApi? api;
  FleetController? fleet;
  HostConnection? connection;
  String? notice;
  ThemeMode themeMode = ThemeMode.system;

  /// The active host removed this phone (spec 3.7). Its key stays until [pairAgain].
  bool removed = false;

  /// A new e2ee host is stored but its first paired handshake has not finished yet.
  bool verifyingPairing = false;

  PairedHost? get host => store.active;
  List<PairedHost> get hosts => store.hosts;

  Future<void> load() async {
    await store.load();
    themeMode = ThemeMode.values.asNameMap()[await store.pref('theme')] ?? ThemeMode.system;
    _connect();
    ready = true;
    notifyListeners();
    final u = updates;
    if (u != null) {
      await u.load();
      unawaited(u.maybeCheck());
    }
  }

  void _connect() {
    fleet?.dispose();
    api?.close();
    connection?.removeListener(_onConnection);
    connection?.dispose();
    fleet = null;
    api = null;
    connection = null;
    removed = false;
    final h = store.active;
    if (h == null) return;
    if (h.e2ee) {
      final conn = _hostConnection(h);
      connection = conn;
      conn.addListener(_onConnection);
      api = HrnApi.overTunnel(conn);
      fleet = FleetController(api!)..start();
      return;
    }
    api = HrnApi(base: h.base, token: h.token, clientFactory: clientFactory);
    fleet = FleetController(api!, onUnauthorized: () => _revoked(h.id))..start();
  }

  HostConnection _hostConnection(PairedHost h) {
    final id = h.id;
    PairedHost current() => store.hosts.firstWhere((x) => x.id == id, orElse: () => h);
    final o = opener;
    return HostConnection(
      secret: () async {
        final psk = await store.readPsk(current());
        if (psk == null) throw StateError('no key for ${h.name}');
        return psk;
      },
      routes: h.routes,
      lastWinner: h.lastRoute,
      racer: o == null ? null : RouteRacer(o),
      handshake: handshake,
      onRoutes: (book) => unawaited(store.update(current().copyWith(routes: book))),
      onWinner: (r) {
        if (current().lastRoute != r) unawaited(store.update(current().copyWith(lastRoute: r)));
      },
      onSession: (s) {
        final name = s['host_name'];
        if (name is String && name.isNotEmpty && name != current().name) {
          unawaited(store.update(current().copyWith(name: name)));
        }
      },
    );
  }

  void _onConnection() {
    final c = connection;
    if (c == null) return;
    if (c.phase == ConnPhase.revoked && !removed) {
      removed = true;
      fleet?.dispose();
      fleet = null;
    }
    notifyListeners();
  }

  /// The status line under the host name.
  String get connectionWord {
    final c = connection;
    if (c == null) return '';
    if (c.offline) return 'Computer is offline';
    return switch (c.phase) {
      ConnPhase.established => c.via?.kind.via ?? 'connected',
      ConnPhase.racing || ConnPhase.handshaking || ConnPhase.backoff => 'Reconnecting...',
      ConnPhase.revoked => 'removed',
      _ => '',
    };
  }

  /// "Pair again" on the removed screen: the key is deleted only now.
  Future<void> pairAgain() async {
    final h = store.active;
    if (h != null) await store.remove(h.id);
    notice = null;
    _connect();
    notifyListeners();
  }

  /// Starts the pq-e2ee-v1 pairing for a scanned link; the screen watches the session for the code.
  PairingSession beginPairing(PairTarget target) => PairingSession(
    pairSecret: target.pairSecret!,
    route: target.route!,
    label: '$deviceName - hrn app',
    platform: platformName,
    opener: opener,
    handshake: handshake,
  );

  /// Stores the granted key and proves it with a paired handshake before calling the phone paired.
  Future<void> completePairing(PairTarget target, PairGrant grant) async {
    await store.writePsk(grant.hostUuid, grant.psk);
    grant.psk.fillRange(0, grant.psk.length, 0);
    final routes = RouteBook([
      ...grant.routes.routes,
      if (!grant.routes.routes.any((r) => r.url == target.route!.url)) target.route!,
    ]);
    final host = PairedHost(
      base: target.base,
      name: grant.hostName.isEmpty ? Uri.parse(target.base).host : grant.hostName,
      role: parseRole(grant.role),
      deviceId: grant.devId,
      hostUuid: grant.hostUuid,
      routes: routes,
      lastRoute: target.route,
      pairedMs: DateTime.now().millisecondsSinceEpoch,
    );
    verifyingPairing = true;
    await store.upsert(host);
    notice = null;
    _connect();
    final c = connection!;
    try {
      await c.ready().timeout(const Duration(seconds: 20));
    } catch (_) {
      await store.remove(host.id);
      _connect();
      throw const PairFailed(PairStep.failed, 'paired_handshake');
    } finally {
      verifyingPairing = false;
      notifyListeners();
    }
  }

  Future<void> _revoked(String id) async {
    final h = store.hosts.where((x) => x.id == id).firstOrNull;
    await store.remove(id);
    notice = '${h?.name ?? 'The host'} no longer accepts this phone. Pair again.';
    _connect();
    notifyListeners();
  }

  static String get platformName {
    if (kIsWeb) return 'web';
    if (Platform.isIOS) return 'ios-app';
    if (Platform.isAndroid) return 'android-app';
    return 'app';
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

  void background() {
    if (_background) return;
    _toBackground ??= Timer(backgroundGrace, () {
      _toBackground = null;
      _background = true;
      fleet?.pause();
      connection?.suspend();
    });
  }

  void resume() {
    _toBackground?.cancel();
    _toBackground = null;
    _background = false;
    unawaited(connection?.resume());
    fleet?.resume();
    unawaited(updates?.maybeCheck());
  }

  @override
  void dispose() {
    _toBackground?.cancel();
    fleet?.dispose();
    api?.close();
    connection?.dispose();
    updates?.dispose();
    super.dispose();
  }
}
