import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';
import 'player_launcher.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    if (s.error != null && s.channels.isEmpty) {
      return SafeArea(child: ErrorView(message: s.error!, onRetry: s.refreshAll));
    }
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: MX.orange,
        onRefresh: s.refreshAll,
        child: CustomScrollView(slivers: [
          SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.only(top: 12), child: _BannerCarousel(banners: s.banners))),
          SliverToBoxAdapter(child: SectionHeader(title: 'Chaneli za Bure', onSeeAll: () => s.goToTab(1))),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: ChannelGrid.hPad),
            sliver: SliverGrid(
              gridDelegate: ChannelGrid.delegate,
              delegate: SliverChildBuilderDelegate(
                (ctx, i) => ChannelCard(channel: s.featured[i], onTap: () => openChannel(ctx, s.featured[i])),
                // Whole rows of 3 only (max 2 rows), so the arrangement is always tidy.
                childCount: _fullRows(s.featured.length, maxRows: 2),
              ),
            ),
          ),
          SliverToBoxAdapter(child: SectionHeader(title: 'Vituo Vyote', onSeeAll: () => s.goToTab(1))),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(ChannelGrid.hPad, 0, ChannelGrid.hPad, 24),
            sliver: SliverGrid(
              gridDelegate: ChannelGrid.delegate,
              delegate: SliverChildBuilderDelegate(
                (ctx, i) {
                  final list = s.channels.where((c) => !c.isFeatured).toList();
                  return ChannelCard(channel: list[i], onTap: () => openChannel(ctx, list[i]));
                },
                childCount: s.channels.where((c) => !c.isFeatured).length,
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Number of items to show so the 3-column grid ends on a full row (never an orphan card).
int _fullRows(int count, {int maxRows = 2}) {
  const cols = ChannelGrid.columns;
  if (count < cols) return count;
  final rows = (count ~/ cols).clamp(1, maxRows);
  return rows * cols;
}

class _BannerCarousel extends StatefulWidget {
  const _BannerCarousel({required this.banners});
  final List<BannerItem> banners;
  @override
  State<_BannerCarousel> createState() => _BannerCarouselState();
}

class _BannerCarouselState extends State<_BannerCarousel> {
  final _pc = PageController();
  int _index = 0;
  Timer? _auto;

  @override
  void initState() {
    super.initState();
    _auto = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || widget.banners.length < 2 || !_pc.hasClients) return;
      _pc.animateToPage((_index + 1) % widget.banners.length, duration: const Duration(milliseconds: 450), curve: Curves.easeOut);
    });
  }

  @override
  void dispose() {
    _auto?.cancel();
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.banners.isEmpty) return const SizedBox(height: 8);
    return Column(children: [
      LayoutBuilder(
        builder: (ctx, c) => SizedBox(
          // Original 2.35:1 banner height plus 50px.
          height: (c.maxWidth - 28) / 2.35 + 50,
          child: PageView.builder(
            controller: _pc,
            itemCount: widget.banners.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (ctx, i) => Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: _BannerCard(item: widget.banners[i])),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < widget.banners.length; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            margin: const EdgeInsets.symmetric(horizontal: 4),
            width: i == _index ? 34 : 12,
            height: 12,
            decoration: BoxDecoration(color: i == _index ? MX.orange : const Color(0xFF6B6B70), borderRadius: BorderRadius.circular(8)),
          ),
      ]),
    ]);
  }
}

class _BannerCard extends StatelessWidget {
  const _BannerCard({required this.item});
  final BannerItem item;

  @override
  Widget build(BuildContext context) {
    final s = context.read<AppState>();
    final channel = s.channelById(item.channelId);
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Stack(fit: StackFit.expand, children: [
        // Background: remote image if set, otherwise branded sunset gradient.
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF3A1200), Color(0xFFB84A00), Color(0xFFFF8A1F)],
            ),
          ),
        ),
        if (item.imageUrl != null && item.imageUrl!.isNotEmpty)
          CachedNetworkImage(imageUrl: item.imageUrl!, fit: BoxFit.cover, errorWidget: (_, __, ___) => const SizedBox())
        else
          const Positioned(right: -20, bottom: -30, child: Icon(Icons.live_tv_rounded, size: 220, color: Color(0x33FFFFFF))),
        // Plain banner: no text, no button. Tapping still opens the banner's channel.
        Positioned.fill(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(onTap: channel == null ? () => s.goToTab(1) : () => openChannel(context, channel)),
          ),
        ),
      ]),
    );
  }
}
