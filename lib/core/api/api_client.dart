import 'dart:async';
import 'dart:convert';

import 'dart:math';

import 'package:http/http.dart' as http;

import '../transport/connection.dart';
import '../transport/http_client.dart';
import 'models.dart';

export 'models.dart';

class ApiError implements Exception {
  ApiError(this.status, this.code, this.message);

  final int status;
  final String? code;
  final String message;

  /// The stable error kind; daemons without `typed_errors` only give a status.
  String get kind =>
      code ??
      switch (status) {
        400 => 'bad_request',
        401 => 'unauthorized',
        403 => 'forbidden',
        404 => 'not_found',
        409 => 'conflict',
        429 => 'rate_limited',
        503 => 'unavailable',
        0 => 'network',
        _ => 'internal',
      };

  bool get unauthorized => kind == 'unauthorized';

  @override
  String toString() => message;
}

typedef ClientFactory = http.Client Function();

/// Typed client for the daemon's phone listener (`/api/*`).
class HrnApi {
  HrnApi({required this.base, this.token, ClientFactory? clientFactory, this.timeout = const Duration(seconds: 12)})
    : _factory = clientFactory ?? http.Client.new {
    _client = _factory();
  }

  /// Requests travel as records over the paired host's e2ee tunnel.
  HrnApi.overTunnel(HostConnection connection, {Duration timeout = const Duration(seconds: 12)})
    : this(base: 'tunnel://host', clientFactory: () => TunnelHttpClient(connection), timeout: timeout);

  final String base;
  final String? token;
  final Duration timeout;
  final ClientFactory _factory;
  late final http.Client _client;

  Map<String, String> get headers => {if (token != null) 'Authorization': 'Bearer $token'};

  Uri uri(String path) => Uri.parse('$base$path');

  /// A dedicated client for one long-lived SSE connection, so closing it cancels only that stream.
  http.Client newStreamClient() => _factory();

  void close() => _client.close();

  Future<Object?> _send(String method, String path, {Object? body}) async {
    final req = http.Request(method, uri(path));
    req.headers.addAll(headers);
    req.headers['Accept'] = 'application/json';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(req).timeout(timeout));
    } on TimeoutException {
      throw ApiError(0, 'network', 'The host did not answer in time.');
    } on http.ClientException catch (e) {
      throw ApiError(0, 'network', 'Cannot reach the host: ${e.message}');
    }
    final text = utf8.decode(res.bodyBytes, allowMalformed: true);
    Object? decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } catch (_) {
        decoded = null;
      }
    }
    if (res.statusCode >= 400) {
      final m = decoded is Map ? decoded : const {};
      throw ApiError(
        res.statusCode,
        m['code'] is String ? m['code'] as String : null,
        m['error'] is String ? m['error'] as String : 'HTTP ${res.statusCode}',
      );
    }
    return decoded;
  }

  Json _map(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
  List<Json> _list(Object? v) =>
      v is List ? v.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList() : const [];

  Future<PairResult> pair(String code, String deviceName) async =>
      PairResult.fromJson(_map(await _send('POST', '/api/pair', body: {'code': code, 'device_name': deviceName})));

  Future<MeInfo> me() async => MeInfo.fromJson(_map(await _send('GET', '/api/me')));

  Future<HostInfo> info() async => HostInfo.fromJson(_map(await _send('GET', '/api/info')));

  Future<void> logout() => _send('POST', '/api/me/logout');

  Future<List<Workspace>> workspaces() async =>
      _list(await _send('GET', '/api/mux/workspaces')).map(Workspace.fromJson).toList();

  Future<List<MuxTab>> tabs() async => _list(await _send('GET', '/api/mux/tabs')).map(MuxTab.fromJson).toList();

  Future<MuxTab> tab(String id) async =>
      MuxTab.fromJson(_map(await _send('GET', '/api/mux/tabs/${Uri.encodeComponent(id)}')));

  Future<PromptResult> sendPrompt(String tabId, String text, {String? clientMsgId, bool steer = false}) async =>
      PromptResult.fromJson(
        _map(
          await _send(
            'POST',
            '/api/mux/tabs/${Uri.encodeComponent(tabId)}/prompt',
            // The tunnel re-sends prompts after a drop, so the id is always there to dedupe on.
            body: {'prompt': text, 'client_msg_id': clientMsgId ?? _msgId(), if (steer) 'mode': 'steer'},
          ),
        ),
      );

  Future<MuxTab> cancelQueued(String tabId, String queuedId) async => MuxTab.fromJson(
    _map(await _send('DELETE', '/api/mux/tabs/${Uri.encodeComponent(tabId)}/queue/${Uri.encodeComponent(queuedId)}')),
  );

  Future<MuxTab> steerQueued(String tabId, String queuedId) async => MuxTab.fromJson(
    _map(
      await _send('POST', '/api/mux/tabs/${Uri.encodeComponent(tabId)}/queue/${Uri.encodeComponent(queuedId)}/steer'),
    ),
  );

  /// [turnId] scopes the cancel to the running turn, so a re-sent cancel cannot stop the next one.
  Future<void> stop(String tabId, {String? turnId}) => _send(
    'POST',
    '/api/mux/tabs/${Uri.encodeComponent(tabId)}/cancel',
    body: turnId == null || turnId.isEmpty ? null : {'turn_id': turnId},
  );

  static final _rand = Random();
  static String _msgId() => 'm${DateTime.now().microsecondsSinceEpoch}${_rand.nextInt(1 << 20)}';

  Future<void> approve(String tabId, String approvalId, {String scope = 'once'}) => _send(
    'POST',
    '/api/mux/tabs/${Uri.encodeComponent(tabId)}/approve',
    body: {
      'id': approvalId,
      'decision': {'decision': 'approve', 'scope': scope},
    },
  );

  Future<void> deny(String tabId, String approvalId) => _send(
    'POST',
    '/api/mux/tabs/${Uri.encodeComponent(tabId)}/approve',
    body: {
      'id': approvalId,
      'decision': {'decision': 'deny'},
    },
  );
}
