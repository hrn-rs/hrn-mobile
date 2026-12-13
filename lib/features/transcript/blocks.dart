import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/tokens.dart';
import '../../ui/markdown_view.dart';
import '../../ui/primitives.dart';
import 'transcript_model.dart';

const toolPreviewLines = 10;
const _motion = Duration(milliseconds: 220);

/// Flush-left user turn: label row, then the prompt on a lifted card.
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
    final took = (turn.state == TurnState.done && turn.endedMs != null && turn.startedMs != null)
        ? (turn.endedMs! > turn.startedMs! ? duration(turn.endedMs! - turn.startedMs!) : '')
        : '';
    final text = turn.userText.trim();
    final long = text.length > 600 || '\n'.allMatches(text).length > 7;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2),
          child: SizedBox(
            height: 24,
            child: Row(
              children: [
                Text(
                  'You',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.ink2, letterSpacing: 0),
                ),
                const SizedBox(width: 8),
                Text(
                  clock(turn.startedMs ?? 0),
                  style: monoStyle(context, 10.5, t.faint).copyWith(fontFeatures: Hrn.tabular),
                ),
                const Spacer(),
                if (turn.model != null) ...[
                  Flexible(child: Mono(turn.model!, size: 10.5, color: t.faint, maxLines: 1)),
                  const SizedBox(width: 8),
                ],
                if (turn.state == TurnState.running)
                  const Pill('running', leading: LiveDot(state: LiveState.working, size: 5))
                else if (turn.state == TurnState.error)
                  const Pill('failed', tone: PillTone.err)
                else if (took.isNotEmpty)
                  Pill(took),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Surface(
          radius: Hrn.rPrompt,
          child: InkWell(
            onTap: long ? () => setState(() => open = !open) : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    text,
                    maxLines: long && !open ? 7 : null,
                    overflow: long && !open ? TextOverflow.fade : null,
                    style: TextStyle(fontSize: 15, height: 1.55, color: t.ink, letterSpacing: -0.05),
                  ),
                  if (long) ...[
                    const SizedBox(height: 6),
                    Text(open ? 'Show less' : 'Show more', style: TextStyle(fontSize: 12.5, color: t.muted)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Ring with a core: the reasoning glyph. The core breathes while the model thinks.
class _ThoughtGlyph extends StatelessWidget {
  const _ThoughtGlyph({required this.live});

  final bool live;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    Widget glyph(double v) => Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: live ? t.ink3 : t.muted, width: 1.3),
      ),
      alignment: Alignment.center,
      child: SizedBox.square(
        dimension: 4,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: live ? t.ink.withValues(alpha: 0.35 + 0.6 * v) : t.muted,
          ),
        ),
      ),
    );
    return live ? RepaintBoundary(child: Pulse(builder: (context, v) => glyph(v))) : glyph(1);
  }
}

/// Reasoning disclosure: a header row, the text behind a rounded rail.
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
          onTap: hasText
              ? () {
                  haptic(Haptic.select);
                  setState(() => open = !isOpen);
                }
              : null,
          borderRadius: BorderRadius.circular(Hrn.rControl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Hrn.target),
            child: Row(
              children: [
                const SizedBox(width: 1),
                _ThoughtGlyph(live: b.live),
                const SizedBox(width: 9),
                Shimmer(
                  active: b.live,
                  child: Text(
                    label,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: t.ink3, letterSpacing: 0),
                  ),
                ),
                if (hasText) ...[
                  const SizedBox(width: 3),
                  AnimatedRotation(
                    turns: isOpen ? 0 : -0.25,
                    duration: _motion,
                    curve: Curves.easeOutCubic,
                    child: Icon(Icons.expand_more_rounded, size: 16, color: t.faint),
                  ),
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
        ClipRect(
          child: AnimatedSize(
            duration: _motion,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            child: isOpen
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Stack(
                      children: [
                        Positioned(
                          left: 7,
                          top: 3,
                          bottom: 3,
                          child: Container(
                            width: 1.5,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(1),
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [t.borderStrong, t.reasoningRule],
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(left: 24, right: 4),
                          child: Text(
                            b.text.trim(),
                            style: TextStyle(fontSize: 13.5, height: 1.6, color: t.reasoningInk, letterSpacing: 0),
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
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

/// Card header strip: framed icon, title, then trailing marks. Hairline below when a body follows.
class _CardHeader extends StatelessWidget {
  const _CardHeader({required this.icon, required this.title, required this.trailing, this.onTap, this.iconColor});

  final IconData icon;
  final Widget title;
  final List<Widget> trailing;
  final VoidCallback? onTap;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return Material(
      color: t.cardHeader,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                haptic(Haptic.select);
                onTap!();
              },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Hrn.target),
          child: Padding(
            padding: EdgeInsets.fromLTRB(10, 0, trailing.isNotEmpty && trailing.last is CopyButton ? 2 : 12, 0),
            child: Row(
              children: [
                IconChip(icon, color: iconColor),
                const SizedBox(width: 10),
                Expanded(child: title),
                ...trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.state});

  final ToolState state;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    Widget ring(Color c, IconData i) => Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: c.withValues(alpha: 0.12),
        border: Border.all(color: c.withValues(alpha: 0.28)),
      ),
      alignment: Alignment.center,
      child: Icon(i, size: 11, color: c),
    );
    return switch (state) {
      ToolState.running => const SizedBox(
        width: 18,
        child: Center(child: LiveDot(state: LiveState.working)),
      ),
      ToolState.ok => ring(t.ok, Icons.check_rounded),
      ToolState.error => ring(t.err, Icons.close_rounded),
    };
  }
}

/// Recessed code well: one shade below the card, with a soft inner top edge.
class _Well extends StatelessWidget {
  const _Well({required this.child, this.padding = const EdgeInsets.fromLTRB(12, 10, 12, 11)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.well,
        border: Border(top: BorderSide(color: t.border)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, 0.06, 1],
          colors: [t.isDark ? const Color(0xFF060709) : const Color(0xFFF1F2F5), t.well, t.well],
        ),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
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
    final output = b.output.trimRight();
    final lines = output.isEmpty ? const <String>[] : output.split('\n');
    final isOpen = lines.isNotEmpty && (open ?? true);
    final tail = b.state != ToolState.ok;
    var shown = lines;
    var hidden = 0;
    if (!all && lines.length > toolPreviewLines) {
      hidden = lines.length - toolPreviewLines;
      shown = tail ? lines.sublist(hidden) : lines.sublist(0, toolPreviewLines);
    }
    final exit = b.exitCode != null && b.exitCode != 0;

    return Surface(
      rim: failed ? t.err.withValues(alpha: 0.30) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            icon: toolIcon(kind),
            iconColor: failed ? t.err : null,
            onTap: lines.isEmpty ? null : () => setState(() => open = !isOpen),
            title: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: toolLabel(kind, b.name),
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.ink, letterSpacing: -0.1),
                  ),
                  const TextSpan(text: '  '),
                  TextSpan(text: subject, style: monoStyle(context, 12, t.ink3)),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: [
              if (exit) ...[const SizedBox(width: 6), Pill('exit ${b.exitCode}', tone: PillTone.err)],
              if (b.durationMs != null) ...[const SizedBox(width: 6), Pill(duration(b.durationMs))],
              const SizedBox(width: 8),
              _Badge(state: b.state),
              if (isOpen) ...[const SizedBox(width: 4), CopyButton(text: () => output)],
            ],
          ),
          ClipRect(
            child: AnimatedSize(
              duration: _motion,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: !isOpen
                  ? const SizedBox(width: double.infinity)
                  : _Well(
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
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, Hrn.target),
                                ),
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
            ),
          ),
        ],
      ),
    );
  }
}

/// One parsed diff row. [number] is the old line for removals, the new line otherwise.
class DiffRow {
  const DiffRow(this.kind, this.text, [this.number]);

  final DiffKind kind;
  final String text;
  final int? number;
}

enum DiffKind { hunk, add, del, context }

final _hunkRe = RegExp(r'^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@');

List<DiffRow> parseDiff(String diff) {
  final out = <DiffRow>[];
  var oldNo = 0;
  var newNo = 0;
  for (final l in diff.split('\n')) {
    if (l.startsWith('---') || l.startsWith('+++') || l.startsWith('diff ') || l.startsWith('index ')) continue;
    if (l.startsWith('@@')) {
      final m = _hunkRe.firstMatch(l);
      if (m != null) {
        oldNo = int.parse(m.group(1)!);
        newNo = int.parse(m.group(2)!);
      }
      out.add(DiffRow(DiffKind.hunk, l));
    } else if (l.startsWith('+')) {
      out.add(DiffRow(DiffKind.add, l.substring(1), newNo > 0 ? newNo++ : null));
    } else if (l.startsWith('-')) {
      out.add(DiffRow(DiffKind.del, l.substring(1), oldNo > 0 ? oldNo++ : null));
    } else {
      final body = l.startsWith(' ') ? l.substring(1) : l;
      out.add(DiffRow(DiffKind.context, body, newNo > 0 ? newNo : null));
      if (newNo > 0) newNo++;
      if (oldNo > 0) oldNo++;
    }
  }
  while (out.isNotEmpty && out.last.kind == DiffKind.context && out.last.text.trim().isEmpty) {
    out.removeLast();
  }
  return out;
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
    final rows = parseDiff(b.diff);
    final added = b.added ?? rows.where((r) => r.kind == DiffKind.add).length;
    final removed = b.removed ?? rows.where((r) => r.kind == DiffKind.del).length;
    final limit = all ? rows.length : 14;
    final slash = b.path.replaceAll('\\', '/').lastIndexOf('/');
    final dir = slash >= 0 ? b.path.substring(0, slash + 1) : '';
    final file = slash >= 0 ? b.path.substring(slash + 1) : b.path;
    var widest = 1;
    for (final r in rows) {
      if (r.number != null) widest = '${r.number}'.length > widest ? '${r.number}'.length : widest;
    }
    final gutter = 10 + widest * 7.0;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            icon: Icons.difference_outlined,
            title: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: dir, style: monoStyle(context, 12, t.muted)),
                  TextSpan(
                    text: file,
                    style: monoStyle(context, 12, t.ink, weight: FontWeight.w600),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: [
              const SizedBox(width: 8),
              _DiffStat(added: added, removed: removed),
              if (b.state != 'applied') ...[const SizedBox(width: 6), Pill(b.state)],
              const SizedBox(width: 2),
              CopyButton(text: () => b.diff),
            ],
          ),
          _Well(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final r in rows.take(limit)) _DiffLine(r, gutter: gutter)],
            ),
          ),
          if (rows.length > 14)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, Hrn.target)),
                  onPressed: () => setState(() => all = !all),
                  child: Text(
                    all ? 'Show less' : 'Show all ${rows.length} lines',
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

/// `+5 -3` as one split pill.
class _DiffStat extends StatelessWidget {
  const _DiffStat({required this.added, required this.removed});

  final int added;
  final int removed;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    TextStyle s(Color c) =>
        monoStyle(context, 10.5, c, weight: FontWeight.w600).copyWith(height: 1.3, fontFeatures: Hrn.tabular);
    return ClipRRect(
      borderRadius: BorderRadius.circular(Hrn.rChip + 1),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            color: t.diffAddBg,
            padding: const EdgeInsets.fromLTRB(7, 2.5, 5, 2.5),
            child: Text('+$added', style: s(t.diffAddInk)),
          ),
          Container(
            color: t.diffDelBg,
            padding: const EdgeInsets.fromLTRB(5, 2.5, 7, 2.5),
            child: Text('-$removed', style: s(t.diffDelInk)),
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
    return Surface(
      fill: block.error ? Color.alphaBlend(t.diffDelBg, t.card) : null,
      rim: block.error ? t.err.withValues(alpha: 0.28) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconChip(Icons.info_outline_rounded, color: block.error ? t.err : t.ink3, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text(block.message, style: TextStyle(fontSize: 13, height: 1.5, color: t.ink2)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One diff row: number and sign gutter, a hairline, then the code soft-wrapped under itself.
class _DiffLine extends StatelessWidget {
  const _DiffLine(this.row, {required this.gutter});

  final DiffRow row;
  final double gutter;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final r = row;
    if (r.kind == DiffKind.hunk) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        color: t.fillSubtle,
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
        child: Text(r.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: monoStyle(context, 11, t.muted)),
      );
    }
    final add = r.kind == DiffKind.add;
    final del = r.kind == DiffKind.del;
    final ink = add
        ? t.diffAddInk
        : del
        ? t.diffDelInk
        : t.codeInk;
    final dim = add
        ? t.diffAddInk.withValues(alpha: 0.65)
        : del
        ? t.diffDelInk.withValues(alpha: 0.65)
        : t.faint;
    final num = monoStyle(context, 11, dim).copyWith(fontFeatures: Hrn.tabular, height: 12 * 1.55 / 11);
    return Container(
      color: add
          ? t.diffAddBg
          : del
          ? t.diffDelBg
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: gutter,
            child: Text(r.number == null ? '' : '${r.number}', textAlign: TextAlign.right, style: num),
          ),
          SizedBox(
            width: 16,
            child: Text(add ? '+' : (del ? '-' : ''), textAlign: TextAlign.center, style: num),
          ),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: add || del ? ink.withValues(alpha: 0.22) : t.border)),
              ),
              padding: const EdgeInsets.fromLTRB(9, 0, 12, 0),
              child: Text(r.text.isEmpty ? ' ' : r.text, style: monoStyle(context, 12, ink)),
            ),
          ),
        ],
      ),
    );
  }
}
