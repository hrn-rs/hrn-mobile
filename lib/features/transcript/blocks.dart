import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/tokens.dart';
import '../../ui/markdown_view.dart';
import '../../ui/primitives.dart';
import 'transcript_model.dart';

const toolPreviewLines = 10;

/// Flush-left user turn: label row, then the prompt in the desk's quiet prompt block.
class UserTurn extends StatefulWidget {
  const UserTurn({super.key, required this.turn});

  final Turn turn;

  @override
  State<UserTurn> createState() => _UserTurnState();
}

class _UserTurnState extends State<UserTurn> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final turn = widget.turn;
    final meta = <String>[
      switch (turn.state) {
        TurnState.running => 'running',
        TurnState.error => 'failed',
        TurnState.done =>
          (turn.endedMs != null && turn.startedMs != null && turn.endedMs! > turn.startedMs!)
              ? duration(turn.endedMs! - turn.startedMs!)
              : '',
      },
      ?turn.model,
    ].where((s) => s.isNotEmpty).join('  \u00B7  ');
    final text = turn.userText.trim();
    final long = text.length > 600 || '\n'.allMatches(text).length > 7;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            children: [
              Text(
                'You',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.ink2, letterSpacing: 0),
              ),
              const SizedBox(width: 8),
              Mono(clock(turn.startedMs ?? 0), size: 10.5, color: t.faint),
              const Spacer(),
              Flexible(
                child: Mono(meta, size: 10.5, color: turn.state == TurnState.running ? t.ink2 : t.faint, maxLines: 1),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        GestureDetector(
          onTap: long ? () => setState(() => open = !open) : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: t.fillHover,
              borderRadius: BorderRadius.circular(Hrn.rPrompt),
              border: Border.all(color: t.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  maxLines: long && !open ? 7 : null,
                  overflow: long && !open ? TextOverflow.fade : null,
                  style: TextStyle(fontSize: 15, height: 1.55, color: t.ink, letterSpacing: 0),
                ),
                if (long) ...[
                  const SizedBox(height: 6),
                  Text(open ? 'Show less' : 'Show more', style: TextStyle(fontSize: 12.5, color: t.muted)),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Quiet reasoning disclosure: one muted row, the text behind a 1 px left rule.
class ReasoningBlock extends StatefulWidget {
  const ReasoningBlock({super.key, required this.block});

  final ThinkingBlock block;

  @override
  State<ReasoningBlock> createState() => _ReasoningBlockState();
}

class _ReasoningBlockState extends State<ReasoningBlock> {
  bool? open;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final b = widget.block;
    final hasText = b.text.trim().isNotEmpty;
    final isOpen = hasText && (open ?? true);
    final label = b.live
        ? 'Thinking'
        : switch (b.durationMs) {
            final ms? when ms >= 1000 => 'Thought for ${duration(ms)}',
            final _? => 'Thought briefly',
            null => 'Thought',
          };
    final preview = isOpen ? '' : b.text.trim().split('\n').first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: hasText ? () => setState(() => open = !isOpen) : null,
          borderRadius: BorderRadius.circular(6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Hrn.target),
            child: Row(
              children: [
                Pulse(
                  active: b.live,
                  builder: (context, v) => Icon(
                    Icons.blur_on_rounded,
                    size: 13,
                    color: b.live ? t.ink.withValues(alpha: 0.35 + 0.6 * v) : t.muted,
                  ),
                ),
                const SizedBox(width: 8),
                Text(label, style: TextStyle(fontSize: 13, color: t.ink3, letterSpacing: 0)),
                if (hasText) ...[
                  const SizedBox(width: 4),
                  Icon(isOpen ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 16, color: t.faint),
                ],
                if (preview.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: t.faint, letterSpacing: 0),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (isOpen)
          Container(
            margin: const EdgeInsets.only(left: 6, bottom: 4),
            padding: const EdgeInsets.only(left: 14, top: 2, bottom: 2),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: t.reasoningRule)),
            ),
            child: Text(
              b.text.trim(),
              style: TextStyle(fontSize: 13.5, height: 1.6, color: t.reasoningInk, letterSpacing: 0),
            ),
          ),
      ],
    );
  }
}

class AssistantText extends StatelessWidget {
  const AssistantText({super.key, required this.block});

  final TextBlock block;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: MarkdownView(block.text));
}

enum ToolKind { run, read, edit, search, fetch, task, other }

ToolKind toolKind(String name) {
  final n = name.toLowerCase().split('__').last;
  if (const {'bash', 'shell', 'exec', 'exec_command', 'run', 'run_command', 'powershell', 'execute'}.contains(n)) {
    return ToolKind.run;
  }
  if (n.contains('read') || n == 'view' || n == 'cat') return ToolKind.read;
  if (n.contains('edit') || n.contains('write') || n.contains('patch') || n == 'str_replace') return ToolKind.edit;
  if (n.contains('grep') || n.contains('search') || n.contains('glob') || n == 'find' || n == 'ls') {
    return ToolKind.search;
  }
  if (n.contains('fetch') || n.contains('web')) return ToolKind.fetch;
  if (n == 'task' || n == 'agent' || n.contains('subagent')) return ToolKind.task;
  return ToolKind.other;
}

String toolLabel(ToolKind k, String name) => switch (k) {
  ToolKind.run => 'Run',
  ToolKind.read => 'Read',
  ToolKind.edit => 'Edit',
  ToolKind.search => 'Search',
  ToolKind.fetch => 'Fetch',
  ToolKind.task => 'Task',
  ToolKind.other => name.split('__').last,
};

IconData toolIcon(ToolKind k) => switch (k) {
  ToolKind.run => Icons.terminal_rounded,
  ToolKind.read => Icons.description_outlined,
  ToolKind.edit => Icons.edit_outlined,
  ToolKind.search => Icons.search_rounded,
  ToolKind.fetch => Icons.public_rounded,
  ToolKind.task => Icons.account_tree_outlined,
  ToolKind.other => Icons.build_outlined,
};

/// The argument a tool card shows in its header: the command, else the path, else the query.
String toolSubject(String arguments) {
  Object? v;
  try {
    v = jsonDecode(arguments);
  } catch (_) {
    return arguments.trim().split('\n').first;
  }
  if (v is! Map) return '';
  for (final key in const ['command', 'cmd', 'file_path', 'path', 'pattern', 'query', 'url', 'description']) {
    final x = v[key];
    if (x is String && x.trim().isNotEmpty) return x.trim();
    if (x is List && x.isNotEmpty) return x.map((e) => '$e').join(' ');
  }
  return '';
}

class ToolCard extends StatefulWidget {
  const ToolCard({super.key, required this.block});

  final ToolBlock block;

  @override
  State<ToolCard> createState() => _ToolCardState();
}

class _ToolCardState extends State<ToolCard> {
  bool? open;
  bool all = false;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final b = widget.block;
    final kind = toolKind(b.name);
    final subject = toolSubject(b.arguments).isNotEmpty ? toolSubject(b.arguments) : (b.title ?? '');
    final failed = b.state == ToolState.error;
    final lines = b.output.trimRight().isEmpty ? const <String>[] : b.output.trimRight().split('\n');
    final isOpen = lines.isNotEmpty && (open ?? true);
    final tail = b.state != ToolState.ok;
    var shown = lines;
    var hidden = 0;
    if (!all && lines.length > toolPreviewLines) {
      hidden = lines.length - toolPreviewLines;
      shown = tail ? lines.sublist(hidden) : lines.sublist(0, toolPreviewLines);
    }
    final meta = [
      if (b.exitCode != null && b.exitCode != 0) 'exit ${b.exitCode}',
      if (b.durationMs != null) duration(b.durationMs),
    ].join('  \u00B7  ');

    return HairlineCard(
      borderColor: failed ? t.err.withValues(alpha: 0.28) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: lines.isEmpty ? null : () => setState(() => open = !isOpen),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: Hrn.target),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Icon(toolIcon(kind), size: 15, color: t.ink3),
                    const SizedBox(width: 9),
                    Text(
                      toolLabel(kind, b.name),
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: t.ink2, letterSpacing: 0),
                    ),
                    const SizedBox(width: 9),
                    Expanded(child: Mono(subject, size: 12, color: t.ink3, maxLines: 1)),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Mono(meta, size: 10.5, color: failed ? t.err : t.faint),
                    ],
                    const SizedBox(width: 8),
                    _StatusMark(state: b.state),
                  ],
                ),
              ),
            ),
          ),
          if (isOpen) ...[
            Divider(height: 1, color: t.borderFaint),
            Container(
              color: t.codeBg,
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hidden > 0 && tail)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Mono('\u2026 $hidden earlier lines', size: 11, color: t.faint),
                    ),
                  Text(
                    shown.join('\n'),
                    style: monoStyle(context, 12, failed ? t.err.withValues(alpha: 0.9) : t.codeInk),
                  ),
                  if (hidden > 0 || all && lines.length > toolPreviewLines)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, Hrn.target)),
                        onPressed: () => setState(() => all = !all),
                        child: Text(
                          all ? 'Show less' : 'Show all ${lines.length} lines',
                          style: TextStyle(fontSize: 12.5, color: t.muted),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusMark extends StatelessWidget {
  const _StatusMark({required this.state});

  final ToolState state;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return switch (state) {
      ToolState.running => Pulse(
        builder: (context, v) => SizedBox.square(
          dimension: 7,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: t.ink.withValues(alpha: 0.3 + 0.6 * v),
            ),
          ),
        ),
      ),
      ToolState.ok => Icon(Icons.check_rounded, size: 14, color: t.muted),
      ToolState.error => Icon(Icons.close_rounded, size: 14, color: t.err),
    };
  }
}

class DiffCard extends StatefulWidget {
  const DiffCard({super.key, required this.block});

  final DiffBlock block;

  @override
  State<DiffCard> createState() => _DiffCardState();
}

class _DiffCardState extends State<DiffCard> {
  bool all = false;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final b = widget.block;
    final lines = b.diff
        .split('\n')
        .where((l) => !l.startsWith('---') && !l.startsWith('+++') && !l.startsWith('diff ') && !l.startsWith('index '))
        .toList();
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }
    final added = b.added ?? lines.where((l) => l.startsWith('+')).length;
    final removed = b.removed ?? lines.where((l) => l.startsWith('-')).length;
    final limit = all ? lines.length : 14;
    final slash = b.path.replaceAll('\\', '/').lastIndexOf('/');
    final dir = slash >= 0 ? b.path.substring(0, slash + 1) : '';
    final file = slash >= 0 ? b.path.substring(slash + 1) : b.path;
    return HairlineCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Hrn.target),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(Icons.difference_outlined, size: 15, color: t.ink3),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: dir, style: monoStyle(context, 12, t.muted)),
                          TextSpan(text: file, style: monoStyle(context, 12, t.ink2)),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Mono('+$added', size: 11, color: t.diffAddInk),
                  const SizedBox(width: 6),
                  Mono('-$removed', size: 11, color: t.diffDelInk),
                  if (b.state != 'applied') ...[const SizedBox(width: 8), Mono(b.state, size: 10.5, color: t.faint)],
                ],
              ),
            ),
          ),
          Divider(height: 1, color: t.borderFaint),
          Container(
            color: t.codeBg,
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final l in lines.take(limit)) _DiffLine(l)],
            ),
          ),
          if (lines.length > 14)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, Hrn.target)),
                  onPressed: () => setState(() => all = !all),
                  child: Text(
                    all ? 'Show less' : 'Show all ${lines.length} lines',
                    style: TextStyle(fontSize: 12.5, color: t.muted),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class NoteRow extends StatelessWidget {
  const NoteRow({super.key, required this.block});

  final NoteBlock block;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: block.error ? t.diffDelBg : t.fillSubtle,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: block.error ? t.err.withValues(alpha: 0.25) : t.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(Icons.info_outline_rounded, size: 14, color: block.error ? t.err : t.ink3),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(block.message, style: TextStyle(fontSize: 13, height: 1.5, color: t.ink2)),
          ),
        ],
      ),
    );
  }
}

/// One diff row: a fixed +/- gutter, then the code soft-wrapped under itself.
class _DiffLine extends StatelessWidget {
  const _DiffLine(this.line);

  final String line;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final hunk = line.startsWith('@@');
    final add = !hunk && line.startsWith('+');
    final del = !hunk && line.startsWith('-');
    final ink = hunk
        ? t.muted
        : add
        ? t.diffAddInk
        : del
        ? t.diffDelInk
        : t.codeInk;
    final style = monoStyle(context, 12, ink);
    final marker = hunk || line.isEmpty ? '' : line[0];
    final body = hunk ? line : (line.isEmpty ? '' : line.substring(1));
    return Container(
      color: add
          ? t.diffAddBg
          : del
          ? t.diffDelBg
          : null,
      padding: const EdgeInsets.fromLTRB(8, 0, 12, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 14, child: Text(marker, style: style)),
          Expanded(child: Text(body.isEmpty ? ' ' : body, style: style)),
        ],
      ),
    );
  }
}
