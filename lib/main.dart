import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'core/api.dart';
import 'core/theme.dart';
import 'screens/shell.dart';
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
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: state),
        ChangeNotifierProvider.value(value: radio),
      ],
      child: const MixMaxApp(),
    ),
  );
  state.bootstrap();
  radio.init();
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

/// Splash until the first load finishes, then the tab shell.
class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    // Leave the splash once the first load finishes (success or empty home), or when we have channels.
    final ready = !s.loading && (s.channels.isNotEmpty || s.error == null);
    if (ready) return const Shell();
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
