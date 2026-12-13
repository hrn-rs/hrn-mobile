import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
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

enum Tier { card, float }

/// One-pixel rim whose top edge catches light; drawn over the surface so it never shifts layout.
class RimPainter extends CustomPainter {
  const RimPainter({required this.radius, required this.top, required this.bottom});

  final double radius;
  final Color top;
  final Color bottom;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [top, bottom, bottom],
        stops: const [0, 0.35, 1],
      ).createShader(rect);
    canvas.drawRRect(RRect.fromRectAndRadius(rect.deflate(0.5), Radius.circular(radius - 0.5)), paint);
  }

  @override
  bool shouldRepaint(RimPainter old) => old.radius != radius || old.top != top || old.bottom != bottom;
}

/// Lifted surface: face, layered shadow, specular rim. [Tier.float] is for sheets over content.
class Surface extends StatelessWidget {
  const Surface({super.key, required this.child, this.tier = Tier.card, this.radius = Hrn.rCard, this.fill, this.rim});

  final Widget child;
  final Tier tier;
  final double radius;
  final Color? fill;
  final Color? rim;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill ?? (tier == Tier.float ? t.approvalBg : t.card),
        borderRadius: r,
        boxShadow: tier == Tier.float ? t.floatShadow : t.cardShadow,
      ),
      child: CustomPaint(
        foregroundPainter: RimPainter(radius: radius, top: rim ?? t.rimTop, bottom: rim ?? t.rimBottom),
        child: ClipRRect(borderRadius: r, child: child),
      ),
    );
  }
}

/// Scales to 0.97 while held. Listener only: no rebuild of the child, no gesture arena.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: widget.enabled ? (_) => _set(true) : null,
    onPointerUp: (_) => _set(false),
    onPointerCancel: (_) => _set(false),
    child: AnimatedScale(
      scale: _down ? 0.97 : 1,
      duration: Duration(milliseconds: _down ? 90 : 160),
      curve: Curves.easeOut,
      child: widget.child,
    ),
  );
}

enum Haptic { none, select, light }

void haptic(Haptic h) => switch (h) {
  Haptic.select => HapticFeedback.selectionClick(),
  Haptic.light => HapticFeedback.lightImpact(),
  Haptic.none => null,
};

enum Tone { primary, ghost, danger, quiet }

/// Solid ink for the one primary action, hairline ghost for the rest.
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
    this.radius = Hrn.rControl,
    this.feedback,
  });

  final String label;
  final VoidCallback? onPressed;
  final Tone tone;
  final bool busy;
  final Widget? icon;
  final double height;
  final bool expand;
  final double radius;
  final Haptic? feedback;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final enabled = onPressed != null && !busy;
    final (Color fill, Color ink, Color? edge) = switch (tone) {
      Tone.primary => (t.accent, t.onAccent, null),
      Tone.ghost => (t.isDark ? t.fillSubtle : t.card, t.ink2, t.borderStrong),
      Tone.danger => (t.isDark ? t.err.withValues(alpha: 0.06) : t.card, t.err, t.err.withValues(alpha: 0.38)),
      Tone.quiet => (t.fillActive, t.ink, null),
    };
    final r = BorderRadius.circular(radius);
    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy)
          SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.6, color: ink))
        else if (icon != null)
          IconTheme(
            data: IconThemeData(color: ink, size: 17),
            child: icon!,
          ),
        if (busy || icon != null) const SizedBox(width: 8),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: tone == Tone.primary ? FontWeight.w600 : FontWeight.w500,
              color: ink,
              letterSpacing: -0.1,
            ),
          ),
        ),
      ],
    );
    final primary = tone == Tone.primary;
    return Opacity(
      opacity: enabled || busy ? 1 : 0.45,
      child: Semantics(
        button: true,
        child: Pressable(
          enabled: enabled,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: fill,
              borderRadius: r,
              border: edge == null ? null : Border.all(color: edge),
              gradient: primary
                  ? LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color.lerp(fill, t.onAccent, 0.06)!, fill],
                    )
                  : null,
              boxShadow: primary || (tone == Tone.ghost && !t.isDark) ? t.cardShadow : null,
            ),
            child: Material(
              type: MaterialType.transparency,
              shape: RoundedRectangleBorder(borderRadius: r),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: enabled
                    ? () {
                        haptic(feedback ?? (primary ? Haptic.light : Haptic.select));
                        onPressed!();
                      }
                    : null,
                highlightColor: primary ? t.onAccent.withValues(alpha: 0.10) : t.fillActive,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: height, minWidth: Hrn.target),
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: content),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Square icon control with a 44 px hit area.
class HrnIconButton extends StatelessWidget {
  const HrnIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.color,
    this.size = 20,
    this.width = Hrn.target,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final Color? color;
  final double size;
  final double width;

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
          onTap: onPressed == null
              ? null
              : () {
                  haptic(Haptic.select);
                  onPressed!();
                },
          highlightColor: t.fillActive,
          child: SizedBox(
            width: width,
            height: Hrn.target,
            child: Center(
              child: IconTheme(
                data: IconThemeData(color: color ?? t.ink3, size: size),
                child: icon,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 24 px framed icon square for card headers.
class IconChip extends StatelessWidget {
  const IconChip(this.icon, {super.key, this.color, this.fill, this.edge, this.size = 24});

  final IconData icon;
  final Color? color;
  final Color? fill;
  final Color? edge;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: fill ?? (t.isDark ? t.fillActive : t.card),
        borderRadius: BorderRadius.circular(size / 4),
        border: Border.all(color: edge ?? t.border),
        boxShadow: t.isDark
            ? null
            : const [BoxShadow(color: Color.fromRGBO(15, 23, 42, 0.05), offset: Offset(0, 1), blurRadius: 1)],
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: size * 0.58, color: color ?? t.ink2),
    );
  }
}

enum PillTone { neutral, warn, ok, err, add, del }

/// Small tabular label: durations, counts, states.
class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.tone = PillTone.neutral, this.leading, this.mono = true});

  final String text;
  final PillTone tone;
  final Widget? leading;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final (Color bg, Color ink, Color edge) = switch (tone) {
      PillTone.neutral => (t.fillSubtle, t.ink3, t.border),
      PillTone.warn => (t.warn.withValues(alpha: t.isDark ? 0.10 : 0.08), t.warn, t.warn.withValues(alpha: 0.30)),
      PillTone.ok => (t.ok.withValues(alpha: 0.10), t.ok, t.ok.withValues(alpha: 0.26)),
      PillTone.err => (t.err.withValues(alpha: 0.10), t.err, t.err.withValues(alpha: 0.30)),
      PillTone.add => (t.diffAddBg, t.diffAddInk, Colors.transparent),
      PillTone.del => (t.diffDelBg, t.diffDelInk, Colors.transparent),
    };
    final style = mono
        ? monoStyle(context, 10.5, ink, weight: FontWeight.w500).copyWith(height: 1.3, fontFeatures: Hrn.tabular)
        : TextStyle(fontSize: 11.5, height: 1.3, color: ink, fontWeight: FontWeight.w600, letterSpacing: 0);
    return Container(
      padding: EdgeInsets.fromLTRB(leading == null ? 7 : 6, 2.5, 7, 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Hrn.rChip + 1),
        border: Border.all(color: edge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 5)],
          Text(text, style: style),
        ],
      ),
    );
  }
}

/// Live dot: breathing while working, amber when it needs the user, calm when idle.
class LiveDot extends StatelessWidget {
  const LiveDot({super.key, required this.state, this.size = 7});

  final LiveState state;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    Widget dot(Color c, {List<BoxShadow>? glow}) => SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(shape: BoxShape.circle, color: c, boxShadow: glow),
      ),
    );
    return switch (state) {
      LiveState.working => RepaintBoundary(
        child: Pulse(
          builder: (context, v) => dot(
            t.ink.withValues(alpha: 0.35 + 0.6 * v),
            glow: [
              BoxShadow(
                color: t.ink.withValues(alpha: 0.22 * v),
                blurRadius: 6 * v + 1,
              ),
            ],
          ),
        ),
      ),
      LiveState.approval => dot(t.warn, glow: [BoxShadow(color: t.warn.withValues(alpha: 0.45), blurRadius: 6)]),
      LiveState.error => dot(t.err),
      LiveState.offline => SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: t.muted, width: 1.2),
          ),
        ),
      ),
      LiveState.idle => dot(t.ink.withValues(alpha: 0.28)),
    };
  }
}

enum LiveState { working, approval, idle, error, offline }

LiveState liveState(MuxTab tab) {
  if (tab.needsYou) return LiveState.approval;
  return switch (tab.status) {
    TabStatus.working || TabStatus.starting => LiveState.working,
    TabStatus.error => LiveState.error,
    TabStatus.exited => LiveState.offline,
    _ => LiveState.idle,
  };
}

/// Status pill for a tab: dot plus word.
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.state, required this.word});

  final LiveState state;
  final String word;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final warn = state == LiveState.approval;
    final working = state == LiveState.working;
    return Container(
      height: 24,
      padding: const EdgeInsets.fromLTRB(8, 0, 9, 0),
      decoration: BoxDecoration(
        color: warn ? t.warn.withValues(alpha: t.isDark ? 0.10 : 0.08) : (working ? t.fillActive : t.fillSubtle),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: warn ? t.warn.withValues(alpha: 0.30) : t.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LiveDot(state: state, size: 6),
          const SizedBox(width: 6),
          Text(
            word,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.2,
              fontWeight: FontWeight.w500,
              color: warn ? t.warn : (working ? t.ink2 : t.ink3),
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
  }
}

/// Text with a slow light sweep, for live labels. Repaints only itself.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child, this.active = true});

  final Widget child;
  final bool active;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void initState() {
    super.initState();
    if (widget.active) _c.repeat();
  }

  @override
  void didUpdateWidget(covariant Shimmer old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating) _c.repeat();
    if (!widget.active && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;
    final t = HrnTokens.of(context);
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          final x = -1.6 + 3.2 * _c.value;
          return ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (rect) => LinearGradient(
              begin: Alignment(x - 0.6, 0),
              end: Alignment(x + 0.6, 0),
              colors: [Colors.transparent, t.ink.withValues(alpha: 0.85), Colors.transparent],
            ).createShader(rect),
            child: child,
          );
        },
      ),
    );
  }
}

/// Quiet copy control for code and diff blocks.
class CopyButton extends StatelessWidget {
  const CopyButton({super.key, required this.text});

  final String Function() text;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return HrnIconButton(
      icon: const Icon(Icons.copy_rounded),
      tooltip: 'Copy',
      size: 15,
      width: 36,
      color: t.muted,
      onPressed: () {
        Clipboard.setData(ClipboardData(text: text()));
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('Copied'), duration: Duration(milliseconds: 1200)));
      },
    );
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

/// Frosted chrome: blur of whatever scrolls behind, a translucent face and a specular rim.
/// Use only on the bars and the dock; every instance is a backdrop pass.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.radius = 0, this.fill, this.shadow = true, this.rim = true});

  final Widget child;
  final double radius;
  final Color? fill;
  final bool shadow;
  final bool rim;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final r = BorderRadius.circular(radius);
    Widget body = ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: ColoredBox(color: fill ?? t.glassRaised, child: child),
      ),
    );
    if (rim) {
      body = CustomPaint(
        foregroundPainter: RimPainter(radius: radius, top: t.rimTop, bottom: t.rimBottom),
        child: body,
      );
    }
    if (!shadow) return body;
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: r, boxShadow: t.floatShadow),
      child: body,
    );
  }
}
