import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/api/event_stream.dart';
import '../../core/api/models.dart';
import '../../core/theme/tokens.dart';
import '../../ui/primitives.dart';
import '../controls/controls.dart';
import '../fleet/fleet_controller.dart';
import '../fleet/fleet_drawer.dart';
import 'blocks.dart';
import 'tab_session.dart';
import 'transcript_model.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.app, required this.onAddHost});

  final AppState app;
  final VoidCallback onAddHost;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _scaffold = GlobalKey<ScaffoldState>();
  String? _selected;
  TabSession? _tab;

  @override
  void initState() {
    super.initState();
    widget.app.fleet?.addListener(_autoSelect);
    _autoSelect();
  }

  @override
  void didUpdateWidget(covariant HomeScreen old) {
    super.didUpdateWidget(old);
    if (old.app.fleet != widget.app.fleet) {
      old.app.fleet?.removeListener(_autoSelect);
      widget.app.fleet?.addListener(_autoSelect);
      _open(null);
      _autoSelect();
    }
  }

  @override
  void dispose() {
    widget.app.fleet?.removeListener(_autoSelect);
    _tab?.dispose();
    super.dispose();
  }

  /// Opens the tab that most needs the user, once tabs are known.
  void _autoSelect() {
    final fleet = widget.app.fleet;
    if (fleet == null || !fleet.loaded) return;
    if (_selected != null && fleet.tab(_selected!) != null) return;
    final tabs = fleet.tabs;
    if (tabs.isEmpty) {
      if (_selected != null) setState(() => _open(null));
      return;
    }
    MuxTab pick = tabs.first;
    for (final t in tabs) {
      if (t.needsYou) {
        pick = t;
        break;
      }
      if (t.structured && !pick.structured) pick = t;
    }
    setState(() => _open(pick.id));
  }

  void _open(String? id) {
    if (_selected == id && _tab != null) return;
    _tab?.dispose();
    _tab = null;
    _selected = id;
    final fleet = widget.app.fleet;
    if (id != null && fleet != null && widget.app.api != null) {
      _tab = TabSession(api: widget.app.api!, fleet: fleet, tabId: id)..start();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final fleet = widget.app.fleet;
    return Scaffold(
      key: _scaffold,
      drawer: FleetDrawer(
        app: widget.app,
        selected: _selected,
        onSelect: (id) {
          Navigator.of(context).pop();
          setState(() => _open(id));
        },
        onAddHost: widget.onAddHost,
      ),
      body: _tab == null
          ? Column(
              children: [
                _Header(onMenu: () => _scaffold.currentState?.openDrawer(), fleet: fleet, tab: null),
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        fleet == null || !fleet.loaded ? 'Connecting\u2026' : 'Pick a tab from the list.',
                        style: TextStyle(fontSize: 14, color: t.muted),
                      ),
                    ),
                  ),
                ),
              ],
            )
          : _TabView(
              key: ValueKey(_tab!.tabId),
              controller: _tab!,
              role: widget.app.host?.role ?? Role.unknown,
              onMenu: () => _scaffold.currentState?.openDrawer(),
            ),
    );
  }
}

const _headerHeight = 58.0;

/// Frosted top bar: menu, title over driver and model, live status pill.
class _Header extends StatelessWidget {
  const _Header({required this.onMenu, required this.fleet, required this.tab, this.offline = false});

  final VoidCallback onMenu;
  final FleetController? fleet;
  final MuxTab? tab;
  final bool offline;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final needs = fleet?.needsYouCount ?? 0;
    final top = MediaQuery.paddingOf(context).top;
    final sub = tab == null ? '' : [tab!.driver, ?tab!.model].where((s) => s.isNotEmpty).join('  \u00B7  ');
    final word = tab == null ? '' : (offline ? 'reconnecting' : statusWord(tab!));
    return Glass(
      fill: t.glass,
      shadow: false,
      rim: false,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: t.border)),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(4, top, 12, 0),
          child: SizedBox(
            height: _headerHeight,
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    HrnIconButton(icon: const Icon(Icons.menu_rounded), tooltip: 'Tabs', onPressed: onMenu),
                    if (needs > 0)
                      Positioned(
                        right: 7,
                        top: 8,
                        child: IgnorePointer(
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: t.warn,
                              border: Border.all(color: t.surface, width: 1.5),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tab == null ? 'hrn' : (tab!.title.isEmpty ? tab!.id : tab!.title),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: t.ink,
                          letterSpacing: -0.25,
                        ),
                      ),
                      if (sub.isNotEmpty) ...[
                        const SizedBox(height: 1),
                        Mono(sub, size: 10.5, color: t.muted, maxLines: 1),
                      ],
                    ],
                  ),
                ),
                if (word.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  StatusPill(state: offline ? LiveState.offline : liveState(tab!), word: word),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Reports its child's size after layout; the dock uses it to pad the transcript.
class _Measure extends SingleChildRenderObjectWidget {
  const _Measure({required this.onSize, super.child});

  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasure(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasure renderObject) => renderObject.onSize = onSize;
}

class _RenderMeasure extends RenderProxyBox {
  _RenderMeasure(this.onSize);

  ValueChanged<Size> onSize;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (size != _last) {
      _last = size;
      final s = size;
      WidgetsBinding.instance.addPostFrameCallback((_) => onSize(s));
    }
  }
}

class _TabView extends StatefulWidget {
  const _TabView({super.key, required this.controller, required this.role, required this.onMenu});

  final TabSession controller;
  final Role role;
  final VoidCallback onMenu;

  @override
  State<_TabView> createState() => _TabViewState();
}

class _TabViewState extends State<_TabView> {
  final _scroll = ScrollController();
  double _dock = 72;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _error(String? message) {
    if (message == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final c = widget.controller;
    final top = MediaQuery.paddingOf(context).top + _headerHeight;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final tab = c.tab;
        final canControl = widget.role == Role.control;
        final approval = c.pendingApproval;
        final busy = c.busyActions.firstOrNull ?? '';
        final items = _items(c, canControl, busy);
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => FocusScope.of(context).unfocus(),
                child: items.isEmpty
                    ? Padding(
                        padding: EdgeInsets.only(top: top, bottom: _dock),
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Text(
                              c.streamState == StreamState.live
                                  ? (tab?.structured ?? true)
                                        ? 'No turns yet. Send the first prompt below.'
                                        : 'This is a terminal tab. hrn-desk shows its screen; the phone shows structured tabs.'
                                  : 'Loading\u2026',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 14, height: 1.5, color: t.muted),
                            ),
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: _scroll,
                        reverse: true,
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: EdgeInsets.fromLTRB(16, top + 14, 16, _dock + 18),
                        itemCount: items.length,
                        itemBuilder: (context, i) => items[items.length - 1 - i],
                        findChildIndexCallback: (key) {
                          final i = items.indexWhere((w) => w.key == key);
                          return i < 0 ? null : items.length - 1 - i;
                        },
                      ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: _dock + 28,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [t.surface.withValues(alpha: 0), t.surface.withValues(alpha: 0.82)],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _Header(
                onMenu: widget.onMenu,
                fleet: c.fleet,
                tab: tab,
                offline: c.streamState == StreamState.offline,
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _Measure(
                onSize: (s) {
                  if (mounted && (s.height - _dock).abs() > 0.5) setState(() => _dock = s.height);
                },
                child: Padding(
                  padding: EdgeInsets.fromLTRB(10, 0, 10, 10 + MediaQuery.paddingOf(context).bottom),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (approval != null) ...[
                        ApprovalCard(
                          key: ValueKey(approval.id),
                          request: approval,
                          canControl: canControl,
                          busy: const {'approve', 'always', 'deny'}.contains(busy) ? busy : '',
                          onApprove: () async => _error(await c.approve(approval) ? null : c.actionError),
                          onAlways: () async => _error(await c.approve(approval, always: true) ? null : c.actionError),
                          onDeny: () async => _error(await c.deny(approval) ? null : c.actionError),
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (canControl)
                        Composer(
                          working: c.working,
                          stopping: busy == 'stop',
                          enabled: tab != null && tab.status != TabStatus.exited,
                          onStop: () async => _error(await c.stop() ? null : c.actionError),
                          onSend: (text) async {
                            final ok = await c.send(text);
                            if (!ok) _error(c.actionError);
                            return ok;
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _items(TabSession c, bool canControl, String busy) {
    final out = <Widget>[];
    void gap(double h) => out.add(SizedBox(key: ValueKey('gap${out.length}'), height: h));
    final turns = c.transcript.turns;
    for (var ti = 0; ti < turns.length; ti++) {
      final turn = turns[ti];
      if (ti > 0) gap(28);
      if (turn.userText.trim().isNotEmpty) {
        out.add(UserTurn(key: ObjectKey(turn), turn: turn));
        gap(14);
      }
      for (final b in turn.blocks) {
        out.add(switch (b) {
          ThinkingBlock() => ReasoningBlock(key: ObjectKey(b), block: b),
          TextBlock() => AssistantText(key: ObjectKey(b), block: b),
          ToolBlock() => ToolCard(key: ObjectKey(b), block: b),
          DiffBlock() => DiffCard(key: ObjectKey(b), block: b),
          NoteBlock() => NoteRow(key: ObjectKey(b), block: b),
        });
        gap(10);
      }
      if (turn.state == TurnState.running &&
          ti == turns.length - 1 &&
          c.tab?.status == TabStatus.working &&
          c.pendingApproval == null) {
        out.add(const _WorkingRow(key: ValueKey('working')));
      }
    }
    final queued = c.queued;
    for (var i = 0; i < queued.length; i++) {
      gap(i == 0 ? 22 : 12);
      final q = queued[i];
      out.add(
        QueuedCard(
          key: ValueKey('q:${q.id}'),
          prompt: q,
          canSteer: canControl && i == 0,
          busy: busy,
          onSteer: () async => _error(await c.steer(q.id) ? null : c.actionError),
          onCancel: () async => _error(await c.cancelQueued(q.id) ? null : c.actionError),
        ),
      );
    }
    return out;
  }
}

class _WorkingRow extends StatelessWidget {
  const _WorkingRow({super.key});

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 2, 6),
      child: Row(
        children: [
          const LiveDot(state: LiveState.working, size: 6),
          const SizedBox(width: 10),
          Shimmer(
            child: Text(
              'Working',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: t.ink3),
            ),
          ),
        ],
      ),
    );
  }
}
