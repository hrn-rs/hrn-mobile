import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/api/api_client.dart';
import '../../core/api/event_stream.dart';
import '../../core/api/sse.dart';

/// Workspaces and tabs of one host, kept live from `/api/mux/events`.
class FleetController extends ChangeNotifier {
  FleetController(this.api, {this.onUnauthorized});

  final HrnApi api;
  final VoidCallback? onUnauthorized;

  List<Workspace> workspaces = [];
  final Map<String, MuxTab> _tabs = {};
  StreamState streamState = StreamState.closed;
  String? error;
  bool loaded = false;
  ResumableStream? _stream;
  bool _disposed = false;
  bool _dropped = false;

  /// In the background: the event stream is parked and tab sessions park theirs too.
  bool paused = false;

  List<MuxTab> get tabs {
    final list = _tabs.values.toList()..sort((a, b) => a.index.compareTo(b.index));
    return list;
  }

  MuxTab? tab(String id) => _tabs[id];

  List<MuxTab> tabsOf(String workspaceId) => tabs.where((t) => t.workspaceId == workspaceId).toList();

  /// Tabs not owned by any listed workspace.
  List<MuxTab> get looseTabs {
    final ids = workspaces.map((w) => w.id).toSet();
    return tabs.where((t) => !ids.contains(t.workspaceId)).toList();
  }

  int get needsYouCount => _tabs.values.where((t) => t.needsYou).length;

  Future<void> start() async {
    await refresh();
    if (_disposed) return;
    _stream ??= ResumableStream(
      api: api,
      path: '/api/mux/events',
      onFrame: _onFrame,
      onResync: (_) => refresh(),
      onState: (s) {
        streamState = s;
        if (s == StreamState.offline) _dropped = true;
        if (s == StreamState.unauthorized) onUnauthorized?.call();
        // Daemons without mux_events_replay cannot refill a gap, so re-read after any drop.
        if (s == StreamState.live && _dropped) {
          _dropped = false;
          refresh();
        }
        _notify();
      },
    )..start();
    if (paused) _stream!.pause();
  }

  Future<void> refresh() async {
    try {
      final results = await Future.wait([api.workspaces(), api.tabs()]);
      workspaces = (results[0] as List<Workspace>)..sort((a, b) => a.index.compareTo(b.index));
      _tabs
        ..clear()
        ..addEntries((results[1] as List<MuxTab>).map((t) => MapEntry(t.id, t)));
      error = null;
      loaded = true;
    } on ApiError catch (e) {
      error = e.message;
      if (e.unauthorized) onUnauthorized?.call();
    }
    _notify();
  }

  void pause() {
    if (paused) return;
    paused = true;
    _stream?.pause();
    _notify();
  }

  void resume() {
    if (!paused) return _stream?.kick();
    paused = false;
    _stream?.resume();
    _notify();
  }

  void _onFrame(SseFrame f) {
    if (f.event != 'mux') return;
    MuxEnvelope env;
    try {
      env = MuxEnvelope.fromJson((jsonDecode(f.data) as Map).cast<String, dynamic>());
    } catch (_) {
      return;
    }
    applyEvent(env);
  }

  @visibleForTesting
  void applyEvent(MuxEnvelope env) {
    switch (env.type) {
      case 'tab_created' || 'tab_updated':
        final t = env.tab;
        if (t != null) _tabs[t.id] = t;
      case 'tab_closed':
        final id = env.tabId;
        if (id != null) _tabs.remove(id);
      case 'workspace_created' || 'workspace_updated':
        final w = env.workspace;
        if (w != null) {
          workspaces = [...workspaces.where((x) => x.id != w.id), w]..sort((a, b) => a.index.compareTo(b.index));
        }
      case 'workspace_closed':
        final id = env.workspaceId;
        if (id != null) {
          workspaces = workspaces.where((x) => x.id != id).toList();
          _tabs.removeWhere((_, t) => t.workspaceId == id);
        }
      default:
        return;
    }
    _notify();
  }

  /// Replaces a tab with the snapshot an action returned, before the bus catches up.
  void put(MuxTab t) {
    _tabs[t.id] = t;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stream?.stop();
    super.dispose();
  }
}
