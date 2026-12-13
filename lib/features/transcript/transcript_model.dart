import '../../core/api/models.dart';

sealed class Block {}

class ThinkingBlock extends Block {
  ThinkingBlock(this.text, {this.live = false, this.startedMs, this.durationMs});
  String text;
  bool live;
  int? startedMs;
  int? durationMs;
}

class TextBlock extends Block {
  TextBlock(this.text, {this.live = false});
  String text;
  bool live;
}

enum ToolState { running, ok, error }

class ToolBlock extends Block {
  ToolBlock({required this.callId, required this.name, required this.arguments});
  final String callId;
  String name;
  String arguments;
  String output = '';
  String? title;
  ToolState state = ToolState.running;
  int? durationMs;
  int? exitCode;
}

class DiffBlock extends Block {
  DiffBlock({
    required this.callId,
    required this.path,
    required this.diff,
    required this.state,
    this.added,
    this.removed,
  });
  final String callId;
  final String path;
  String diff;
  String state;
  int? added;
  int? removed;
}

class NoteBlock extends Block {
  NoteBlock(this.message, {this.error = false});
  final String message;
  final bool error;
}

enum TurnState { running, done, error }

class Turn {
  Turn({required this.turnId, required this.userText, this.startedMs});
  final String turnId;
  String userText;
  int? startedMs;
  int? endedMs;
  String? model;
  int? contextUsed;
  TurnState state = TurnState.running;
  final blocks = <Block>[];
  int msgStart = 0;
}

/// Folds the tab event stream into turns. Idempotent on persisted `seq`, so a replay that
/// overlaps what is already shown adds nothing.
class Transcript {
  final turns = <Turn>[];
  final approvals = <String, ApprovalRequest>{};
  int lastSeq = 0;

  Turn _current(TabEnvelope env) {
    if (turns.isEmpty) {
      turns.add(Turn(turnId: env.turnId ?? '', userText: '', startedMs: env.timestampMs));
    }
    return turns.last;
  }

  /// Returns false when the envelope was a duplicate and was skipped.
  bool apply(TabEnvelope env) {
    if (env.seq > 0) {
      if (env.seq <= lastSeq) return false;
      lastSeq = env.seq;
    }
    final ev = env.event;
    switch (ev) {
      case TurnStart():
        turns.add(Turn(turnId: ev.turnId, userText: ev.userText, startedMs: env.timestampMs));
      case ThinkingDelta():
        final t = _current(env);
        final last = t.blocks.isEmpty ? null : t.blocks.last;
        if (last is ThinkingBlock && last.live) {
          last.text += ev.delta;
        } else {
          t.blocks.add(ThinkingBlock(ev.delta, live: true, startedMs: env.timestampMs));
        }
      case TextDelta():
        final t = _current(env);
        _closeThinking(t, env.timestampMs);
        final last = t.blocks.isEmpty ? null : t.blocks.last;
        if (last is TextBlock && last.live) {
          last.text += ev.delta;
        } else {
          t.blocks.add(TextBlock(ev.delta, live: true));
        }
      case AssistantMessage():
        _finalizeMessage(_current(env), ev, env.timestampMs);
      case ToolStart():
        final t = _current(env);
        _closeThinking(t, env.timestampMs);
        final existing = _tool(t, ev.callId);
        if (existing == null) {
          t.blocks.add(ToolBlock(callId: ev.callId, name: ev.name, arguments: ev.arguments));
        }
      case ToolDelta():
        final tool = _tool(_current(env), ev.callId);
        if (tool != null) tool.output += ev.delta;
      case ToolUpdate():
        final tool = _tool(_current(env), ev.callId);
        if (tool != null) {
          if (ev.title != null) tool.title = ev.title;
          if (ev.status == 'error') tool.state = ToolState.error;
          if (ev.status == 'ok' && tool.state == ToolState.running) tool.state = ToolState.ok;
        }
      case ToolDone():
        final t = _current(env);
        var tool = _tool(t, ev.callId);
        if (tool == null) {
          tool = ToolBlock(callId: ev.callId, name: ev.name, arguments: '');
          t.blocks.add(tool);
        }
        if (ev.name.isNotEmpty) tool.name = ev.name;
        tool.output = ev.output;
        tool.state = ev.isError || (ev.exitCode != null && ev.exitCode != 0) ? ToolState.error : ToolState.ok;
        tool.durationMs = ev.durationMs;
        tool.exitCode = ev.exitCode;
      case FileDiff():
        final t = _current(env);
        DiffBlock? existing;
        for (final b in t.blocks) {
          if (b is DiffBlock && b.callId == ev.callId && b.path == ev.path) existing = b;
        }
        if (existing != null) {
          existing.diff = ev.diff;
          existing.state = ev.state;
          existing.added = ev.added;
          existing.removed = ev.removed;
        } else {
          t.blocks.add(
            DiffBlock(
              callId: ev.callId,
              path: ev.path,
              diff: ev.diff,
              state: ev.state,
              added: ev.added,
              removed: ev.removed,
            ),
          );
        }
      case ApprovalRequested():
        approvals[ev.request.id] = ev.request;
      case ApprovalResolved():
        approvals.remove(ev.id);
      case LlmCall():
        if (ev.model.isNotEmpty) _current(env).model = ev.model;
      case TurnDone():
        final t = _turnFor(ev.turnId) ?? _current(env);
        _closeThinking(t, env.timestampMs);
        _dropLive(t);
        if (ev.text.trim().isNotEmpty && !t.blocks.any((b) => b is TextBlock)) {
          t.blocks.add(TextBlock(ev.text));
        }
        t.state = TurnState.done;
        t.endedMs = env.timestampMs;
        if (ev.model != null) t.model = ev.model;
        if (ev.contextUsed != null) t.contextUsed = ev.contextUsed;
      case TurnError():
        final t = _turnFor(ev.turnId) ?? _current(env);
        _dropLive(t);
        t.state = TurnState.error;
        t.endedMs = env.timestampMs;
        t.blocks.add(NoteBlock(ev.message.isEmpty ? ev.code : ev.message, error: true));
      case Diagnostic():
        if (ev.severity != 'info') {
          _current(env).blocks.add(NoteBlock(ev.message, error: ev.severity == 'error'));
        }
      case UnknownEvent():
        break;
    }
    return true;
  }

  Turn? _turnFor(String id) {
    if (id.isEmpty) return null;
    for (var i = turns.length - 1; i >= 0; i--) {
      if (turns[i].turnId == id) return turns[i];
    }
    return null;
  }

  ToolBlock? _tool(Turn t, String callId) {
    for (var i = t.blocks.length - 1; i >= 0; i--) {
      final b = t.blocks[i];
      if (b is ToolBlock && b.callId == callId) return b;
    }
    return null;
  }

  void _closeThinking(Turn t, int now) {
    for (final b in t.blocks) {
      if (b is ThinkingBlock && b.live) {
        b.live = false;
        if (b.startedMs != null && now >= b.startedMs!) b.durationMs = now - b.startedMs!;
      }
    }
  }

  void _dropLive(Turn t) => t.blocks.removeWhere((b) => (b is TextBlock && b.live) || (b is ThinkingBlock && b.live));

  /// The final message replaces the streamed provisional blocks of the same LLM call in place,
  /// so the order the user watched (reasoning, text, tools) is kept.
  void _finalizeMessage(Turn t, AssistantMessage m, int now) {
    _closeThinking(t, now);
    final from = t.msgStart.clamp(0, t.blocks.length);
    final thinking = m.thinking?.trim() ?? '';
    ThinkingBlock? streamed;
    TextBlock? liveText;
    for (var i = from; i < t.blocks.length; i++) {
      final b = t.blocks[i];
      if (b is ThinkingBlock && streamed == null) streamed = b;
      if (b is TextBlock && b.live && liveText == null) liveText = b;
    }
    if (liveText != null) {
      liveText.text = m.text;
      liveText.live = false;
      t.blocks.removeWhere((x) => x is TextBlock && x.live);
    } else if (m.text.trim().isNotEmpty) {
      t.blocks.add(TextBlock(m.text));
    }
    if (thinking.isNotEmpty) {
      if (streamed != null) {
        streamed.text = thinking;
      } else {
        final at = liveText != null ? t.blocks.indexOf(liveText) : t.blocks.length - (m.text.trim().isEmpty ? 0 : 1);
        t.blocks.insert(at.clamp(from, t.blocks.length), ThinkingBlock(thinking));
      }
    }
    t.msgStart = t.blocks.length;
  }
}
