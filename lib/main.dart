import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'core/api.dart';
import 'core/theme.dart';
import 'core/wallpaper_service.dart';
import 'screens/shell.dart';
import 'screens/wallpaper_magazine_screen.dart';
import 'state/app_state.dart';
import 'state/radio_controller.dart';
import 'widgets/common.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF111113),
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  final state = AppState(Api());
  final radio = RadioController();
  final wallpaperFavs = WallpaperFavorites();
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: state),
        ChangeNotifierProvider.value(value: radio),
        ChangeNotifierProvider.value(value: wallpaperFavs),
      ],
      child: const MixMaxApp(),
    ),
  );
  state.bootstrap();
  radio.init();
  wallpaperFavs.init();
}

class MixMaxApp extends StatelessWidget {
  const MixMaxApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MixMax',
      debugShowCheckedModeBanner: false,
      theme: MX.theme(),
      // Keep layouts intact on phones with very large/small system font settings.
      builder: (context, child) => MediaQuery.withClampedTextScaling(minScaleFactor: 0.9, maxScaleFactor: 1.15, child: child!),
      home: const _Root(),
    );
  }
}

/// Splash until the first load finishes, then switches live between the regular Channels UI
/// and the Wallpapers Magazine UI whenever the admin flips the switch.
class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> with WidgetsBindingObserver {
  Timer? _configSync;
  bool _lastMagazineMode = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _configSync = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) context.read<AppState>().refreshConfig();
    });
  }

  @override
  void dispose() {
    _configSync?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      context.read<AppState>().refreshConfig();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final magazineMode = s.isMagazineMode;
    if (magazineMode != _lastMagazineMode) {
      final switchedToMagazine = magazineMode;
      _lastMagazineMode = magazineMode;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (switchedToMagazine) {
          context.read<RadioController>().stop();
        } else if (s.channels.isEmpty && !s.loading) {
          s.refreshAll();
        }
        final nav = Navigator.of(context);
        if (nav.canPop()) nav.popUntil((route) => route.isFirst);
      });
    }

    // Leave the splash once the first load finishes (success or empty home), or when we have channels.
    final ready = !s.loading && (s.channels.isNotEmpty || magazineMode || s.error == null);
    if (ready) {
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        child: magazineMode
            ? const WallpaperMagazineShell(key: ValueKey('magazine-shell'))
            : const Shell(key: ValueKey('channels-shell')),
      );
    }
    return Scaffold(
      body: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.play_arrow_rounded, color: MX.orange, size: 60),
          const MixMaxLogo(size: 36),
          const SizedBox(height: 4),
          const Text('Burudani Isiyoisha', style: TextStyle(fontSize: 14, color: MX.textDim)),
          const SizedBox(height: 28),
          if (s.error != null && !s.loading) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(s.error!, textAlign: TextAlign.center, style: const TextStyle(color: MX.textDim)),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(onPressed: s.refreshAll, icon: const Icon(Icons.refresh), label: const Text('Jaribu Tena')),
          ] else
            const SizedBox(width: 32, height: 32, child: CircularProgressIndicator(color: MX.orange, strokeWidth: 3)),
        ]),
      ),
    );
  }
}
