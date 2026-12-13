import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/api/models.dart';
import '../../core/theme/tokens.dart';
import '../../ui/primitives.dart';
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
                    rows.add(const SizedBox(height: 10));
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
                      Divider(height: 1, color: t.border),
                      Expanded(
                        child: ListView(padding: const EdgeInsets.fromLTRB(8, 10, 8, 16), children: rows),
                      ),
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
    final live = fleet.streamState.name == 'live';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'hrn',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: t.ink),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        h?.name ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, color: t.ink2),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    SizedBox.square(
                      dimension: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: live ? t.ok : null,
                          border: live ? null : Border.all(color: t.muted),
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Mono(
                        [
                          live ? 'connected' : (fleet.streamState.name == 'offline' ? 'reconnecting' : 'connecting'),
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
            icon: const Icon(Icons.unfold_more_rounded),
            tooltip: 'Hosts',
            onPressed: () => _hosts(context),
          ),
        ],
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
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.ink3, letterSpacing: 0.2),
                  ),
                ),
                if (branch != null) ...[
                  const SizedBox(width: 8),
                  Flexible(child: Mono(branch!, size: 10.5, color: t.faint, maxLines: 1)),
                ],
              ],
            ),
          ),
          if (count != null) Mono('$count', size: 10.5, color: t.faint),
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
    final needs = tab.needsYou;
    final sub = [tab.driver, if (tab.queued.isNotEmpty) '${tab.queued.length} queued'].join('  \u00B7  ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? t.fillActive : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Hrn.rControl),
          side: BorderSide(color: selected ? t.border : Colors.transparent),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(Hrn.rControl),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 14,
                    child: Pulse(
                      active: tab.status == TabStatus.working && !needs,
                      builder: (context, v) => StatusDot(tab, pulse: v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tab.title.isEmpty ? tab.id : tab.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, color: selected ? t.ink : t.ink2, letterSpacing: 0),
                        ),
                        const SizedBox(height: 2),
                        Mono(sub, size: 10.5, color: t.faint, maxLines: 1),
                      ],
                    ),
                  ),
                  if (word.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text(
                      word,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: needs ? FontWeight.w600 : FontWeight.w400,
                        color: needs ? t.warn : (tab.status == TabStatus.working ? t.ink3 : t.faint),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
