// Wire types for the daemon's phone API. Unknown fields are ignored and unknown enum values
// map to `unknown`, matching the daemon's forward-compatibility rule.

typedef Json = Map<String, dynamic>;

String _str(Object? v) => v is String ? v : (v == null ? '' : v.toString());
String? _strOpt(Object? v) => v is String && v.isNotEmpty ? v : null;
int _int(Object? v) => v is int ? v : (v is num ? v.toInt() : 0);
int? _intOpt(Object? v) => v is num ? v.toInt() : null;
bool _bool(Object? v) => v == true;
Json _obj(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
List<Json> _objs(Object? v) => v is List ? v.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList() : const [];

enum Role { view, control, unknown }

Role parseRole(Object? v) => switch (v) {
  'view' => Role.view,
  'control' => Role.control,
  _ => Role.unknown,
};

class HostInfo {
  HostInfo({required this.hostName, required this.version, required this.capabilities});

  final String hostName;
  final String version;
  final List<String> capabilities;

  factory HostInfo.fromJson(Json j) => HostInfo(
    hostName: _str(j['host_name']),
    version: _str(j['version']),
    capabilities: (j['capabilities'] as List?)?.whereType<String>().toList() ?? const [],
  );
}

class PairResult {
  PairResult({required this.token, required this.role, required this.host, this.deviceId});

  final String token;
  final Role role;
  final HostInfo host;
  final String? deviceId;

  factory PairResult.fromJson(Json j) => PairResult(
    token: _str(j['token']),
    role: parseRole(j['role']),
    host: HostInfo.fromJson(_obj(j['host'])),
    deviceId: _strOpt(j['device_id']),
  );
}

class MeInfo {
  MeInfo({required this.deviceId, required this.name, required this.role});

  final String deviceId;
  final String name;
  final Role role;

  factory MeInfo.fromJson(Json j) =>
      MeInfo(deviceId: _str(j['device_id']), name: _str(j['name']), role: parseRole(j['role']));
}

class Workspace {
  Workspace({required this.id, required this.index, required this.name, required this.cwd, this.gitBranch});

  final String id;
  final int index;
  final String name;
  final String cwd;
  final String? gitBranch;

  factory Workspace.fromJson(Json j) => Workspace(
    id: _str(j['id']),
    index: _int(j['index']),
    name: _str(j['name']),
    cwd: _str(j['cwd']),
    gitBranch: _strOpt(j['git_branch']),
  );
}

enum TabStatus { starting, idle, working, waitingInput, exited, error, unknown }

TabStatus parseTabStatus(Object? v) => switch (v) {
  'starting' => TabStatus.starting,
  'idle' => TabStatus.idle,
  'working' => TabStatus.working,
  'waiting_input' => TabStatus.waitingInput,
  'exited' => TabStatus.exited,
  'error' => TabStatus.error,
  _ => TabStatus.unknown,
};

class QueuedPrompt {
  QueuedPrompt({required this.id, required this.prompt, this.clientMsgId, this.queuedAtMs = 0, this.steer = false});

  final String id;
  final String prompt;
  final String? clientMsgId;
  final int queuedAtMs;
  final bool steer;

  factory QueuedPrompt.fromJson(Json j) => QueuedPrompt(
    id: _str(j['id']),
    prompt: _str(j['prompt']),
    clientMsgId: _strOpt(j['client_msg_id']),
    queuedAtMs: _int(j['queued_at_ms']),
    steer: _bool(j['steer']),
  );
}

class MuxTab {
  MuxTab({
    required this.id,
    required this.index,
    required this.workspaceId,
    required this.title,
    required this.driver,
    required this.cwd,
    required this.status,
    this.transportKind,
    this.protocol,
    this.model,
    this.lastMessage,
    this.attention,
    this.pendingApprovals = 0,
    this.lastSeq = 0,
    this.queued = const [],
    this.capabilities = const {},
    this.updatedAtMs = 0,
  });

  final String id;
  final int index;
  final String workspaceId;
  final String title;
  final String driver;
  final String cwd;
  final TabStatus status;
  final String? transportKind;
  final String? protocol;
  final String? model;
  final String? lastMessage;
  final String? attention;
  final int pendingApprovals;
  final int lastSeq;
  final List<QueuedPrompt> queued;
  final Map<String, bool> capabilities;
  final int updatedAtMs;

  bool get structured => transportKind == 'structured' || transportKind == 'acp';
  bool get needsYou =>
      attention == 'approval' || attention == 'ask' || pendingApprovals > 0 || status == TabStatus.waitingInput;
  bool get busy => status == TabStatus.working || status == TabStatus.waitingInput;

  factory MuxTab.fromJson(Json j) {
    final transport = _obj(j['transport']);
    final caps = <String, bool>{};
    _obj(j['capabilities']).forEach((k, v) => caps[k] = v == true);
    return MuxTab(
      id: _str(j['id']),
      index: _int(j['index']),
      workspaceId: _str(j['workspace_id']),
      title: _str(j['title']),
      driver: _str(j['driver']),
      cwd: _str(j['cwd']),
      status: parseTabStatus(j['status']),
      transportKind: _strOpt(transport['kind']),
      protocol: _strOpt(transport['protocol']),
      model: _strOpt(j['model']),
      lastMessage: _strOpt(j['last_message']),
      attention: _strOpt(j['attention']),
      pendingApprovals: _int(j['pending_approvals']),
      lastSeq: _int(j['last_seq']),
      queued: _objs(j['queued_prompts']).map(QueuedPrompt.fromJson).toList(),
      capabilities: caps,
      updatedAtMs: _int(j['updated_at_ms']),
    );
  }
}

enum PromptDelivery { sent, queued }

class PromptResult {
  PromptResult({required this.delivery, this.queued, this.position});

  final PromptDelivery delivery;
  final QueuedPrompt? queued;
  final int? position;

  factory PromptResult.fromJson(Json j) => PromptResult(
    delivery: j['delivery'] == 'queued' ? PromptDelivery.queued : PromptDelivery.sent,
    queued: j['queued'] is Map ? QueuedPrompt.fromJson(_obj(j['queued'])) : null,
    position: _intOpt(j['position']),
  );
}

class ApprovalRequest {
  ApprovalRequest({
    required this.id,
    required this.toolName,
    required this.summary,
    this.callId,
    this.diff,
    this.reason,
    this.targets = const [],
    this.choices = const [],
    this.tier,
    this.expiresAtMs,
  });

  final String id;
  final String toolName;
  final String summary;
  final String? callId;
  final String? diff;
  final String? reason;
  final List<String> targets;
  final List<String> choices;
  final String? tier;
  final int? expiresAtMs;

  /// Scope the "Always" button grants, or null when only a one-off approval is allowed.
  /// Mirrors hrn-desk: an empty list means the front-end default (this tool, this session).
  String? get alwaysScope {
    if (choices.isEmpty) return 'tool_session';
    for (final s in const ['tool_session', 'persistent', 'directory', 'file']) {
      if (choices.contains(s)) return s;
    }
    return null;
  }

  factory ApprovalRequest.fromJson(Json j) => ApprovalRequest(
    id: _str(j['id']),
    toolName: _str(j['tool_name']),
    summary: _str(j['summary']),
    callId: _strOpt(j['call_id']),
    diff: _strOpt(j['diff']),
    reason: _strOpt(j['reason']),
    targets: (j['targets'] as List?)?.whereType<String>().toList() ?? const [],
    choices: (j['choices'] as List?)?.whereType<String>().toList() ?? const [],
    tier: _strOpt(j['tier']),
    expiresAtMs: _intOpt(j['expires_at_ms']),
  );
}

sealed class TabEvent {
  const TabEvent();

  static TabEvent fromJson(Json j) {
    switch (j['type']) {
      case 'turn_start':
        return TurnStart(_str(j['turn_id']), _str(j['user_text']), _strOpt(j['client_msg_id']));
      case 'thinking_delta':
        return ThinkingDelta(_str(j['delta']));
      case 'text_delta':
        return TextDelta(_str(j['delta']));
      case 'assistant_message':
        return AssistantMessage(_str(j['text']), _strOpt(j['thinking']));
      case 'tool_start':
        return ToolStart(_str(j['call_id']), _str(j['name']), _str(j['arguments']));
      case 'tool_delta':
        return ToolDelta(_str(j['call_id']), _str(j['delta']));
      case 'tool_update':
        return ToolUpdate(_str(j['call_id']), _str(j['status']), _strOpt(j['title']), _strOpt(j['kind']));
      case 'tool_done':
        return ToolDone(
          callId: _str(j['call_id']),
          name: _str(j['name']),
          output: _str(j['output']),
          isError: _bool(j['is_error']),
          durationMs: _intOpt(j['duration_ms']),
          exitCode: _intOpt(j['exit_code']),
        );
      case 'file_diff':
        return FileDiff(
          callId: _str(j['call_id']),
          path: _str(j['path']),
          diff: _str(j['unified_diff']),
          state: _str(j['state']),
          added: _intOpt(j['added']),
          removed: _intOpt(j['removed']),
        );
      case 'approval_requested':
        return ApprovalRequested(ApprovalRequest.fromJson(_obj(j['request'])));
      case 'approval_resolved':
        return ApprovalResolved(_str(j['id']));
      case 'llm_call':
        return LlmCall(_str(j['model']));
      case 'turn_done':
        return TurnDone(_str(j['turn_id']), _str(j['text']), _strOpt(j['model']), _intOpt(j['context_used']));
      case 'turn_error':
        return TurnError(_str(j['turn_id']), _str(j['code']), _str(j['message']));
      case 'diagnostic':
        return Diagnostic(_str(j['severity']), _str(j['message']));
      default:
        return UnknownEvent(_str(j['type']));
    }
  }
}

class TurnStart extends TabEvent {
  const TurnStart(this.turnId, this.userText, this.clientMsgId);
  final String turnId;
  final String userText;
  final String? clientMsgId;
}

class ThinkingDelta extends TabEvent {
  const ThinkingDelta(this.delta);
  final String delta;
}

class TextDelta extends TabEvent {
  const TextDelta(this.delta);
  final String delta;
}

class AssistantMessage extends TabEvent {
  const AssistantMessage(this.text, this.thinking);
  final String text;
  final String? thinking;
}

class ToolStart extends TabEvent {
  const ToolStart(this.callId, this.name, this.arguments);
  final String callId;
  final String name;
  final String arguments;
}

class ToolDelta extends TabEvent {
  const ToolDelta(this.callId, this.delta);
  final String callId;
  final String delta;
}

class ToolUpdate extends TabEvent {
  const ToolUpdate(this.callId, this.status, this.title, this.kind);
  final String callId;
  final String status;
  final String? title;
  final String? kind;
}

class ToolDone extends TabEvent {
  const ToolDone({
    required this.callId,
    required this.name,
    required this.output,
    required this.isError,
    this.durationMs,
    this.exitCode,
  });
  final String callId;
  final String name;
  final String output;
  final bool isError;
  final int? durationMs;
  final int? exitCode;
}

class FileDiff extends TabEvent {
  const FileDiff({
    required this.callId,
    required this.path,
    required this.diff,
    required this.state,
    this.added,
    this.removed,
  });
  final String callId;
  final String path;
  final String diff;
  final String state;
  final int? added;
  final int? removed;
}

class ApprovalRequested extends TabEvent {
  const ApprovalRequested(this.request);
  final ApprovalRequest request;
}

class ApprovalResolved extends TabEvent {
  const ApprovalResolved(this.id);
  final String id;
}

class LlmCall extends TabEvent {
  const LlmCall(this.model);
  final String model;
}

class TurnDone extends TabEvent {
  const TurnDone(this.turnId, this.text, this.model, this.contextUsed);
  final String turnId;
  final String text;
  final String? model;
  final int? contextUsed;
}

class TurnError extends TabEvent {
  const TurnError(this.turnId, this.code, this.message);
  final String turnId;
  final String code;
  final String message;
}

class Diagnostic extends TabEvent {
  const Diagnostic(this.severity, this.message);
  final String severity;
  final String message;
}

class UnknownEvent extends TabEvent {
  const UnknownEvent(this.type);
  final String type;
}

class TabEnvelope {
  TabEnvelope({required this.tabId, required this.seq, required this.timestampMs, required this.event, this.turnId});

  final String tabId;
  final int seq;
  final int timestampMs;
  final String? turnId;
  final TabEvent event;

  factory TabEnvelope.fromJson(Json j) => TabEnvelope(
    tabId: _str(j['tab_id']),
    seq: _int(j['seq']),
    timestampMs: _int(j['timestamp_ms']),
    turnId: _strOpt(j['turn_id']),
    event: TabEvent.fromJson(_obj(j['event'])),
  );
}

/// One `event: mux` frame from `/api/mux/events`.
class MuxEnvelope {
  MuxEnvelope({required this.seq, required this.type, required this.body});

  final int seq;
  final String type;
  final Json body;

  MuxTab? get tab => body['tab'] is Map ? MuxTab.fromJson(_obj(body['tab'])) : null;
  Workspace? get workspace => body['workspace'] is Map ? Workspace.fromJson(_obj(body['workspace'])) : null;
  String? get tabId => _strOpt(body['tab_id']);
  String? get workspaceId => _strOpt(body['workspace_id']);

  factory MuxEnvelope.fromJson(Json j) {
    final ev = _obj(j['event']);
    return MuxEnvelope(seq: _int(j['seq']), type: _str(ev['type']), body: ev);
  }
}
