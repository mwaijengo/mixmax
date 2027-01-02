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
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const MixMaxLogo(size: 26),
                const SizedBox(height: 2),
                Text(subtitle, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: MX.textDim)),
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
      padding: EdgeInsets.symmetric(horizontal: small ? 6 : 8, vertical: small ? 2 : 3),
      decoration: BoxDecoration(color: MX.live, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: small ? 5 : 6, height: small ? 5 : 6, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
        const SizedBox(width: 3),
        Text('LIVE', style: TextStyle(color: Colors.white, fontSize: small ? 8.5 : 10.5, fontWeight: FontWeight.w600)),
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
            TextSpan(text: main, style: TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, letterSpacing: -0.5)),
            if (rest.isNotEmpty)
              TextSpan(text: ' $rest', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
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
            fit: StackFit.expand,
            children: [
              if (channel.useImage) ..._imageLayout(k) else _logoLayout(k),
              if (channel.isLive)
                Positioned(
                  top: 7 * k,
                  right: 7 * k,
                  child: Transform.scale(scale: k.clamp(0.85, 1.35), alignment: Alignment.topRight, child: const LiveBadge()),
                ),
              if (channel.isFree)
                Positioned(
                  top: 7 * k,
                  left: 7 * k,
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: 5 * k, vertical: 2 * k),
                    decoration: BoxDecoration(color: Colors.green.shade700, borderRadius: BorderRadius.circular(6 * k)),
                    child: Text('BURE', style: TextStyle(fontSize: 8 * k, fontWeight: FontWeight.w600)),
                  ),
                ),
            ],
          ),
        ),
      );
    });
  }

  double _titleSize(double k) => (compact ? 11 : 11.5) * k;

  /// Text / emoji channels: logo in the middle, name underneath.
  Widget _logoLayout(double k) => Padding(
        padding: EdgeInsets.fromLTRB(8 * k, 24 * k, 8 * k, 8 * k),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(child: Center(child: ChannelLogo(channel: channel, height: (compact ? 30 : 40) * k))),
            SizedBox(height: 5 * k),
            Text(channel.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: _titleSize(k), fontWeight: FontWeight.w500, color: const Color(0xFFEAEAEF))),
          ],
        ),
      );

  /// Image channels: the picture is stretched to touch all four edges (nothing is cropped).
  /// Upload images in the card's shape (about 0.86 wide : 1 tall, e.g. 516 x 600) so they
  /// aren't distorted. A fade at the bottom keeps the name readable; falls back to the text layout.
  List<Widget> _imageLayout(double k) {
    return [
      CachedNetworkImage(
        imageUrl: channel.logoUrl!.trim(),
        fit: BoxFit.fill,
        fadeInDuration: const Duration(milliseconds: 150),
        placeholder: (_, _) => const ColoredBox(color: MX.surface2),
        errorWidget: (_, _, _) => _logoLayout(k),
      ),
      // Bottom fade for the name, light top shade for the badges.
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x40000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
            stops: [0, 0.22, 0.68, 1],
          ),
        ),
      ),
        Positioned(
          left: 7 * k,
          right: 7 * k,
          bottom: 6 * k,
          child: Text(
            channel.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: _titleSize(k),
              fontWeight: FontWeight.w600,
              color: Colors.white,
              shadows: const [Shadow(color: Colors.black, blurRadius: 6)],
            ),
          ),
        ),
      ];
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.onSeeAll});
  final String title;
  final VoidCallback? onSeeAll;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 8, 6),
      child: Row(children: [
        Container(width: 3, height: 15, decoration: BoxDecoration(color: MX.orange, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, letterSpacing: -0.2))),
        if (onSeeAll != null)
          TextButton(
            onPressed: onSeeAll,
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Text('Zote', style: TextStyle(color: MX.orange, fontSize: 13, fontWeight: FontWeight.w600)),
              SizedBox(width: 2),
              Icon(Icons.chevron_right, color: MX.orange, size: 18),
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
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.wifi_off_rounded, size: 42, color: MX.textDim),
          const SizedBox(height: 10),
          Text(message, textAlign: TextAlign.center, style: const TextStyle(color: MX.textDim, fontSize: 13.5)),
          const SizedBox(height: 16),
          ElevatedButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh, size: 18), label: const Text('Jaribu Tena')),
        ]),
      ),
    );
  }
}

/// Mobile-money network tile (text wordmarks; swap for licensed logo assets if you have them).
class NetworkTile extends StatelessWidget {
  const NetworkTile({super.key, required this.id, required this.selected, required this.onTap, this.label});
  final String id;
  /// Name from the server, used for networks without a built-in logo.
  final String? label;
  final bool selected;
  final VoidCallback onTap;

  static const names = {'mpesa': 'M-Pesa', 'airtel': 'Airtel Money', 'tigo': 'Mixx by Yas', 'halopesa': 'HaloPesa'};

  @override
  Widget build(BuildContext context) {
    final lowerLabel = (label ?? '').toLowerCase();
    final Widget wordmark = switch (id) {
      'mpesa' => _word([('m-', const Color(0xFFE60000)), ('pesa', const Color(0xFFE60000))], icon: Icons.phone_android, iconColor: const Color(0xFF4CAF50)),
      'airtel' => _word([('airtel', const Color(0xFFE40000))], sub: 'money'),
      'tigo' || 'yas' => lowerLabel.contains('tigo')
          ? _word([('tigo', const Color(0xFF00377B)), (' pesa', const Color(0xFFF5B400))])
          : _word([('Mixx', const Color(0xFF00377B))], sub: 'by Yas', subColor: const Color(0xFFF5B400)),
      'halopesa' => _word([('halo', const Color(0xFF1B3A8C)), ('pesa', const Color(0xFFF39200))]),
      _ => _word([(label ?? names[id] ?? id, const Color(0xFF222222))]),
    };
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? MX.orange : Colors.transparent, width: 2.5),
          boxShadow: selected ? [BoxShadow(color: MX.orange.withAlpha(110), blurRadius: 10)] : null,
        ),
        child: Stack(children: [
          Center(child: FittedBox(fit: BoxFit.scaleDown, child: wordmark)),
          if (selected) const Positioned(right: 0, top: 2, child: Icon(Icons.check_circle, color: MX.orange, size: 14)),
        ]),
      ),
    );
  }

  Widget _word(List<(String, Color)> parts, {String? sub, Color? subColor, IconData? icon, Color? iconColor}) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (icon != null) Icon(icon, color: iconColor, size: 14),
      RichText(
        text: TextSpan(
          children: [for (final p in parts) TextSpan(text: p.$1, style: TextStyle(color: p.$2, fontSize: 15, fontWeight: FontWeight.w800))],
        ),
      ),
      if (sub != null) Text(sub, style: TextStyle(color: subColor ?? const Color(0xFFE40000), fontSize: 9.5, fontWeight: FontWeight.w700, height: 0.95)),
    ]);
  }
}

/// Renders enabled payment networks in a single row (up to 4) or wraps cleanly into rows if more are added.
class NetworkSelector extends StatelessWidget {
  const NetworkSelector({
    super.key,
    required this.networks,
    required this.selectedId,
    required this.onSelect,
    this.spacing = 8,
  });

  final List<PayNetwork> networks;
  final String? selectedId;
  final ValueChanged<String> onSelect;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    if (networks.length <= 4) {
      return Row(children: [
        for (var i = 0; i < networks.length; i++) ...[
          if (i > 0) SizedBox(width: spacing),
          Expanded(
            child: NetworkTile(
              id: networks[i].id,
              label: networks[i].name,
              selected: selectedId == networks[i].id,
              onTap: () => onSelect(networks[i].id),
            ),
          ),
        ],
      ]);
    }
    return LayoutBuilder(builder: (_, c) {
      const cols = 3;
      final tileW = (c.maxWidth - spacing * (cols - 1)) / cols;
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: [
          for (final n in networks)
            SizedBox(
              width: tileW,
              child: NetworkTile(
                id: n.id,
                label: n.name,
                selected: selectedId == n.id,
                onTap: () => onSelect(n.id),
              ),
            ),
        ],
      );
    });
  }
}

void showSnack(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}
