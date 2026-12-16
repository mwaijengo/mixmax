import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../state/app_state.dart';
import 'channels_screen.dart';
import 'home_screen.dart';
import 'malipo_screen.dart';
import 'radio_screen.dart';
import 'ratiba_screen.dart';
import 'settings_screen.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  DateTime? _lastBack;

  static const _items = [
    (Icons.home_rounded, Icons.home_outlined, 'Home'),
    (Icons.live_tv_rounded, Icons.live_tv_outlined, 'Channels'),
    (Icons.radio_rounded, Icons.radio_outlined, 'Redio'),
    (Icons.calendar_month_rounded, Icons.calendar_month_outlined, 'Ratiba'),
    (Icons.payment_rounded, Icons.payment_outlined, 'Malipo'),
    (Icons.settings_rounded, Icons.settings_outlined, 'Settings'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) checkForUpdate(context);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Subscription may have been activated while the app was in the background (late payment callback).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<AppState>().loadMe().catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.read<AppState>();
    return ValueListenableBuilder<int>(
      valueListenable: s.tab,
      builder: (context, index, _) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (index != 0) {
            s.goToTab(0);
            return;
          }
          final now = DateTime.now();
          if (_lastBack != null && now.difference(_lastBack!) < const Duration(seconds: 2)) {
            SystemNavigator.pop();
            return;
          }
          _lastBack = now;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bonyeza tena kutoka'), duration: Duration(seconds: 2)));
        },
        child: Scaffold(
          body: IndexedStack(index: index, children: const [
            HomeScreen(),
            ChannelsScreen(),
            RadioScreen(),
            RatibaScreen(),
            MalipoScreen(),
            SettingsScreen(),
          ]),
          bottomNavigationBar: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const RadioMiniPlayer(),
              _BottomBar(index: index, onTap: s.goToTab, items: _items),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.index, required this.onTap, required this.items});
  final int index;
  final ValueChanged<int> onTap;
  final List<(IconData, IconData, String)> items;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF111113),
        border: Border(top: BorderSide(color: MX.border)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 60,
          child: Row(children: [
            for (var i = 0; i < items.length; i++)
              Expanded(
                child: InkWell(
                  onTap: () => onTap(i),
                  child: Stack(alignment: Alignment.center, children: [
                    Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(i == index ? items[i].$1 : items[i].$2, size: 21, color: i == index ? MX.orange : MX.textDim),
                      const SizedBox(height: 3),
                      Text(
                        items[i].$3,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: i == index ? FontWeight.w600 : FontWeight.w400,
                          color: i == index ? MX.orange : MX.textDim,
                        ),
                      ),
                    ]),
                    if (i == index)
                      Positioned(
                        top: 0,
                        child: Container(width: 28, height: 2.5, decoration: BoxDecoration(color: MX.orange, borderRadius: BorderRadius.circular(2))),
                      ),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
