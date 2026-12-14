import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/api/models.dart';
import '../../core/theme/tokens.dart';
import '../../ui/mark.dart';
import '../../ui/primitives.dart';
import '../settings/settings_screen.dart';
import '../update/update_views.dart';
import 'fleet_controller.dart';

class FleetDrawer extends StatelessWidget {
  const FleetDrawer({
    super.key,
    required this.app,
    required this.selected,
    required this.onSelect,
    required this.onAddHost,
  });

  final AppState app;
  final String? selected;
  final ValueChanged<String> onSelect;
  final VoidCallback onAddHost;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final fleet = app.fleet;
    final width = (MediaQuery.sizeOf(context).width * 0.86).clamp(280.0, 360.0);
    return Drawer(
      width: width,
      child: SafeArea(
        child: fleet == null
            ? const SizedBox.shrink()
            : ListenableBuilder(
                listenable: fleet,
                builder: (context, _) {
                  final rows = <Widget>[];
                  for (final w in fleet.workspaces) {
                    final tabs = _ordered(fleet.tabsOf(w.id));
                    rows.add(_WorkspaceHeader(name: w.name, branch: w.gitBranch, count: tabs.length));
                    for (final tab in tabs) {
                      rows.add(_TabRow(tab: tab, selected: tab.id == selected, onTap: () => onSelect(tab.id)));
                    }
                    rows.add(const SizedBox(height: 14));
                  }
                  final loose = _ordered(fleet.looseTabs);
                  if (loose.isNotEmpty) {
                    rows.add(const _WorkspaceHeader(name: 'Other tabs'));
                    for (final tab in loose) {
                      rows.add(_TabRow(tab: tab, selected: tab.id == selected, onTap: () => onSelect(tab.id)));
                    }
                  }
                  if (fleet.loaded && rows.isEmpty) {
                    rows.add(
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'No tabs on this host yet. Open one in hrn-desk or with hrn mux.',
                          style: TextStyle(fontSize: 13, height: 1.5, color: t.muted),
                        ),
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _HostHeader(app: app, fleet: fleet, onAddHost: onAddHost),
                      Expanded(
                        child: ListView(padding: const EdgeInsets.fromLTRB(10, 4, 10, 16), children: rows),
                      ),
                      UpdateBanner(updates: app.updates, padding: const EdgeInsets.fromLTRB(10, 0, 10, 10)),
                      _ThemeFooter(app: app),
                    ],
                  );
                },
              ),
      ),
    );
  }

  /// Tabs that need the user first, then working, then the rest, keeping index order inside.
  static List<MuxTab> _ordered(List<MuxTab> tabs) {
    int rank(MuxTab t) => t.needsYou ? 0 : (t.status == TabStatus.working ? 1 : 2);
    return [...tabs]..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.index.compareTo(b.index);
    });
  }
}

class _HostHeader extends StatelessWidget {
  const _HostHeader({required this.app, required this.fleet, required this.onAddHost});

  final AppState app;
  final FleetController fleet;
  final VoidCallback onAddHost;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final h = app.host;
    final word = app.connectionWord;
    final live = word.isEmpty ? fleet.streamState.name == 'live' : app.connection!.tunnel != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      child: Surface(
        radius: Hrn.rPanel,
        fill: t.isDark ? t.elevated : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 2, 10),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: t.isDark ? t.fillActive : t.surface,
                  borderRadius: BorderRadius.circular(Hrn.inner(Hrn.rPanel, 10)),
                  border: Border.all(color: t.border),
                ),
                alignment: Alignment.center,
                child: HrnMark(size: 20, hole: t.isDark ? const Color(0xFF1A1C22) : t.surface),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'hrn',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: t.ink,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(child: Pill(h?.name ?? 'no host')),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        SizedBox.square(
                          dimension: 6,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: live ? t.ok : null,
                              border: live ? null : Border.all(color: t.muted),
                              boxShadow: live ? [BoxShadow(color: t.ok.withValues(alpha: 0.5), blurRadius: 5)] : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Mono(
                            [
                              if (word.isNotEmpty)
                                word
                              else
                                live
                                    ? 'connected'
                                    : (fleet.streamState.name == 'offline' ? 'reconnecting' : 'connecting'),
                              if (h != null && h.version.isNotEmpty) 'v${h.version}',
                              if (h != null) h.role.name,
                            ].join('  \u00B7  '),
                            size: 10.5,
                            color: t.muted,
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              HrnIconButton(
                key: const ValueKey('open-settings'),
                icon: const Icon(Icons.settings_outlined),
                tooltip: 'Settings',
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsScreen(updates: app.updates))),
              ),
              HrnIconButton(
                icon: const Icon(Icons.unfold_more_rounded),
                tooltip: 'Hosts',
                onPressed: () => _hosts(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _hosts(BuildContext context) {
    final t = HrnTokens.of(context);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: false,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Text('Hosts', style: TextStyle(fontSize: 12, color: t.muted)),
              ),
              for (final h in app.hosts)
                _SheetRow(
                  title: h.name,
                  subtitle: h.base,
                  active: h.id == app.host?.id,
                  onTap: () {
                    Navigator.pop(sheet);
                    app.switchTo(h.id);
                  },
                  onForget: () {
                    Navigator.pop(sheet);
                    app.forget(h.id);
                  },
                ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: HrnButton(
                  label: 'Pair another host',
                  expand: true,
                  icon: const Icon(Icons.add_rounded),
                  onPressed: () {
                    Navigator.pop(sheet);
                    onAddHost();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({
    required this.title,
    required this.subtitle,
    required this.active,
    required this.onTap,
    required this.onForget,
  });

  final String title;
  final String subtitle;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onForget;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return Material(
      color: active ? t.fillActive : Colors.transparent,
      borderRadius: BorderRadius.circular(Hrn.rControl),
      child: InkWell(
        borderRadius: BorderRadius.circular(Hrn.rControl),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(fontSize: 14, color: t.ink)),
                    Mono(subtitle, size: 11, color: t.muted, maxLines: 1),
                  ],
                ),
              ),
              TextButton(
                onPressed: onForget,
                child: Text('Forget', style: TextStyle(fontSize: 13, color: t.err)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceHeader extends StatelessWidget {
  const _WorkspaceHeader({required this.name, this.branch, this.count});

  final String name;
  final String? branch;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    name.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: t.ink3, letterSpacing: 0.9),
                  ),
                ),
                if (branch != null) ...[
                  const SizedBox(width: 8),
                  Flexible(child: Mono(branch!, size: 10.5, color: t.faint, maxLines: 1)),
                ],
                const SizedBox(width: 10),
                Expanded(child: Container(height: 1, color: t.borderFaint)),
              ],
            ),
          ),
          if (count != null) ...[const SizedBox(width: 8), Pill('$count')],
        ],
      ),
    );
  }
}

class _TabRow extends StatelessWidget {
  const _TabRow({required this.tab, required this.selected, required this.onTap});

  final MuxTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final word = statusWord(tab);
    final state = liveState(tab);
    final pill = state == LiveState.approval || state == LiveState.working;
    final sub = [tab.driver, if (tab.queued.isNotEmpty) '${tab.queued.length} queued'].join('  \u00B7  ');
    final r = BorderRadius.circular(Hrn.rCard + 2);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
        child: Row(
          children: [
            SizedBox(
              width: 12,
              child: Center(child: LiveDot(state: state)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tab.title.isEmpty ? tab.id : tab.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected ? t.ink : t.ink2,
                      letterSpacing: -0.1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Mono(sub, size: 10.5, color: t.faint, maxLines: 1),
                ],
              ),
            ),
            if (word.isNotEmpty) ...[
              const SizedBox(width: 8),
              if (pill)
                StatusPill(state: state, word: word)
              else
                Text(word, style: TextStyle(fontSize: 11.5, color: t.faint)),
            ],
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Pressable(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: selected ? (t.isDark ? t.elevated : t.card) : Colors.transparent,
            borderRadius: r,
            boxShadow: selected ? t.cardShadow : const [],
          ),
          foregroundDecoration: selected
              ? BoxDecoration(
                  borderRadius: r,
                  border: Border.all(color: t.isDark ? t.borderStrong : t.border),
                )
              : null,
          child: Stack(
            children: [
              Material(
                type: MaterialType.transparency,
                shape: RoundedRectangleBorder(borderRadius: r),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    haptic(Haptic.select);
                    onTap();
                  },
                  child: row,
                ),
              ),
              if (selected)
                Positioned(
                  left: 0,
                  top: 16,
                  bottom: 16,
                  child: IgnorePointer(
                    child: Container(
                      width: 3,
                      decoration: BoxDecoration(
                        color: t.ink,
                        borderRadius: const BorderRadius.horizontal(right: Radius.circular(2)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Theme switch in the drawer footer: Dark / Light / System.
class _ThemeFooter extends StatelessWidget {
  const _ThemeFooter({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    const pad = 3.0;
    const radius = 12.0;
    final inner = Hrn.inner(radius, pad);
    Widget seg(ThemeMode m, String label, IconData icon) {
      final on = app.themeMode == m;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (on) return;
              haptic(Haptic.select);
              app.setThemeMode(m);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              height: Hrn.target - 2 * pad,
              decoration: BoxDecoration(
                color: on ? (t.isDark ? t.elevated : t.card) : Colors.transparent,
                borderRadius: BorderRadius.circular(inner),
                border: Border.all(color: on ? (t.isDark ? t.borderStrong : t.border) : Colors.transparent),
                boxShadow: on ? t.cardShadow : const [],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 14, color: on ? t.ink : t.muted),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                      color: on ? t.ink : t.ink3,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.border)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Container(
        padding: const EdgeInsets.all(pad),
        decoration: BoxDecoration(
          color: t.fillSubtle,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: t.border),
        ),
        child: Row(
          children: [
            seg(ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
            seg(ThemeMode.light, 'Light', Icons.light_mode_outlined),
            seg(ThemeMode.system, 'System', Icons.contrast_rounded),
          ],
        ),
      ),
    );
  }
}
