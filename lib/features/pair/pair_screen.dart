import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../app_state.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/pair_link.dart';
import '../../core/theme/tokens.dart';
import '../../ui/mark.dart';
import '../../ui/primitives.dart';

String pairErrorText(Object e) {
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

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    if (i != null) {
      _link.text = i.base;
      if (i.code != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _pair(i, i.code!));
      } else {
        _needsCode = true;
      }
    }
  }

  @override
  void dispose() {
    _link.dispose();
    _code.dispose();
    super.dispose();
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
    _link.text = target.code == null ? target.base : raw;
    if (target.code != null) {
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
                        ],
                      ),
                    ),
                    SizedBox(height: box.maxHeight * 0.08),
                    const Align(alignment: Alignment.centerLeft, child: MarkTile(size: 60)),
                    const SizedBox(height: 26),
                    Text(
                      'Connect to your computer',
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
                      'In hrn-desk open Settings, Remote, and press Pair a phone. Then scan the code it shows.',
                      style: TextStyle(fontSize: 14.5, height: 1.55, color: t.ink3),
                    ),
                    if (notice != null) ...[const SizedBox(height: 16), _Notice(text: notice)],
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
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: t.muted,
                              letterSpacing: 1,
                            ),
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
                      decoration: const InputDecoration(hintText: 'http://100.64.0.2:8787/#pair=...'),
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
                  ],
                ),
              ),
            ),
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
  const _Notice({required this.text, this.error = false});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: error ? t.diffDelBg : t.fillSubtle,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: error ? t.err.withValues(alpha: 0.25) : t.border),
      ),
      child: Text(text, style: TextStyle(fontSize: 13, height: 1.5, color: error ? t.err : t.ink2)),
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
