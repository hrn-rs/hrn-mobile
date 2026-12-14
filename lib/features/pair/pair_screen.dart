import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../app_state.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/pair_link.dart';
import '../../core/e2ee/session.dart';
import '../../core/transport/pairing.dart';
import '../../core/theme/tokens.dart';
import '../../ui/mark.dart';
import '../../ui/primitives.dart';
import '../settings/settings_screen.dart';
import '../update/update_views.dart';

String pairErrorText(Object e) {
  if (e is PairFailed) {
    return switch (e.step) {
      PairStep.expired => 'This code expired or was used. Show a new one.',
      PairStep.denied => switch (e.reason) {
        'timeout' => 'Nobody confirmed on the computer in time. Show a new code and try again.',
        'contested' => 'Two devices tried this code. Make a new one on your computer.',
        _ => 'The computer did not allow this phone.',
      },
      _ when e.reason == 'paired_handshake' => 'Paired, but the first connection failed. Try again.',
      _ => 'Pairing did not finish. Show a new code and try again.',
    };
  }
  if (e is ApiError) {
    return switch (e.kind) {
      'unauthorized' => 'That pairing code is wrong or has expired. Make a new one in hrn-desk.',
      'rate_limited' => 'Too many failed attempts. Wait a minute and try again.',
      'network' => 'Cannot reach that host. Check the address and that the phone is on the same network or tailnet.',
      _ => e.message,
    };
  }
  return '$e';
}

class PairScreen extends StatefulWidget {
  const PairScreen({super.key, required this.app, this.initial, this.canClose = false});

  final AppState app;
  final PairTarget? initial;
  final bool canClose;

  @override
  State<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<PairScreen> {
  final _link = TextEditingController();
  final _code = TextEditingController();
  String? _error;
  bool _busy = false;
  bool _needsCode = false;
  PairingSession? _session;
  bool _confirmed = false;

  /// A target handed in from a link; nothing is sent until Connect is tapped.
  PairTarget? _pendingTarget;

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    if (i != null) {
      _link.text = i.base;
      _pendingTarget = i;
    }
  }

  void _connectPending() {
    final target = _pendingTarget;
    if (target == null) return;
    setState(() => _pendingTarget = null);
    if (target.isE2ee) {
      _pairE2ee(target);
    } else if (target.code != null) {
      _pair(target, target.code!);
    } else {
      setState(() => _needsCode = true);
    }
  }

  void _dropPending() {
    setState(() {
      _pendingTarget = null;
      _link.clear();
    });
  }

  @override
  void dispose() {
    _session?.dispose();
    _link.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _pairE2ee(PairTarget target) async {
    final session = widget.app.beginPairing(target);
    setState(() {
      _session = session;
      _busy = true;
      _error = null;
      _confirmed = false;
    });
    session.addListener(() {
      if (mounted) setState(() {});
    });
    try {
      final grant = await session.run();
      if (mounted) setState(() => _confirmed = true);
      await widget.app.completePairing(target, grant);
      if (mounted && widget.canClose) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = pairErrorText(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _session = null;
        });
      }
      session.dispose();
    }
  }

  void _cancelPairing() {
    unawaited(_session?.cancel());
  }

  Future<void> _pair(PairTarget target, String code) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.app.pair(target, code);
      if (mounted && widget.canClose) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = pairErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submit() {
    final target = parsePairLink(_link.text);
    if (target == null) {
      setState(() => _error = 'Paste the pairing link from hrn-desk, or type the host address.');
      return;
    }
    if (target.isE2ee) {
      _pairE2ee(target);
      return;
    }
    final code = target.code ?? _code.text.trim();
    if (code.isEmpty) {
      setState(() {
        _needsCode = true;
        _error = 'Enter the pairing code shown under the QR in hrn-desk.';
      });
      return;
    }
    _pair(target, code);
  }

  Future<void> _scan() async {
    final raw = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const _ScanScreen()));
    if (raw == null || !mounted) return;
    final target = parsePairLink(raw);
    if (target == null) {
      setState(() => _error = 'That QR is not an hrn pairing code.');
      return;
    }
    _link.text = target.code == null && !target.isE2ee ? target.base : raw;
    if (target.isE2ee) {
      _pairE2ee(target);
    } else if (target.code != null) {
      _pair(target, target.code!);
    } else {
      setState(() => _needsCode = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final notice = widget.app.notice;
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(-0.6, -0.75),
            radius: 1.1,
            colors: [
              t.isDark ? const Color.fromRGBO(255, 255, 255, 0.045) : const Color.fromRGBO(255, 255, 255, 0.95),
              t.surface.withValues(alpha: 0),
            ],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight - 36),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: Hrn.target,
                      child: Row(
                        children: [
                          if (widget.canClose)
                            HrnIconButton(
                              icon: const Icon(Icons.arrow_back_rounded),
                              tooltip: 'Back',
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          const Spacer(),
                          if (widget.app.updates != null)
                            HrnIconButton(
                              key: const ValueKey('open-settings'),
                              icon: const Icon(Icons.settings_outlined),
                              tooltip: 'Settings',
                              onPressed: () => Navigator.of(context)
                                  .push(MaterialPageRoute(builder: (_) => SettingsScreen(updates: widget.app.updates))),
                            ),
                        ],
                      ),
                    ),
                    UpdateBanner(updates: widget.app.updates, padding: const EdgeInsets.only(top: 8)),
                    SizedBox(height: box.maxHeight * 0.08),
                    const Align(alignment: Alignment.centerLeft, child: MarkTile(size: 60)),
                    const SizedBox(height: 26),
                    Text(
                      _title,
                      style: TextStyle(
                        fontSize: 24,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: t.ink,
                        letterSpacing: -0.5,
                      ),
                    ),
                    if (_session == null && _pendingTarget == null) ...[
                      const SizedBox(height: 10),
                      Text(
                        'In hrn-desk open Settings, Remote, and press Pair a phone. Then scan the code it shows.',
                        style: TextStyle(fontSize: 14.5, height: 1.55, color: t.ink3),
                      ),
                    ],
                    if (notice != null) ...[const SizedBox(height: 16), _Notice(text: notice)],
                    if (_session != null) ...[
                      const SizedBox(height: 28),
                      _PairProgress(session: _session!, confirmed: _confirmed, onCancel: _cancelPairing),
                    ] else if (_pendingTarget != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        'A link asked this phone to connect. Check the address before you go on.',
                        style: TextStyle(fontSize: 14.5, height: 1.55, color: t.ink3),
                      ),
                      const SizedBox(height: 28),
                      PairConfirmCard(target: _pendingTarget!, onConnect: _connectPending, onCancel: _dropPending),
                    ] else
                      ..._form(context, t),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String get _title {
    final session = _session;
    if (session == null && _pendingTarget != null) return 'Connect to this computer?';
    if (session == null) return 'Connect to your computer';
    if (_confirmed) return 'Paired with your computer';
    if (session.step == PairStep.code && session.code != null) return 'Confirm on your computer';
    return 'Connect to your computer';
  }

  List<Widget> _form(BuildContext context, HrnTokens t) => [
    const SizedBox(height: 28),
    HrnButton(
      label: 'Scan pairing QR',
      tone: Tone.primary,
      expand: true,
      height: 50,
      radius: Hrn.rInput,
      icon: const Icon(Icons.qr_code_scanner_rounded),
      onPressed: _busy ? null : _scan,
    ),
    const SizedBox(height: 26),
    Row(
      children: [
        Expanded(child: Divider(color: t.border)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'OR PASTE IT',
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: t.muted, letterSpacing: 1),
          ),
        ),
        Expanded(child: Divider(color: t.border)),
      ],
    ),
    const SizedBox(height: 18),
    _Label('Pairing link or host address'),
    TextField(
      controller: _link,
      enabled: !_busy,
      keyboardType: TextInputType.url,
      autocorrect: false,
      style: monoStyle(context, 13.5, t.ink),
      decoration: const InputDecoration(hintText: 'http://192.168.1.20:48787/#...'),
      onSubmitted: (_) => _submit(),
    ),
    if (_needsCode) ...[
      const SizedBox(height: 14),
      _Label('Pairing code'),
      TextField(
        controller: _code,
        enabled: !_busy,
        autocorrect: false,
        style: monoStyle(context, 13.5, t.ink),
        decoration: const InputDecoration(hintText: 'code from hrn-desk'),
        onSubmitted: (_) => _submit(),
      ),
    ],
    if (_error != null) ...[const SizedBox(height: 14), _Notice(text: _error!, error: true)],
    const SizedBox(height: 14),
    HrnButton(
      label: 'Connect',
      expand: true,
      height: 50,
      radius: Hrn.rInput,
      busy: _busy,
      onPressed: _busy ? null : _submit,
    ),
    const SizedBox(height: 28),
    Text(
      'The code works once and expires in a few minutes. This phone gets its own key, which you can revoke from hrn-desk.',
      style: TextStyle(fontSize: 12.5, height: 1.55, color: t.muted),
    ),
  ];
}

/// The host a link points at, shown before any request goes out.
class PairConfirmCard extends StatelessWidget {
  const PairConfirmCard({super.key, required this.target, required this.onConnect, required this.onCancel});

  final PairTarget target;
  final VoidCallback onConnect;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final uri = Uri.parse(target.base);
    final plain = uri.scheme == 'http';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Surface(
          radius: Hrn.rPanel,
          fill: t.isDark ? t.elevated : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ADDRESS',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: t.muted, letterSpacing: 1),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  uri.origin,
                  key: const ValueKey('confirm-origin'),
                  style: monoStyle(context, 16, t.ink).copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Icon(plain ? Icons.lock_open_rounded : Icons.lock_rounded, size: 15, color: plain ? t.warn : t.ok),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        plain ? 'http:// - not encrypted by the network' : 'https:// - encrypted by the network',
                        key: const ValueKey('confirm-scheme'),
                        style: TextStyle(fontSize: 13, height: 1.4, color: t.ink2),
                      ),
                    ),
                  ],
                ),
                if (target.isE2ee) ...[
                  const SizedBox(height: 6),
                  Text(
                    'You will compare a 6-digit code with your computer next.',
                    style: TextStyle(fontSize: 13, height: 1.45, color: t.ink3),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (plain) ...[
          const SizedBox(height: 14),
          _Notice(
            key: const ValueKey('confirm-http-warning'),
            text: 'This address uses plain http. Connect only if it is your own computer on a network you trust.',
            warn: true,
          ),
        ],
        const SizedBox(height: 14),
        HrnButton(
          key: const ValueKey('confirm-connect'),
          label: 'Connect',
          tone: Tone.primary,
          expand: true,
          height: 50,
          radius: Hrn.rInput,
          onPressed: onConnect,
        ),
        const SizedBox(height: 10),
        HrnButton(label: 'Cancel', expand: true, height: 50, radius: Hrn.rInput, onPressed: onCancel),
        const SizedBox(height: 28),
        Text(
          'Nothing is sent to this address until you press Connect.',
          style: TextStyle(fontSize: 12.5, height: 1.55, color: t.muted),
        ),
      ],
    );
  }
}

/// Pairing in progress: connecting, then the 6-digit code to compare on the computer (spec 3.4, 11).
class _PairProgress extends StatelessWidget {
  const _PairProgress({required this.session, required this.confirmed, required this.onCancel});

  final PairingSession session;
  final bool confirmed;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final code = session.code;
    final showCode = code != null && session.step == PairStep.code || confirmed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Surface(
          radius: Hrn.rPanel,
          fill: t.isDark ? t.elevated : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
            child: showCode && code != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        confirmed ? 'PAIRED' : 'CODE',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: t.muted, letterSpacing: 1),
                      ),
                      const SizedBox(height: 10),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          formatSas(code),
                          key: const ValueKey('sas-code'),
                          style: monoStyle(context, 44, t.ink).copyWith(
                            fontWeight: FontWeight.w600,
                            letterSpacing: 2,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (confirmed) ...[
                        Text(
                          'Allowed on your computer. Connecting...',
                          style: TextStyle(fontSize: 15, height: 1.45, fontWeight: FontWeight.w600, color: t.ink),
                        ),
                        const SizedBox(height: 6),
                      ],
                      Text(
                        confirmed
                            ? 'This phone now has its own key for this computer.'
                            : 'Check that hrn-desk shows the same six digits, then press Allow there.',
                        style: TextStyle(fontSize: 13.5, height: 1.5, color: t.ink3),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: t.ink3)),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text('Connecting to your computer...', style: TextStyle(fontSize: 14.5, color: t.ink2)),
                      ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 14),
        if (!confirmed) HrnButton(label: 'Cancel', expand: true, height: 50, radius: Hrn.rInput, onPressed: onCancel),
        const SizedBox(height: 28),
        Text(
          'End-to-end encrypted. The relay can not read it.',
          style: TextStyle(fontSize: 12.5, height: 1.55, color: t.muted),
        ),
      ],
    );
  }
}

/// The active host removed this phone (spec 3.7).
class RemovedScreen extends StatelessWidget {
  const RemovedScreen({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final name = app.host?.name ?? 'This computer';
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(flex: 2),
              const Align(alignment: Alignment.centerLeft, child: MarkTile(size: 60)),
              const SizedBox(height: 26),
              Text(
                'This computer removed this phone',
                style: TextStyle(
                  fontSize: 24,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  color: t.ink,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '$name no longer accepts this phone. Pair again to get a new key.',
                style: TextStyle(fontSize: 14.5, height: 1.55, color: t.ink3),
              ),
              const SizedBox(height: 28),
              HrnButton(
                label: 'Pair again',
                tone: Tone.primary,
                expand: true,
                height: 50,
                radius: Hrn.rInput,
                onPressed: app.pairAgain,
              ),
              const Spacer(flex: 3),
            ],
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 2, bottom: 7),
    child: Text(text, style: TextStyle(fontSize: 12.5, color: HrnTokens.of(context).ink3)),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.text, this.error = false, this.warn = false});

  final String text;
  final bool error;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final tone = error
        ? t.err
        : warn
        ? t.warn
        : null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: error
            ? t.diffDelBg
            : warn
            ? t.warn.withValues(alpha: 0.08)
            : t.fillSubtle,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: tone?.withValues(alpha: 0.25) ?? t.border),
      ),
      child: Text(text, style: TextStyle(fontSize: 13, height: 1.5, color: tone ?? t.ink2)),
    );
  }
}

class _ScanScreen extends StatefulWidget {
  const _ScanScreen();

  @override
  State<_ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<_ScanScreen> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: (capture) {
              if (_done) return;
              for (final b in capture.barcodes) {
                final v = b.rawValue;
                if (v != null && parsePairLink(v) != null) {
                  _done = true;
                  Navigator.of(context).pop(v);
                  return;
                }
              }
            },
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'Camera unavailable: ${error.errorCode.name}. Paste the link instead.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
              ),
            ),
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Hrn.rPanel),
                border: Border.all(color: Colors.white.withValues(alpha: 0.7), width: 1.5),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Align(
                alignment: Alignment.topLeft,
                child: HrnIconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Close',
                  color: Colors.white,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 48,
            child: Text(
              'Point at the QR in hrn-desk, Settings, Remote',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 14, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
