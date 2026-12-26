import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../core/wallpaper_service.dart';

/// Full-screen swipeable editorial wallpaper viewer with Lock Screen preview,
/// color palette exploration, Save to Gallery, and Set Wallpaper (Home / Lock / Both).
class WallpaperViewerScreen extends StatefulWidget {
  const WallpaperViewerScreen({
    super.key,
    required this.items,
    required this.initialIndex,
    this.onNeedMore,
    this.onColorTap,
  });

  final List<WallpaperItem> items;
  final int initialIndex;
  final Future<List<WallpaperItem>> Function()? onNeedMore;
  final void Function(String hex)? onColorTap;

  @override
  State<WallpaperViewerScreen> createState() => _WallpaperViewerScreenState();
}

class _WallpaperViewerScreenState extends State<WallpaperViewerScreen> {
  late final PageController _pageController;
  late List<WallpaperItem> _items;
  late int _index;

  bool _hudVisible = true;
  bool _lockPreview = false;
  bool _applying = false;
  bool _saving = false;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _items = List<WallpaperItem>.from(widget.items);
    _index = widget.initialIndex.clamp(0, _items.isEmpty ? 0 : _items.length - 1);
    _pageController = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  WallpaperItem get _current => _items[_index];

  Future<void> _maybeLoadMore(int idx) async {
    if (_loadingMore || widget.onNeedMore == null) return;
    if (idx < _items.length - 4) return;
    _loadingMore = true;
    try {
      final updated = await widget.onNeedMore!();
      if (mounted && updated.length > _items.length) {
        setState(() => _items = List<WallpaperItem>.from(updated));
      }
    } finally {
      _loadingMore = false;
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          backgroundColor: error ? const Color(0xFF4A1818) : MX.surface2,
          content: Row(
            children: [
              Icon(
                error ? Icons.error_outline_rounded : Icons.check_circle_rounded,
                color: error ? Colors.redAccent : MX.orange,
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(msg)),
            ],
          ),
        ),
      );
  }

  Future<void> _saveCurrent() async {
    if (_saving || _applying) return;
    setState(() => _saving = true);
    try {
      await WallpaperPlatform.saveWallpaper(
        _current.fullUrl,
        name: 'mixmax_${_current.id}',
      );
      HapticFeedback.mediumImpact();
      _snack('Saved to Gallery (Pictures/MixMax Wallpapers)');
    } catch (e) {
      _snack('Could not save wallpaper: $e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _chooseApplyTarget() async {
    if (_applying || _saving) return;
    final target = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: MX.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Set Wallpaper',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              const Text(
                'Choose where to apply this high-resolution wallpaper',
                style: TextStyle(color: MX.textDim, fontSize: 13),
              ),
              const SizedBox(height: 16),
              _ApplyOption(
                icon: Icons.home_rounded,
                title: 'Home Screen',
                subtitle: 'Set as your main background',
                onTap: () => Navigator.pop(ctx, 'home'),
              ),
              const SizedBox(height: 8),
              _ApplyOption(
                icon: Icons.lock_rounded,
                title: 'Lock Screen',
                subtitle: 'Set as your lock screen artwork',
                onTap: () => Navigator.pop(ctx, 'lock'),
              ),
              const SizedBox(height: 8),
              _ApplyOption(
                icon: Icons.smartphone_rounded,
                title: 'Home & Lock Screen',
                subtitle: 'Apply seamlessly to both screens',
                highlighted: true,
                onTap: () => Navigator.pop(ctx, 'both'),
              ),
            ],
          ),
        ),
      ),
    );
    if (target == null || !mounted) return;
    setState(() => _applying = true);
    try {
      await WallpaperPlatform.setWallpaper(_current.fullUrl, target: target);
      HapticFeedback.heavyImpact();
      final label = switch (target) {
        'home' => 'Home Screen wallpaper updated!',
        'lock' => 'Lock Screen wallpaper updated!',
        _ => 'Home & Lock Screen wallpaper updated!',
      };
      _snack(label);
    } catch (e) {
      _snack('Could not set wallpaper: $e', error: true);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  String _formatCount(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
    return '$n';
  }

  @override
  Widget build(BuildContext context) {
    final favs = context.watch<WallpaperFavorites>();
    final item = _current;
    final isFav = favs.isFavorite(item.id);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Swipeable full-bleed wallpaper pager
          PageView.builder(
            controller: _pageController,
            itemCount: _items.length,
            onPageChanged: (i) {
              setState(() => _index = i);
              _maybeLoadMore(i);
            },
            itemBuilder: (_, i) {
              final w = _items[i];
              return GestureDetector(
                onTap: () => setState(() {
                  if (_lockPreview) {
                    _lockPreview = false;
                    _hudVisible = true;
                  } else {
                    _hudVisible = !_hudVisible;
                  }
                }),
                child: InteractiveViewer(
                  minScale: 1.0,
                  maxScale: 3.0,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Instant low-res thumbnail backdrop while full 4K image streams in
                      CachedNetworkImage(
                        imageUrl: w.thumbUrl,
                        fit: BoxFit.cover,
                        placeholder: (_, _) => ColoredBox(color: w.accentColor.withAlpha(80)),
                        errorWidget: (_, _, _) => const ColoredBox(color: Color(0xFF121216)),
                      ),
                      CachedNetworkImage(
                        imageUrl: w.fullUrl,
                        fit: BoxFit.cover,
                        fadeInDuration: const Duration(milliseconds: 220),
                        placeholder: (_, _) => const SizedBox.shrink(),
                        errorWidget: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

          // Realistic Lock Screen Clock Preview Overlay
          if (_lockPreview) const _LockScreenOverlay(),

          // Top gradient & bar
          AnimatedOpacity(
            opacity: _hudVisible && !_lockPreview ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: IgnorePointer(
              ignoring: !_hudVisible || _lockPreview,
              child: Align(
                alignment: Alignment.topCenter,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xCC000000), Color(0x00000000)],
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                      child: Row(
                        children: [
                          _GlassIconButton(
                            icon: Icons.arrow_back_rounded,
                            tooltip: 'Back',
                            onTap: () => Navigator.of(context).pop(),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black.withAlpha(140),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: Colors.white.withAlpha(35)),
                            ),
                            child: Text(
                              '${item.qualityBadge} · ${item.resolution}',
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, letterSpacing: 0.3),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _GlassIconButton(
                            icon: Icons.lock_clock_rounded,
                            tooltip: 'Preview Lock Screen',
                            onTap: () => setState(() => _lockPreview = true),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Exit Lock Screen Preview pill
          if (_lockPreview)
            Positioned(
              bottom: 36,
              left: 0,
              right: 0,
              child: Center(
                child: GestureDetector(
                  onTap: () => setState(() => _lockPreview = false),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.black.withAlpha(180),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: Colors.white.withAlpha(50)),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.close_rounded, size: 16, color: Colors.white),
                        SizedBox(width: 6),
                        Text('Exit Lock Preview', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Bottom editorial info + action dock
          AnimatedOpacity(
            opacity: _hudVisible && !_lockPreview ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: IgnorePointer(
              ignoring: !_hudVisible || _lockPreview,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Color(0xEE0B0B0D), Color(0xBB0B0B0D), Color(0x00000000)],
                      stops: [0.0, 0.72, 1.0],
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 28, 16, 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                decoration: BoxDecoration(
                                  color: MX.orange.withAlpha(40),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: MX.orange.withAlpha(140)),
                                ),
                                child: Text(
                                  item.category.toUpperCase(),
                                  style: const TextStyle(
                                    color: MX.orange,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.9,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              if (item.views > 0) ...[
                                const Icon(Icons.visibility_outlined, size: 14, color: MX.textDim),
                                const SizedBox(width: 4),
                                Text(_formatCount(item.views), style: const TextStyle(color: MX.textDim, fontSize: 12)),
                              ],
                              if (item.favorites > 0) ...[
                                const SizedBox(width: 12),
                                const Icon(Icons.favorite_rounded, size: 13, color: Colors.redAccent),
                                const SizedBox(width: 4),
                                Text(_formatCount(item.favorites), style: const TextStyle(color: MX.textDim, fontSize: 12)),
                              ],
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.2),
                          ),
                          if (item.colors.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                const Text('Palette', style: TextStyle(color: MX.textDim, fontSize: 11.5)),
                                const SizedBox(width: 8),
                                for (final hex in item.colors.take(6))
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: GestureDetector(
                                      onTap: widget.onColorTap == null
                                          ? null
                                          : () {
                                              Navigator.of(context).pop();
                                              widget.onColorTap!(hex.replaceAll('#', ''));
                                            },
                                      child: Container(
                                        width: 22,
                                        height: 22,
                                        decoration: BoxDecoration(
                                          color: _hexToColor(hex),
                                          shape: BoxShape.circle,
                                          border: Border.all(color: Colors.white.withAlpha(110), width: 1.5),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              _GlassActionSquare(
                                icon: isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                color: isFav ? Colors.redAccent : Colors.white,
                                tooltip: isFav ? 'Remove from Saved' : 'Save to Favorites',
                                onTap: () async {
                                  HapticFeedback.lightImpact();
                                  final added = await favs.toggle(item);
                                  _snack(added ? 'Added to Saved collection' : 'Removed from Saved');
                                },
                              ),
                              const SizedBox(width: 10),
                              _GlassActionSquare(
                                icon: Icons.download_rounded,
                                loading: _saving,
                                tooltip: 'Save to Gallery',
                                onTap: _saveCurrent,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: SizedBox(
                                  height: 50,
                                  child: ElevatedButton.icon(
                                    onPressed: _applying ? null : _chooseApplyTarget,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: MX.orange,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                    ),
                                    icon: _applying
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                                          )
                                        : const Icon(Icons.wallpaper_rounded, size: 20),
                                    label: Text(
                                      _applying ? 'Applying…' : 'Set Wallpaper',
                                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Color _hexToColor(String hex) {
  final c = hex.replaceAll('#', '').trim();
  final v = int.tryParse('FF$c', radix: 16);
  return v == null ? MX.surface2 : Color(v);
}

class _GlassIconButton extends StatelessWidget {
  const _GlassIconButton({required this.icon, required this.onTap, this.tooltip});
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip ?? '',
      child: Material(
        color: Colors.black.withAlpha(140),
        shape: CircleBorder(side: BorderSide(color: Colors.white.withAlpha(35))),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(width: 42, height: 42, child: Icon(icon, size: 20, color: Colors.white)),
        ),
      ),
    );
  }
}

class _GlassActionSquare extends StatelessWidget {
  const _GlassActionSquare({
    required this.icon,
    required this.onTap,
    this.color = Colors.white,
    this.loading = false,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final Color color;
  final bool loading;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip ?? '',
      child: Material(
        color: Colors.white.withAlpha(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withAlpha(36)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: loading ? null : onTap,
          child: SizedBox(
            width: 50,
            height: 50,
            child: Center(
              child: loading
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Icon(icon, color: color, size: 22),
            ),
          ),
        ),
      ),
    );
  }
}

class _ApplyOption extends StatelessWidget {
  const _ApplyOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.highlighted = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: highlighted ? MX.orange.withAlpha(28) : MX.surface2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: highlighted ? MX.orange : MX.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: (highlighted ? MX.orange : Colors.white).withAlpha(28),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: highlighted ? MX.orange : Colors.white, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                    Text(subtitle, style: const TextStyle(fontSize: 12, color: MX.textDim)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: highlighted ? MX.orange : MX.textDim),
            ],
          ),
        ),
      ),
    );
  }
}

class _LockScreenOverlay extends StatelessWidget {
  const _LockScreenOverlay();

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final dateText = '${weekdays[now.weekday - 1]}, ${months[now.month - 1]} ${now.day}';

    return IgnorePointer(
      child: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 54),
            Icon(Icons.lock_outline_rounded, size: 22, color: Colors.white.withAlpha(220)),
            const SizedBox(height: 10),
            Text(
              '$hh:$mm',
              style: TextStyle(
                fontSize: 72,
                fontWeight: FontWeight.w200,
                height: 1.0,
                letterSpacing: -2,
                color: Colors.white,
                shadows: [Shadow(color: Colors.black.withAlpha(110), blurRadius: 16)],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              dateText,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: Colors.white.withAlpha(235),
                shadows: [Shadow(color: Colors.black.withAlpha(120), blurRadius: 10)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
