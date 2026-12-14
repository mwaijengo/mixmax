import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';
import 'player_screen.dart';

/// Single entry point for playing a channel from anywhere in the app.
/// Handles the paywall, the "Set Player" preference and stream errors.
Future<void> openChannel(BuildContext context, Channel channel) async {
  final state = context.read<AppState>();
  if (!channel.isFree && !state.isSubscribed) {
    return showPaywall(context, channel);
  }
  if (state.playerMode == PlayerMode.external) {
    try {
      final streams = await state.streamsFor(channel.id);
      final pick = streams.firstWhere((s) => s.label == state.preferredQuality, orElse: () => streams.first);
      final ok = await launchExternalPlayer(pick.url, channel.name);
      if (!ok && context.mounted) showSnack(context, 'Hakuna player ya nje iliyopatikana. Badilisha kwenye Settings.');
    } on ApiException catch (e) {
      if (!context.mounted) return;
      if (e.needsSubscription) return showPaywall(context, channel);
      showSnack(context, e.message);
    }
    return;
  }
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlayerScreen(channel: channel)));
}

Future<bool> launchExternalPlayer(String url, String title) async {
  if (Platform.isAndroid) {
    try {
      final intent = AndroidIntent(action: 'action_view', data: url, type: 'video/*', arguments: {'title': title});
      await intent.launchChooser('Fungua na player...');
      return true;
    } catch (_) {/* fall through */}
  }
  final uri = Uri.parse(url);
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

Future<void> showPaywall(BuildContext context, Channel? channel) {
  return showModalBottomSheet(
    context: context,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: MX.orange.withAlpha(40), shape: BoxShape.circle),
            child: const Icon(Icons.lock_rounded, color: MX.orange, size: 36),
          ),
          const SizedBox(height: 16),
          Text(
            channel == null ? 'Kifurushi kinahitajika' : 'Tazama ${channel.name}',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 8),
          const Text(
            'Lipia kifurushi kuanzia Tsh 3,000 kwa wiki upate vituo vyote, mpira live na burudani bila kikomo.',
            textAlign: TextAlign.center,
            style: TextStyle(color: MX.textDim, fontSize: 15),
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () {
                final state = context.read<AppState>();
                final nav = Navigator.of(context);
                Navigator.of(ctx).pop();
                nav.popUntil((r) => r.isFirst);
                state.goToPayments();
              },
              child: const Text('Chagua Kifurushi'),
            ),
          ),
        ]),
      ),
    ),
  );
}
