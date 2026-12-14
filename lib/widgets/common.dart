import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../models/models.dart';

/// "MixMax" wordmark: white "Mix" + orange "Max".
class MixMaxLogo extends StatelessWidget {
  const MixMaxLogo({super.key, this.size = 40});
  final double size;
  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: size, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, height: 1, letterSpacing: -1);
    return RichText(
      text: TextSpan(children: [
        TextSpan(text: 'Mix', style: style.copyWith(color: Colors.white)),
        TextSpan(text: 'Max', style: style.copyWith(color: MX.orange)),
      ]),
    );
  }
}

/// Screen header used by Channels / Ratiba / Malipo / Settings.
class BrandHeader extends StatelessWidget {
  const BrandHeader({super.key, required this.subtitle, this.trailing});
  final String subtitle;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const MixMaxLogo(size: 38),
                const SizedBox(height: 4),
                Text(subtitle, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w500)),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key, this.small = true});
  final bool small;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 7 : 10, vertical: small ? 3 : 4),
      decoration: BoxDecoration(color: MX.live, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: small ? 6 : 8, height: small ? 6 : 8, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Text('LIVE', style: TextStyle(color: Colors.white, fontSize: small ? 10 : 12, fontWeight: FontWeight.w500)),
      ]),
    );
  }
}

/// Channel thumbnail: styled text wordmark, remote image URL, or emoji — chosen in admin.
class ChannelLogo extends StatelessWidget {
  const ChannelLogo({super.key, required this.channel, this.height = 44});
  final Channel channel;
  final double height;

  static const _palette = [Color(0xFFFF7A00), Color(0xFF1E88E5), Color(0xFFE53935), Color(0xFF43A047), Color(0xFFFDD835), Color(0xFF8E24AA), Color(0xFF00ACC1)];

  @override
  Widget build(BuildContext context) {
    if (channel.useEmoji) {
      return SizedBox(
        height: height,
        child: Center(
          child: Text(channel.logoUrl!.trim(), style: TextStyle(fontSize: height * 0.85, height: 1)),
        ),
      );
    }
    if (channel.useImage) {
      return CachedNetworkImage(
        imageUrl: channel.logoUrl!,
        height: height,
        fit: BoxFit.contain,
        fadeInDuration: const Duration(milliseconds: 150),
        errorWidget: (_, __, ___) => _wordmark(),
        placeholder: (_, __) => SizedBox(height: height),
      );
    }
    return _wordmark();
  }

  Widget _wordmark() {
    final color = _palette[channel.name.codeUnits.fold<int>(0, (a, b) => a + b) % _palette.length];
    final words = channel.name.split(' ');
    final main = words.first;
    final rest = words.length > 1 ? words.sublist(1).join(' ') : '';
    return SizedBox(
      height: height,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: RichText(
          text: TextSpan(children: [
            TextSpan(text: main, style: TextStyle(color: color, fontSize: 30, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, letterSpacing: -0.5)),
            if (rest.isNotEmpty)
              TextSpan(text: ' $rest', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
          ]),
        ),
      ),
    );
  }
}

/// Shared channel grid: always 3 columns on every screen size, same card shape everywhere.
/// The cards are taller than wide and everything inside them scales with the card width.
class ChannelGrid {
  static const columns = 3;
  static const spacing = 10.0;
  static const hPad = 10.0;
  static const aspectRatio = 0.86; // width / height
  static const delegate = SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    mainAxisSpacing: spacing,
    crossAxisSpacing: spacing,
    childAspectRatio: aspectRatio,
  );
}

class ChannelCard extends StatelessWidget {
  const ChannelCard({super.key, required this.channel, required this.onTap, this.compact = false});
  final Channel channel;
  final VoidCallback onTap;
  final bool compact; // small horizontal strip (player screen)

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      // Design width is ~116px (3 columns on a 390px phone); scale everything from it.
      final w = c.maxWidth.isFinite ? c.maxWidth : 116.0;
      final k = (w / 116).clamp(0.8, 1.7);
      return Material(
        color: MX.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(MX.radius * k.clamp(0.9, 1.3)), side: const BorderSide(color: MX.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(8 * k, 28 * k, 8 * k, 10 * k),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Expanded(child: Center(child: ChannelLogo(channel: channel, height: (compact ? 36 : 56) * k))),
                    SizedBox(height: 6 * k),
                    Text(channel.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: (compact ? 13 : 14) * k, fontWeight: FontWeight.w400)),
                  ],
                ),
              ),
              if (channel.isLive)
                Positioned(
                  top: 8 * k,
                  right: 8 * k,
                  child: Transform.scale(scale: k.clamp(0.9, 1.5), alignment: Alignment.topRight, child: const LiveBadge()),
                ),
              if (channel.isFree)
                Positioned(
                  top: 8 * k,
                  left: 8 * k,
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: 6 * k, vertical: 2 * k),
                    decoration: BoxDecoration(color: Colors.green.shade700, borderRadius: BorderRadius.circular(8 * k)),
                    child: Text('BURE', style: TextStyle(fontSize: 9 * k, fontWeight: FontWeight.w500)),
                  ),
                ),
            ],
          ),
        ),
      );
    });
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.onSeeAll});
  final String title;
  final VoidCallback? onSeeAll;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
      child: Row(children: [
        Expanded(child: Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w500))),
        if (onSeeAll != null)
          TextButton(
            onPressed: onSeeAll,
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Text('Zote', style: TextStyle(color: MX.orange, fontSize: 18, fontWeight: FontWeight.w500)),
              Icon(Icons.chevron_right, color: MX.orange, size: 28),
            ]),
          ),
      ]),
    );
  }
}

class TeamLogo extends StatelessWidget {
  const TeamLogo({super.key, required this.team, this.size = 44});
  final Team team;
  final double size;
  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: MX.surface2, border: Border.all(color: MX.border, width: 2)),
      child: Text(team.code, style: TextStyle(fontSize: size * 0.28, fontWeight: FontWeight.w500)),
    );
    if (team.logoUrl == null || team.logoUrl!.isEmpty) return fallback;
    return CachedNetworkImage(imageUrl: team.logoUrl!, width: size, height: size, fit: BoxFit.contain, errorWidget: (_, __, ___) => fallback);
  }
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.wifi_off_rounded, size: 56, color: MX.textDim),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center, style: const TextStyle(color: MX.textDim, fontSize: 15)),
          const SizedBox(height: 18),
          ElevatedButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Jaribu Tena')),
        ]),
      ),
    );
  }
}

/// Mobile-money network tile (text wordmarks; swap for licensed logo assets if you have them).
class NetworkTile extends StatelessWidget {
  const NetworkTile({super.key, required this.id, required this.selected, required this.onTap});
  final String id;
  final bool selected;
  final VoidCallback onTap;

  static const names = {'mpesa': 'M-Pesa', 'airtel': 'Airtel Money', 'tigo': 'Mixx by Yas', 'halopesa': 'HaloPesa'};

  @override
  Widget build(BuildContext context) {
    final Widget label = switch (id) {
      'mpesa' => _word([('m-', const Color(0xFFE60000)), ('pesa', const Color(0xFFE60000))], icon: Icons.phone_android, iconColor: const Color(0xFF4CAF50)),
      'airtel' => _word([('airtel', const Color(0xFFE40000))], sub: 'money'),
      'tigo' => _word([('tigo', const Color(0xFF00377B)), (' pesa', const Color(0xFFF5B400))]),
      _ => _word([('halo', const Color(0xFF1B3A8C)), ('pesa', const Color(0xFFF39200))]),
    };
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 64,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? MX.orange : Colors.transparent, width: 3),
          boxShadow: selected ? [BoxShadow(color: MX.orange.withAlpha(110), blurRadius: 12)] : null,
        ),
        child: Stack(children: [
          Center(child: FittedBox(fit: BoxFit.scaleDown, child: label)),
          if (selected) const Positioned(right: 0, top: 2, child: Icon(Icons.check_circle, color: MX.orange, size: 16)),
        ]),
      ),
    );
  }

  Widget _word(List<(String, Color)> parts, {String? sub, IconData? icon, Color? iconColor}) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (icon != null) Icon(icon, color: iconColor, size: 18),
      RichText(
        text: TextSpan(
          children: [for (final p in parts) TextSpan(text: p.$1, style: TextStyle(color: p.$2, fontSize: 20, fontWeight: FontWeight.w800))],
        ),
      ),
      if (sub != null) Text(sub, style: const TextStyle(color: Color(0xFFE40000), fontSize: 11, fontWeight: FontWeight.w600, height: 0.9)),
    ]);
  }
}

void showSnack(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}
