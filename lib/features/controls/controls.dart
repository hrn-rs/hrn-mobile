import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/theme/tokens.dart';
import '../../ui/primitives.dart';

/// Sticky approval card above the composer: a top rim that drains toward the deadline,
/// the tool, the command in an inset well, then Allow once / Always / Deny.
class ApprovalCard extends StatefulWidget {
  const ApprovalCard({
    super.key,
    required this.request,
    required this.onApprove,
    required this.onAlways,
    required this.onDeny,
    this.busy = '',
    this.canControl = true,
  });

  final ApprovalRequest request;
  final VoidCallback onApprove;
  final VoidCallback onAlways;
  final VoidCallback onDeny;
  final String busy;
  final bool canControl;

  @override
  State<ApprovalCard> createState() => _ApprovalCardState();
}

class _ApprovalCardState extends State<ApprovalCard> {
  late final int seenMs = DateTime.now().millisecondsSinceEpoch;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    if (widget.request.expiresAtMs != null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final r = widget.request;
    double? fraction;
    if (r.expiresAtMs != null) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final total = (r.expiresAtMs! - seenMs).clamp(1, 1 << 40);
      fraction = ((r.expiresAtMs! - now) / total).clamp(0.0, 1.0);
    }
    final targets = r.targets.join('  \u00B7  ');
    final colon = r.toolName.indexOf(':');
    final tool = colon > 0 ? r.toolName.substring(0, colon).trim() : r.toolName;
    const radius = 20.0;
    const pad = 12.0;
    final inner = BorderRadius.circular(Hrn.inner(radius, pad));
    return Glass(
      radius: radius,
      fill: t.isDark ? t.glassRaised : t.approvalBg.withValues(alpha: 0.90),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: fraction ?? 1,
              child: Container(
                height: 2,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      t.warn.withValues(alpha: 0.0),
                      t.warn.withValues(alpha: fraction == null ? 0.55 : 0.3 + 0.5 * fraction),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(pad, 10, pad, pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 28,
                  child: Row(
                    children: [
                      IconChip(
                        Icons.shield_outlined,
                        color: t.warn,
                        fill: t.warn.withValues(alpha: t.isDark ? 0.10 : 0.08),
                        edge: t.warn.withValues(alpha: 0.30),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Mono(tool, size: 13, color: t.ink, maxLines: 1, weight: FontWeight.w600),
                      ),
                      if (r.tier != null) ...[const SizedBox(width: 8), Pill(r.tier!.toLowerCase())],
                      const Spacer(),
                      const Pill(
                        'needs approval',
                        tone: PillTone.warn,
                        mono: false,
                        leading: LiveDot(state: LiveState.approval, size: 5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
                  decoration: BoxDecoration(
                    color: t.well,
                    borderRadius: inner,
                    border: Border.all(color: t.border),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('\u203A', style: monoStyle(context, 13, t.faint, weight: FontWeight.w600)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              r.summary,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: monoStyle(context, 12.5, t.ink).copyWith(height: 1.5),
                            ),
                            if (targets.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Mono(targets, size: 11, color: t.muted, maxLines: 2),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (r.reason != null) ...[
                  const SizedBox(height: 8),
                  Text(r.reason!, style: TextStyle(fontSize: 12.5, color: t.ink3, height: 1.45)),
                ],
                const SizedBox(height: pad),
                if (!widget.canControl)
                  Text('This phone can watch but not approve.', style: TextStyle(fontSize: 12.5, color: t.muted))
                else
                  Row(
                    children: [
                      Expanded(
                        flex: 5,
                        child: HrnButton(
                          label: 'Allow once',
                          tone: Tone.primary,
                          expand: true,
                          radius: Hrn.inner(radius, pad),
                          busy: widget.busy == 'approve',
                          onPressed: widget.busy.isEmpty ? widget.onApprove : null,
                        ),
                      ),
                      if (r.alwaysScope != null) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 4,
                          child: HrnButton(
                            label: 'Always',
                            expand: true,
                            radius: Hrn.inner(radius, pad),
                            busy: widget.busy == 'always',
                            onPressed: widget.busy.isEmpty ? widget.onAlways : null,
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 4,
                        child: HrnButton(
                          label: 'Deny',
                          tone: Tone.danger,
                          expand: true,
                          radius: Hrn.inner(radius, pad),
                          feedback: Haptic.light,
                          busy: widget.busy == 'deny',
                          onPressed: widget.busy.isEmpty ? widget.onDeny : null,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A prompt waiting for the running turn, under the last turn.
class QueuedCard extends StatelessWidget {
  const QueuedCard({
    super.key,
    required this.prompt,
    required this.onSteer,
    required this.onCancel,
    this.canSteer = true,
    this.busy = '',
  });

  final QueuedPrompt prompt;
  final VoidCallback onSteer;
  final VoidCallback onCancel;
  final bool canSteer;
  final String busy;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final steering = prompt.steer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2),
          child: SizedBox(
            height: 24,
            child: Row(
              children: [
                Pulse(
                  active: steering,
                  builder: (context, v) => Icon(
                    Icons.schedule_rounded,
                    size: 14,
                    color: steering ? t.ink.withValues(alpha: 0.45 + 0.55 * v) : t.ink3,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  steering ? 'Steering' : 'Queued',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: steering ? t.ink2 : t.ink3),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Mono(
                    steering ? 'interrupting the turn' : 'sends when the turn ends',
                    size: 10.5,
                    color: t.faint,
                    maxLines: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Surface(
          radius: Hrn.rPrompt,
          fill: t.isDark ? null : t.card,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                child: Text(
                  prompt.prompt,
                  maxLines: 8,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14.5, height: 1.5, color: t.ink2, letterSpacing: -0.05),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: t.cardHeader,
                  border: Border(top: BorderSide(color: t.borderFaint)),
                ),
                padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: busy.isEmpty
                          ? () {
                              haptic(Haptic.select);
                              onCancel();
                            }
                          : null,
                      child: Text('Cancel', style: TextStyle(fontSize: 13.5, color: t.ink3)),
                    ),
                    if (canSteer && !steering) ...[
                      const SizedBox(width: 4),
                      HrnButton(
                        label: 'Steer now',
                        tone: Tone.quiet,
                        height: 36,
                        radius: Hrn.inner(Hrn.rPrompt, 6),
                        icon: const Icon(Icons.subdirectory_arrow_right_rounded),
                        busy: busy == 'steer:${prompt.id}',
                        onPressed: busy.isEmpty ? onSteer : null,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Composer: frosted field, square send. While the agent works the send queues and a Stop
/// control sits beside it.
class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.onSend,
    required this.onStop,
    required this.working,
    this.enabled = true,
    this.stopping = false,
    this.hint,
  });

  final Future<bool> Function(String text) onSend;
  final VoidCallback onStop;
  final bool working;
  final bool enabled;
  final bool stopping;
  final String? hint;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final _c = TextEditingController();
  final _focus = FocusNode();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _c.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _c.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    final ok = await widget.onSend(text);
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) _c.clear();
  }

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final hasText = _c.text.trim().isNotEmpty;
    const pad = 6.0;
    final inner = Hrn.inner(Hrn.rDock, pad);
    return Glass(
      radius: Hrn.rDock,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, pad, pad, pad),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                controller: _c,
                focusNode: _focus,
                enabled: widget.enabled,
                minLines: 1,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                style: TextStyle(fontSize: 15, height: 1.45, color: t.ink, letterSpacing: -0.05),
                decoration: InputDecoration(
                  hintText:
                      widget.hint ?? (widget.working ? 'Queue a prompt for after this turn' : 'Message the agent'),
                  hintStyle: TextStyle(fontSize: 15, color: t.muted, letterSpacing: -0.05),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 11),
                ),
                onSubmitted: (_) => _send(),
              ),
            ),
            if (widget.working) ...[
              _SquareButton(
                tooltip: 'Stop',
                radius: inner,
                onTap: widget.stopping ? null : widget.onStop,
                fill: t.fillSubtle,
                edge: t.borderStrong,
                child: widget.stopping
                    ? SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: t.ink2))
                    : Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(color: t.ink, borderRadius: BorderRadius.circular(2.5)),
                      ),
              ),
              const SizedBox(width: 6),
            ],
            _SquareButton(
              tooltip: widget.working ? 'Queue' : 'Send',
              radius: inner,
              onTap: hasText && widget.enabled && !_sending ? _send : null,
              fill: hasText ? t.accent : t.fillActive,
              lifted: hasText,
              child: _sending
                  ? SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 1.6, color: t.onAccent),
                    )
                  : Icon(
                      widget.working ? Icons.playlist_add_rounded : Icons.arrow_upward_rounded,
                      size: 19,
                      color: hasText ? t.onAccent : t.faint,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SquareButton extends StatelessWidget {
  const _SquareButton({
    required this.tooltip,
    required this.onTap,
    required this.fill,
    required this.child,
    required this.radius,
    this.edge,
    this.lifted = false,
  });

  final String tooltip;
  final VoidCallback? onTap;
  final Color fill;
  final Color? edge;
  final Widget child;
  final double radius;
  final bool lifted;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final r = BorderRadius.circular(radius);
    return Semantics(
      button: true,
      label: tooltip,
      child: Pressable(
        enabled: onTap != null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: r,
            border: edge == null ? null : Border.all(color: edge!),
            boxShadow: lifted ? t.cardShadow : null,
          ),
          child: Material(
            type: MaterialType.transparency,
            shape: RoundedRectangleBorder(borderRadius: r),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap == null
                  ? null
                  : () {
                      haptic(Haptic.light);
                      onTap!();
                    },
              child: SizedBox.square(
                dimension: Hrn.target,
                child: Center(child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
