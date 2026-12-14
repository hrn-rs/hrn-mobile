import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'core/auth/host_store.dart';
import 'core/auth/pair_link.dart';
import 'core/theme/hrn_theme.dart';
import 'core/theme/tokens.dart';
import 'core/update/platform.dart';
import 'core/update/update.dart';
import 'features/pair/pair_screen.dart';
import 'features/transcript/transcript_screen.dart';
import 'features/update/update_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final version = (await PackageInfo.fromPlatform()).version;
  final net = UpdateHttp(http.Client(), userAgent: 'hrn-mobile/$version');
  final updates = UpdateController(
    current: version,
    prefs: SharedUpdatePrefs(),
    checker: UpdateChecker(net),
    downloader: ApkDownloader(net),
    platform: DeviceUpdatePlatform(),
  );
  runApp(HrnApp(app: AppState(HostStore(SecureSecretStore()), updates: updates)));
}

class HrnApp extends StatefulWidget {
  const HrnApp({super.key, required this.app, this.links = true});

  final AppState app;
  final bool links;

  @override
  State<HrnApp> createState() => _HrnAppState();
}

class _HrnAppState extends State<HrnApp> with WidgetsBindingObserver {
  final _nav = GlobalKey<NavigatorState>();
  StreamSubscription<Uri>? _linkSub;
  PairTarget? _pending;
  late final Future<void> _loaded;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loaded = widget.app.load();
    if (widget.links) {
      _linkSub = AppLinks().uriLinkStream.listen(_onLink, onError: (_) {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _linkSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        widget.app.resume();
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        widget.app.background();
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _onLink(Uri uri) async {
    final target = parseExternalPairLink(uri);
    if (target == null) return;
    await _loaded;
    if (!mounted) return;
    if (widget.app.host == null) {
      setState(() => _pending = target);
    } else {
      _nav.currentState?.push(
        MaterialPageRoute(
          builder: (_) => PairScreen(app: widget.app, initial: target, canClose: true),
        ),
      );
    }
  }

  void _addHost() {
    _nav.currentState?.push(MaterialPageRoute(builder: (_) => PairScreen(app: widget.app, canClose: true)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(listenable: widget.app, builder: (context, _) => _app(context));
  }

  Widget _app(BuildContext context) {
    return MaterialApp(
      title: 'hrn',
      navigatorKey: _nav,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(HrnTokens.light),
      darkTheme: buildTheme(HrnTokens.dark),
      themeMode: widget.app.themeMode,
      themeAnimationDuration: const Duration(milliseconds: 220),
      builder: (context, child) {
        final t = HrnTokens.of(context);
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: (t.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarDividerColor: Colors.transparent,
            systemNavigationBarContrastEnforced: false,
            systemStatusBarContrastEnforced: false,
          ),
          child: child!,
        );
      },
      home: ListenableBuilder(
        listenable: widget.app,
        builder: (context, _) {
          final app = widget.app;
          if (!app.ready) return const _Splash();
          if (app.host == null || app.verifyingPairing) {
            final initial = _pending;
            return PairScreen(key: ValueKey(initial), app: app, initial: initial);
          }
          _pending = null;
          if (app.removed) return RemovedScreen(key: ValueKey('removed-${app.host!.id}'), app: app);
          return HomeScreen(key: ValueKey(app.host!.id), app: app, onAddHost: _addHost);
        },
      ),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: HrnTokens.of(context).surface);
}
