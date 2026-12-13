import 'package:material_ui/material_ui.dart';

import '../core/api/models.dart';
import '../core/theme/tokens.dart';

TextStyle monoStyle(BuildContext context, double size, Color color, {FontWeight weight = FontWeight.w400}) =>
    TextStyle(fontFamily: Hrn.mono, fontSize: size, color: color, height: 1.55, fontWeight: weight, letterSpacing: 0);

class Mono extends StatelessWidget {
  const Mono(this.text, {super.key, this.size = 11, this.color, this.maxLines, this.weight = FontWeight.w400});

  final String text;
  final double size;
  final Color? color;
  final int? maxLines;
  final FontWeight weight;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
    style: monoStyle(context, size, color ?? HrnTokens.of(context).muted, weight: weight),
  );
}

/// Hairline card: the desk's tool/diff container.
class HairlineCard extends StatelessWidget {
  const HairlineCard({super.key, required this.child, this.borderColor, this.fill, this.radius = Hrn.rCard});

  final Widget child;
  final Color? borderColor;
  final Color? fill;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill ?? t.fillSubtle,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? t.border),
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(radius - 0.5), child: child),
    );
  }
}

enum Tone { primary, ghost, danger, quiet }

/// Flat control: solid ink for the one primary action, hairline ghost for the rest.
class HrnButton extends StatelessWidget {
  const HrnButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.tone = Tone.ghost,
    this.busy = false,
    this.icon,
    this.height = Hrn.target,
    this.expand = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final Tone tone;
  final bool busy;
  final Widget? icon;
  final double height;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final enabled = onPressed != null && !busy;
    final (Color fill, Color ink, Color? edge) = switch (tone) {
      Tone.primary => (t.accent, t.onAccent, null),
      Tone.ghost => (Colors.transparent, t.ink2, t.borderStrong),
      Tone.danger => (Colors.transparent, t.err, t.err.withValues(alpha: 0.35)),
      Tone.quiet => (t.fillActive, t.ink, null),
    };
    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy)
          SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.6, color: ink))
        else if (icon != null)
          IconTheme(
            data: IconThemeData(color: ink, size: 16),
            child: icon!,
          ),
        if (busy || icon != null) const SizedBox(width: 8),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: ink, letterSpacing: 0),
          ),
        ),
      ],
    );
    return Opacity(
      opacity: enabled || busy ? 1 : 0.45,
      child: Semantics(
        button: true,
        child: Material(
          color: fill,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Hrn.rControl),
            side: edge == null ? BorderSide.none : BorderSide(color: edge),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            highlightColor: tone == Tone.primary ? t.onAccent.withValues(alpha: 0.10) : t.fillActive,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height, minWidth: Hrn.target),
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: content),
            ),
          ),
        ),
      ),
    );
  }
}

/// Square icon control with a 44 px hit area.
class HrnIconButton extends StatelessWidget {
  const HrnIconButton({super.key, required this.icon, required this.onPressed, required this.tooltip, this.color});

  final Widget icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return Semantics(
      button: true,
      label: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Hrn.rControl)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          highlightColor: t.fillActive,
          child: SizedBox.square(
            dimension: Hrn.target,
            child: Center(
              child: IconTheme(
                data: IconThemeData(color: color ?? t.ink3, size: 20),
                child: icon,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Desk status dot: hollow ring for needs-you, bright for working, dim for idle.
class StatusDot extends StatelessWidget {
  const StatusDot(this.tab, {super.key, this.pulse = 1});

  final MuxTab tab;
  final double pulse;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final base = t.ink;
    BoxDecoration d;
    if (tab.needsYou) {
      d = BoxDecoration(shape: BoxShape.circle, color: t.warn);
    } else {
      d = switch (tab.status) {
        TabStatus.working => BoxDecoration(
          shape: BoxShape.circle,
          color: base.withValues(alpha: 0.35 + 0.55 * pulse),
        ),
        TabStatus.starting => BoxDecoration(shape: BoxShape.circle, color: base.withValues(alpha: 0.5)),
        TabStatus.idle => BoxDecoration(shape: BoxShape.circle, color: base.withValues(alpha: 0.22)),
        TabStatus.error => BoxDecoration(shape: BoxShape.circle, color: t.err),
        _ => BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: base.withValues(alpha: 0.2)),
        ),
      };
    }
    return SizedBox.square(dimension: 7, child: DecoratedBox(decoration: d));
  }
}

String statusWord(MuxTab tab) {
  if (tab.attention == 'approval' || tab.pendingApprovals > 0) return 'needs approval';
  if (tab.needsYou) return 'needs you';
  return switch (tab.status) {
    TabStatus.working => 'working',
    TabStatus.starting => 'starting',
    TabStatus.idle => 'idle',
    TabStatus.exited => 'exited',
    TabStatus.error => 'error',
    _ => '',
  };
}

/// Repeating 0..1..0 value for "live" marks, shared so dots pulse in step.
class Pulse extends StatefulWidget {
  const Pulse({super.key, required this.builder, this.active = true});

  final Widget Function(BuildContext context, double value) builder;
  final bool active;

  @override
  State<Pulse> createState() => _PulseState();
}

class _PulseState extends State<Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void initState() {
    super.initState();
    if (widget.active) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant Pulse old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating) _c.repeat(reverse: true);
    if (!widget.active && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.active
      ? AnimatedBuilder(
          animation: _c,
          builder: (context, _) => widget.builder(context, Curves.easeInOut.transform(_c.value)),
        )
      : widget.builder(context, 1);
}

String clock(int ms) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.hour)}:${two(d.minute)}';
}

String duration(int? ms) {
  if (ms == null) return '';
  if (ms < 1000) return '${ms}ms';
  final s = ms / 1000;
  if (s < 60) return s < 10 ? '${s.toStringAsFixed(1)}s' : '${s.round()}s';
  final m = s ~/ 60;
  return '${m}m ${(s % 60).round()}s';
}
