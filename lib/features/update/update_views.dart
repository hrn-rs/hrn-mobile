import 'package:material_ui/material_ui.dart';

import '../../core/theme/tokens.dart';
import '../../ui/primitives.dart';
import 'update_controller.dart';

String _actionLabel(UpdateController u) => u.platform.canInstall ? 'Update' : 'View release';

String? _status(UpdateController u) => switch (u.phase) {
  UpdatePhase.checking => 'Checking GitHub...',
  UpdatePhase.downloading =>
    u.progress == null ? 'Downloading...' : 'Downloading... ${(u.progress! * 100).clamp(0, 100).round()}%',
  UpdatePhase.installing => 'Verified. Opening the installer...',
  UpdatePhase.idle => null,
};

/// One quiet card when a newer release exists; hidden per version.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.updates, this.padding = EdgeInsets.zero});

  final UpdateController? updates;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final u = updates;
    if (u == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final working = u.phase == UpdatePhase.downloading || u.phase == UpdatePhase.installing;
        if (!u.available || (!u.showBanner && !working && u.error == null)) return const SizedBox.shrink();
        final t = HrnTokens.of(context);
        final status = _status(u);
        return Padding(
          padding: padding,
          child: Surface(
            key: const ValueKey('update-banner'),
            radius: Hrn.rPanel,
            fill: t.isDark ? t.elevated : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      IconChip(Icons.system_update_alt_rounded, size: 26),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'hrn-mobile ${u.latest} is available',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: t.ink),
                        ),
                      ),
                      Mono(u.current, size: 11, color: t.faint),
                      const SizedBox(width: 6),
                    ],
                  ),
                  if (status != null || u.error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      u.error ?? status!,
                      key: const ValueKey('update-banner-status'),
                      style: TextStyle(fontSize: 12.5, height: 1.4, color: u.error != null ? t.err : t.ink3),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      HrnButton(
                        label: _actionLabel(u),
                        tone: Tone.primary,
                        height: 36,
                        busy: u.busy,
                        onPressed: u.update,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: u.busy ? null : u.dismiss,
                            child: Text('Hide for this version', style: TextStyle(fontSize: 12.5, color: t.muted)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Settings -> Updates.
class UpdatesSection extends StatelessWidget {
  const UpdatesSection({super.key, required this.updates});

  final UpdateController updates;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final u = updates;
        final status = _status(u);
        final latestWord = u.latest == null
            ? 'not checked yet'
            : u.available
            ? u.latest!
            : '${u.latest} - up to date';
        return Surface(
          radius: Hrn.rPanel,
          fill: t.isDark ? t.elevated : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Row(label: 'This app', value: u.current),
                _Row(label: 'Latest release', value: latestWord, highlight: u.available),
                _Row(label: 'Last checked', value: _ago(u.checkedAt)),
                Divider(height: 22, color: t.border),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Check for updates automatically',
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: t.ink),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Once a day, from GitHub releases. Nothing about you or your computers is sent.',
                            style: TextStyle(fontSize: 12, height: 1.4, color: t.muted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Switch(
                      key: const ValueKey('update-auto'),
                      value: u.cache.autoCheck,
                      onChanged: (v) {
                        haptic(Haptic.select);
                        u.setAutoCheck(v);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (status != null || u.error != null || u.info != null) ...[
                  Text(
                    u.error ?? status ?? u.info!,
                    key: const ValueKey('update-status'),
                    style: TextStyle(fontSize: 12.5, height: 1.45, color: u.error != null ? t.err : t.ink3),
                  ),
                  const SizedBox(height: 12),
                ],
                if (u.available) ...[
                  HrnButton(
                    key: const ValueKey('update-now'),
                    label: u.platform.canInstall ? 'Update to ${u.latest}' : 'View release',
                    tone: Tone.primary,
                    expand: true,
                    busy: u.busy,
                    onPressed: u.update,
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: [
                    Expanded(
                      child: HrnButton(
                        key: const ValueKey('update-check'),
                        label: 'Check for updates',
                        expand: true,
                        busy: u.phase == UpdatePhase.checking,
                        onPressed: u.busy ? null : u.checkNow,
                      ),
                    ),
                    if (u.available && u.platform.canInstall) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: HrnButton(label: 'View release', expand: true, onPressed: u.openRelease),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static String _ago(DateTime? at) {
    if (at == null) return 'never';
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, this.highlight = false});

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: TextStyle(fontSize: 13.5, color: t.ink2)),
          ),
          Mono(
            value,
            size: 12.5,
            color: highlight ? t.ok : t.ink3,
            weight: highlight ? FontWeight.w600 : FontWeight.w400,
          ),
        ],
      ),
    );
  }
}
