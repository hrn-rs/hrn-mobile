import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/api/api_client.dart';
import '../../core/api/event_stream.dart';
import '../../core/api/sse.dart';
import '../fleet/fleet_controller.dart';
import 'transcript_model.dart';

/// One open tab: its transcript from `/api/mux/tabs/{id}/events` and the actions on it.
class TabSession extends ChangeNotifier {
  TabSession({required this.api, required this.fleet, required this.tabId}) {
    fleet.addListener(_onFleet);
  }

  final HrnApi api;
  final FleetController fleet;
  final String tabId;

  final transcript = Transcript();
  StreamState streamState = StreamState.closed;
  String? actionError;
  final Set<String> busyActions = {};
  ResumableStream? _stream;
  Timer? _coalesce;
  bool _disposed = false;
  bool _paused = false;
  final _rand = Random();

  MuxTab? get tab => fleet.tab(tabId);
  bool get working => tab?.busy ?? false;
  List<QueuedPrompt> get queued => tab?.queued ?? const [];
  ApprovalRequest? get pendingApproval =>
      transcript.approvals.values.isEmpty ? null : transcript.approvals.values.first;

  void start() {
    _stream ??= ResumableStream(
      api: api,
      path: '/api/mux/tabs/${Uri.encodeComponent(tabId)}/events',
      onFrame: _onFrame,
      onState: (s) {
        streamState = s;
        _notifyNow();
      },
    )..start();
    _paused = fleet.paused;
    if (_paused) _stream!.pause();
  }

  void resume() => _stream?.kick();

  void _onFleet() {
    if (fleet.paused != _paused) {
      _paused = fleet.paused;
      _paused ? _stream?.pause() : _stream?.resume();
    }
    _schedule();
  }

  void _onFrame(SseFrame f) {
    if (f.event != 'tab') return;
    TabEnvelope env;
    try {
      env = TabEnvelope.fromJson((jsonDecode(f.data) as Map).cast<String, dynamic>());
    } catch (_) {
      return;
    }
    if (transcript.apply(env)) _schedule();
  }

  /// Deltas arrive per token; one rebuild per frame is enough.
  void _schedule() {
    if (_coalesce != null || _disposed) return;
    _coalesce = Timer(const Duration(milliseconds: 16), () {
      _coalesce = null;
      _notifyNow();
    });
  }

  void _notifyNow() {
    if (!_disposed) notifyListeners();
  }

  Future<bool> _run(String key, Future<void> Function() action) async {
    busyActions.add(key);
    actionError = null;
    _notifyNow();
    try {
      await action();
      return true;
    } on ApiError catch (e) {
      actionError = e.message;
      return false;
    } finally {
      busyActions.remove(key);
      _notifyNow();
    }
  }

  String _msgId() => 'm${DateTime.now().microsecondsSinceEpoch}${_rand.nextInt(1 << 20)}';

  Future<bool> send(String text) => _run('send', () async {
    final res = await api.sendPrompt(tabId, text, clientMsgId: _msgId());
    if (res.delivery == PromptDelivery.queued) {
      final t = await api.tab(tabId);
      fleet.put(t);
    }
  });

  Future<bool> steer(String queuedId) => _run('steer:$queuedId', () async {
    fleet.put(await api.steerQueued(tabId, queuedId));
  });

  Future<bool> cancelQueued(String queuedId) => _run('cancel:$queuedId', () async {
    fleet.put(await api.cancelQueued(tabId, queuedId));
  });

  Future<bool> stop() => _run('stop', () => api.stop(tabId, turnId: transcript.turns.lastOrNull?.turnId));

  Future<bool> approve(ApprovalRequest r, {bool always = false}) => _run(always ? 'always' : 'approve', () async {
    await api.approve(tabId, r.id, scope: always ? (r.alwaysScope ?? 'once') : 'once');
    transcript.approvals.remove(r.id);
  });

  Future<bool> deny(ApprovalRequest r) => _run('deny', () async {
    await api.deny(tabId, r.id);
    transcript.approvals.remove(r.id);
  });

  @override
  void dispose() {
    _disposed = true;
    _coalesce?.cancel();
    fleet.removeListener(_onFleet);
    _stream?.stop();
    super.dispose();
  }
}
