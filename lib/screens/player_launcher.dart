import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../state/radio_controller.dart';
import '../widgets/common.dart';
import 'player_screen.dart';

/// Single entry point for playing a channel from anywhere in the app.
/// Handles the paywall, the "Set Player" preference and stream errors.
Future<void> openChannel(BuildContext context, Channel channel) async {
  final state = context.read<AppState>();
  if (!channel.isFree && !state.isSubscribed) {
    return showPaywall(context, channel);
  }
  // Pause live radio before starting TV playback so audio streams never clash.
  context.read<RadioController>().pause();
  // DRM channels only play inside MixMax: outside players can't get the keys.
  // Start fetching the stream now, while the player screen animates in.
  state.prefetchStream(channel.id);
  // The admin can switch outside players off for everyone (Player settings).
  if (state.playerMode == PlayerMode.external && !channel.hasDrm && state.config.player.allowExternal) {
    try {
      final (stream, settings) = await state.streamFor(channel.id);
      if (!context.mounted) return;
      if (!stream.externalFriendly || !settings.allowExternal) {
        // Needs Referer/Origin/DRM that outside players don't receive: use the MixMax player.
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlayerScreen(channel: channel)));
        return;
      }
      // YouTube links open in the YouTube app, not a video player.
      final ok = stream.isYouTube
          ? await launchUrl(Uri.parse(stream.url), mode: LaunchMode.externalApplication)
          : await launchExternalPlayer(stream.url, channel.name);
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
            width: 56,
            height: 56,
            decoration: BoxDecoration(color: MX.orange.withAlpha(40), shape: BoxShape.circle),
            child: const Icon(Icons.lock_rounded, color: MX.orange, size: 26),
          ),
          const SizedBox(height: 12),
          Text(
            channel == null ? 'Kifurushi kinahitajika' : 'Tazama ${channel.name}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          const Text(
            'Lipia kifurushi kuanzia Tsh 3,000 kwa wiki upate vituo vyote, mpira live na burudani bila kikomo.',
            textAlign: TextAlign.center,
            style: TextStyle(color: MX.textDim, fontSize: 13),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {
                final state = context.read<AppState>();
                final nav = Navigator.of(context);
                Navigator.of(ctx).pop();
                nav.popUntil((r) => r.isFirst);
                // New users get the step-by-step guide on the payment screen.
                state.isNewForPayGuide ? state.startPayGuide() : state.goToPayments();
              },
              icon: Icon(context.read<AppState>().isNewForPayGuide ? Icons.school_rounded : Icons.workspace_premium_rounded, size: 19),
              label: Text(context.read<AppState>().isNewForPayGuide ? 'Nionyeshe Jinsi ya Kufungua' : 'Chagua Kifurushi'),
            ),
          ),
        ]),
      ),
    ),
  );
}
