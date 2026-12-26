import 'dart:async';
import 'dart:math';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../core/wallpaper_service.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';
import 'wallpaper_viewer_screen.dart';

/// Complete Wallpapers Magazine UI shown when admin turns Magazine Mode ON.
/// Pure editorial wallpaper experience: Cover Stories, Unlimited Infinite Feed,
/// 16+ Categories, Instant Search, Explore by Color, Favorites, Set & Save.
class WallpaperMagazineShell extends StatefulWidget {
  const WallpaperMagazineShell({super.key});

  @override
  State<WallpaperMagazineShell> createState() => _WallpaperMagazineShellState();
}

class _WallpaperMagazineShellState extends State<WallpaperMagazineShell> {
  int _tab = 0;
  DateTime? _lastBack;
  final WallpaperService _service = WallpaperService();

  static const _navItems = [
    (Icons.auto_awesome_mosaic_rounded, Icons.auto_awesome_mosaic_outlined, 'Magazine'),
    (Icons.grid_view_rounded, Icons.grid_view_outlined, 'Categories'),
    (Icons.favorite_rounded, Icons.favorite_border_rounded, 'Saved'),
  ];

  void _openColorCollection(String hex, {String? label}) {
    final clean = hex.replaceAll('#', '').toLowerCase();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WallpaperCollectionScreen(
          service: _service,
          title: label ?? '#${clean.toUpperCase()} Palette',
          subtitle: 'Unlimited wallpapers matched to this color',
          colorHex: clean,
          accent: _colorFromHex(clean),
        ),
      ),
    );
  }

  void _openCategory(WallpaperCategory cat) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WallpaperCollectionScreen(
          service: _service,
          title: cat.name,
          subtitle: cat.subtitle,
          query: cat.query,
          colorHex: cat.colorHex,
          accent: cat.accentEnd,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final favCount = context.watch<WallpaperFavorites>().count;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_tab != 0) {
          setState(() => _tab = 0);
          return;
        }
        final now = DateTime.now();
        if (_lastBack != null && now.difference(_lastBack!) < const Duration(seconds: 2)) {
          SystemNavigator.pop();
          return;
        }
        _lastBack = now;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Press back again to exit'), duration: Duration(seconds: 2)),
        );
      },
      child: Scaffold(
        backgroundColor: MX.bg,
        body: IndexedStack(
          index: _tab,
          children: [
            _MagazineHomeTab(
              service: _service,
              onOpenCategory: _openCategory,
              onOpenColor: _openColorCollection,
              onSeeAllCategories: () => setState(() => _tab = 1),
            ),
            _CategoriesTab(
              service: _service,
              onOpenCategory: _openCategory,
              onOpenColor: _openColorCollection,
            ),
            _FavoritesTab(
              onBrowseMagazine: () => setState(() => _tab = 0),
              onOpenColor: _openColorCollection,
            ),
          ],
        ),
        bottomNavigationBar: _MagazineBottomBar(
          index: _tab,
          favCount: favCount,
          items: _navItems,
          onTap: (i) => setState(() => _tab = i),
        ),
      ),
    );
  }
}

/* ============================================================================
 *  TAB 1: EDITORIAL MAGAZINE HOME (Cover Stories + Collections + Unlimited Feed)
 * ============================================================================ */

class _MagazineHomeTab extends StatefulWidget {
  const _MagazineHomeTab({
    required this.service,
    required this.onOpenCategory,
    required this.onOpenColor,
    required this.onSeeAllCategories,
  });

  final WallpaperService service;
  final ValueChanged<WallpaperCategory> onOpenCategory;
  final void Function(String hex, {String? label}) onOpenColor;
  final VoidCallback onSeeAllCategories;

  @override
  State<_MagazineHomeTab> createState() => _MagazineHomeTabState();
}

class _MagazineHomeTabState extends State<_MagazineHomeTab> {
  final ScrollController _scroll = ScrollController();
  final PageController _coverController = PageController(viewportFraction: 0.86);

  List<WallpaperItem> _covers = [];
  List<WallpaperItem> _items = [];
  WallpaperSort _sort = WallpaperSort.featured;
  int _page = 0;
  bool _hasMore = true;
  bool _initialLoading = true;
  bool _loadingMore = false;
  String? _seed;
  String? _error;
  int _coverIndex = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadInitial();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _coverController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 520) {
      _loadNextPage();
    }
  }

  String _randomSeed() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random();
    return List.generate(6, (_) => chars[r.nextInt(chars.length)]).join();
  }

  Future<void> _loadInitial({bool refreshConfig = false}) async {
    if (refreshConfig && mounted) {
      context.read<AppState>().refreshConfig();
    }
    setState(() {
      _initialLoading = _items.isEmpty;
      _error = null;
      _page = 0;
      _hasMore = true;
      _seed = _sort == WallpaperSort.shuffle ? _randomSeed() : null;
    });
    try {
      final results = await Future.wait([
        if (_covers.isEmpty || refreshConfig)
          widget.service.fetch(page: 1, sort: WallpaperSort.featured, categoryLabel: 'Cover Story'),
        widget.service.fetch(page: 1, sort: _sort, seed: _seed, categoryLabel: _sort.label),
      ]);
      if (!mounted) return;
      final feedPage = results.last;
      final coverPage = results.length > 1 ? results.first : null;
      setState(() {
        if (coverPage != null && coverPage.items.isNotEmpty) {
          _covers = coverPage.items.take(8).toList();
        } else if (_covers.isEmpty && feedPage.items.isNotEmpty) {
          _covers = feedPage.items.take(6).toList();
        }
        _items = feedPage.items;
        _page = feedPage.page;
        _hasMore = feedPage.hasMore;
        _seed = feedPage.seed ?? _seed;
        _initialLoading = false;
        if (_items.isEmpty) _error = 'Could not load wallpapers. Pull down to try again.';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _initialLoading = false;
          if (_items.isEmpty) _error = 'No internet connection. Pull down to retry.';
        });
      }
    }
  }

  Future<List<WallpaperItem>> _loadNextPage() async {
    if (_loadingMore || !_hasMore || _initialLoading) return _items;
    setState(() => _loadingMore = true);
    try {
      final res = await widget.service.fetch(
        page: _page + 1,
        sort: _sort,
        seed: _seed,
        categoryLabel: _sort.label,
      );
      if (!mounted) return _items;
      final existing = _items.map((e) => e.id).toSet();
      final fresh = [for (final w in res.items) if (!existing.contains(w.id)) w];
      setState(() {
        _items = [..._items, ...fresh];
        _page = res.page;
        _hasMore = res.hasMore && res.items.isNotEmpty;
        _seed = res.seed ?? _seed;
      });
    } catch (_) {
      // Keep current items; user can continue scrolling to retry.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
    return _items;
  }

  void _changeSort(WallpaperSort sort) {
    if (_sort == sort && sort != WallpaperSort.shuffle) return;
    setState(() {
      _sort = sort;
      _items = [];
    });
    _loadInitial();
  }

  void _openViewer(List<WallpaperItem> list, int index, {bool paginate = true}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WallpaperViewerScreen(
          items: list,
          initialIndex: index,
          onNeedMore: paginate ? _loadNextPage : null,
          onColorTap: (hex) => widget.onOpenColor(hex),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: MX.orange,
        onRefresh: () => _loadInitial(refreshConfig: true),
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            // Magazine Masthead
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              const MixMaxLogo(size: 26),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: MX.orange.withAlpha(32),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: MX.orange.withAlpha(120)),
                                ),
                                child: const Text(
                                  'MAGAZINE',
                                  style: TextStyle(
                                    color: MX.orange,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          const Text(
                            'Unlimited 4K & HD Wallpapers Edition',
                            style: TextStyle(color: MX.textDim, fontSize: 12.5, letterSpacing: 0.1),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh edition',
                      onPressed: () => _loadInitial(refreshConfig: true),
                      icon: const Icon(Icons.refresh_rounded, color: MX.textDim),
                    ),
                  ],
                ),
              ),
            ),

            // Featured Cover Stories Carousel
            if (_covers.isNotEmpty)
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    SizedBox(
                      height: 300,
                      child: PageView.builder(
                        controller: _coverController,
                        itemCount: _covers.length,
                        onPageChanged: (i) => setState(() => _coverIndex = i),
                        itemBuilder: (_, i) => Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                          child: _CoverStoryCard(
                            item: _covers[i],
                            issueNumber: i + 1,
                            onTap: () => _openViewer(_covers, i, paginate: false),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < _covers.length; i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            width: i == _coverIndex ? 20 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: i == _coverIndex ? MX.orange : MX.border,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),

            // Curated Categories Rail
            SliverToBoxAdapter(
              child: _MagazineSectionHeader(
                title: 'Collections',
                actionLabel: 'All ${WallpaperCatalog.categories.length}',
                onAction: widget.onSeeAllCategories,
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 84,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  itemCount: WallpaperCatalog.categories.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (_, i) {
                    final cat = WallpaperCatalog.categories[i];
                    return _CategoryMiniCard(
                      category: cat,
                      onTap: () => widget.onOpenCategory(cat),
                    );
                  },
                ),
              ),
            ),

            // Sort Bar + Feed Header
            const SliverToBoxAdapter(
              child: _MagazineSectionHeader(title: 'Unlimited Gallery'),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  itemCount: WallpaperSort.values.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final sort = WallpaperSort.values[i];
                    final selected = _sort == sort;
                    return GestureDetector(
                      onTap: () => _changeSort(sort),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected ? MX.orange : MX.surface,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: selected ? MX.orange : MX.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (sort == WallpaperSort.shuffle) ...[
                              Icon(Icons.shuffle_rounded, size: 14, color: selected ? Colors.white : MX.textDim),
                              const SizedBox(width: 5),
                            ],
                            Text(
                              sort.label,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: selected ? Colors.white : MX.textDim,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 12)),

            // Feed Content
            if (_initialLoading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator(color: MX.orange)),
              )
            else if (_error != null && _items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: ErrorView(message: _error!, onRetry: _loadInitial),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.62,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => _WallpaperTile(
                      item: _items[i],
                      onTap: () => _openViewer(_items, i),
                    ),
                    childCount: _items.length,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: _loadingMore
                        ? const SizedBox(
                            width: 26,
                            height: 26,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: MX.orange),
                          )
                        : _hasMore
                            ? OutlinedButton.icon(
                                onPressed: _loadNextPage,
                                icon: const Icon(Icons.expand_more_rounded),
                                label: const Text('Load more wallpapers'),
                              )
                            : const Text(
                                'You reached the end of this edition',
                                style: TextStyle(color: MX.textDim, fontSize: 12.5),
                              ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/* ============================================================================
 *  TAB 2: CATEGORIES, SEARCH & EXPLORE BY COLOR
 * ============================================================================ */

class _CategoriesTab extends StatefulWidget {
  const _CategoriesTab({
    required this.service,
    required this.onOpenCategory,
    required this.onOpenColor,
  });

  final WallpaperService service;
  final ValueChanged<WallpaperCategory> onOpenCategory;
  final void Function(String hex, {String? label}) onOpenColor;

  @override
  State<_CategoriesTab> createState() => _CategoriesTabState();
}

class _CategoriesTabState extends State<_CategoriesTab> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _resultsScroll = ScrollController();
  Timer? _debounce;

  String _activeQuery = '';
  List<WallpaperItem> _results = [];
  int _page = 0;
  bool _hasMore = true;
  bool _searching = false;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _resultsScroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _resultsScroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_activeQuery.isEmpty) return;
    if (_resultsScroll.position.pixels >= _resultsScroll.position.maxScrollExtent - 500) {
      _loadMoreSearch();
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _activeQuery = '';
        _results = [];
        _searching = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 420), () => _runSearch(trimmed));
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    setState(() {
      _activeQuery = trimmed;
      _searching = true;
      _page = 0;
      _hasMore = true;
    });
    try {
      final res = await widget.service.fetch(
        page: 1,
        query: trimmed,
        sort: WallpaperSort.featured,
        categoryLabel: trimmed,
      );
      if (!mounted || _activeQuery != trimmed) return;
      setState(() {
        _results = res.items;
        _page = res.page;
        _hasMore = res.hasMore;
        _searching = false;
      });
    } catch (_) {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<List<WallpaperItem>> _loadMoreSearch() async {
    if (_loadingMore || !_hasMore || _activeQuery.isEmpty) return _results;
    setState(() => _loadingMore = true);
    try {
      final res = await widget.service.fetch(
        page: _page + 1,
        query: _activeQuery,
        sort: WallpaperSort.featured,
        categoryLabel: _activeQuery,
      );
      if (!mounted) return _results;
      final existing = _results.map((e) => e.id).toSet();
      final fresh = [for (final w in res.items) if (!existing.contains(w.id)) w];
      setState(() {
        _results = [..._results, ...fresh];
        _page = res.page;
        _hasMore = res.hasMore && res.items.isNotEmpty;
      });
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
    return _results;
  }

  void _pickTag(String tag) {
    _searchController.text = tag;
    _runSearch(tag);
  }

  @override
  Widget build(BuildContext context) {
    final inSearch = _activeQuery.isNotEmpty;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Explore & Categories', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
                const SizedBox(height: 10),
                TextField(
                  controller: _searchController,
                  onChanged: _onQueryChanged,
                  onSubmitted: _runSearch,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search unlimited wallpapers (sunset, car, lion…)',
                    prefixIcon: const Icon(Icons.search_rounded, color: MX.textDim),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18, color: MX.textDim),
                            onPressed: () {
                              _searchController.clear();
                              _onQueryChanged('');
                            },
                          )
                        : null,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: inSearch ? _buildSearchResults() : _buildDirectory(),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchResults() {
    if (_searching) {
      return const Center(child: CircularProgressIndicator(color: MX.orange));
    }
    if (_results.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.image_search_rounded, size: 46, color: MX.textDim),
              const SizedBox(height: 10),
              Text('No wallpapers found for "$_activeQuery"', textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              const Text('Try another keyword or browse a category below.', textAlign: TextAlign.center, style: TextStyle(color: MX.textDim, fontSize: 13)),
            ],
          ),
        ),
      );
    }
    return CustomScrollView(
      controller: _resultsScroll,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
            child: Text(
              'Results for "$_activeQuery"',
              style: const TextStyle(color: MX.textDim, fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.62,
            ),
            delegate: SliverChildBuilderDelegate(
              (_, i) => _WallpaperTile(
                item: _results[i],
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => WallpaperViewerScreen(
                      items: _results,
                      initialIndex: i,
                      onNeedMore: _loadMoreSearch,
                      onColorTap: (hex) => widget.onOpenColor(hex),
                    ),
                  ),
                ),
              ),
              childCount: _results.length,
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Center(
              child: _loadingMore
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.2, color: MX.orange))
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDirectory() {
    return CustomScrollView(
      slivers: [
        // Popular tags
        SliverToBoxAdapter(
          child: SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: WallpaperCatalog.trendingTags.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final tag = WallpaperCatalog.trendingTags[i];
                return ActionChip(
                  backgroundColor: MX.surface,
                  side: const BorderSide(color: MX.border),
                  label: Text('#$tag', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                  onPressed: () => _pickTag(tag),
                );
              },
            ),
          ),
        ),

        // Explore by Color
        const SliverToBoxAdapter(child: _MagazineSectionHeader(title: 'Explore by Color')),
        SliverToBoxAdapter(
          child: SizedBox(
            height: 76,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: WallpaperCatalog.colorSwatches.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) {
                final sw = WallpaperCatalog.colorSwatches[i];
                return GestureDetector(
                  onTap: () => widget.onOpenColor(sw.hex, label: sw.name),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: sw.color,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white.withAlpha(70), width: 2),
                          boxShadow: [BoxShadow(color: sw.color.withAlpha(90), blurRadius: 10, offset: const Offset(0, 3))],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(sw.name.split(' ').first, style: const TextStyle(fontSize: 11, color: MX.textDim)),
                    ],
                  ),
                );
              },
            ),
          ),
        ),

        // 16 Editorial Categories Grid
        const SliverToBoxAdapter(child: _MagazineSectionHeader(title: 'All Categories')),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 28),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.45,
            ),
            delegate: SliverChildBuilderDelegate(
              (_, i) => _CategoryGridCard(
                category: WallpaperCatalog.categories[i],
                onTap: () => widget.onOpenCategory(WallpaperCatalog.categories[i]),
              ),
              childCount: WallpaperCatalog.categories.length,
            ),
          ),
        ),
      ],
    );
  }
}

/* ============================================================================
 *  TAB 3: SAVED / FAVORITES COLLECTION
 * ============================================================================ */

class _FavoritesTab extends StatelessWidget {
  const _FavoritesTab({required this.onBrowseMagazine, required this.onOpenColor});
  final VoidCallback onBrowseMagazine;
  final void Function(String hex, {String? label}) onOpenColor;

  @override
  Widget build(BuildContext context) {
    final favs = context.watch<WallpaperFavorites>();
    final items = favs.items;

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Saved Collection', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
                      SizedBox(height: 2),
                      Text('Your favorite wallpapers, ready anytime', style: TextStyle(color: MX.textDim, fontSize: 12.5)),
                    ],
                  ),
                ),
                if (items.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: MX.orange.withAlpha(32),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${items.length}',
                      style: const TextStyle(color: MX.orange, fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 72,
                            height: 72,
                            decoration: BoxDecoration(
                              color: MX.surface,
                              shape: BoxShape.circle,
                              border: Border.all(color: MX.border),
                            ),
                            child: const Icon(Icons.favorite_border_rounded, size: 32, color: MX.orange),
                          ),
                          const SizedBox(height: 16),
                          const Text('No saved wallpapers yet', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 6),
                          const Text(
                            'Tap the heart on any wallpaper in the Magazine to build your personal collection.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: MX.textDim, fontSize: 13.5),
                          ),
                          const SizedBox(height: 20),
                          ElevatedButton.icon(
                            onPressed: onBrowseMagazine,
                            icon: const Icon(Icons.auto_awesome_mosaic_rounded, size: 18),
                            label: const Text('Explore Magazine'),
                          ),
                        ],
                      ),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.62,
                    ),
                    itemCount: items.length,
                    itemBuilder: (_, i) => _WallpaperTile(
                      item: items[i],
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => WallpaperViewerScreen(
                            items: items,
                            initialIndex: i,
                            onColorTap: (hex) => onOpenColor(hex),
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

/* ============================================================================
 *  DEDICATED CATEGORY / COLOR COLLECTION ISSUE SCREEN (UNLIMITED SCROLL)
 * ============================================================================ */

class WallpaperCollectionScreen extends StatefulWidget {
  const WallpaperCollectionScreen({
    super.key,
    required this.service,
    required this.title,
    required this.subtitle,
    this.query,
    this.colorHex,
    this.accent = MX.orange,
  });

  final WallpaperService service;
  final String title;
  final String subtitle;
  final String? query;
  final String? colorHex;
  final Color accent;

  @override
  State<WallpaperCollectionScreen> createState() => _WallpaperCollectionScreenState();
}

class _WallpaperCollectionScreenState extends State<WallpaperCollectionScreen> {
  final ScrollController _scroll = ScrollController();

  List<WallpaperItem> _items = [];
  WallpaperSort _sort = WallpaperSort.featured;
  int _page = 0;
  bool _hasMore = true;
  bool _loading = true;
  bool _loadingMore = false;
  String? _seed;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadInitial();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 520) {
      _loadMore();
    }
  }

  String _randomSeed() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random();
    return List.generate(6, (_) => chars[r.nextInt(chars.length)]).join();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _page = 0;
      _hasMore = true;
      _seed = _sort == WallpaperSort.shuffle ? _randomSeed() : null;
    });
    try {
      final res = await widget.service.fetch(
        page: 1,
        query: widget.query,
        colorHex: widget.colorHex,
        sort: _sort,
        seed: _seed,
        categoryLabel: widget.title,
      );
      if (!mounted) return;
      setState(() {
        _items = res.items;
        _page = res.page;
        _hasMore = res.hasMore;
        _seed = res.seed ?? _seed;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<List<WallpaperItem>> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return _items;
    setState(() => _loadingMore = true);
    try {
      final res = await widget.service.fetch(
        page: _page + 1,
        query: widget.query,
        colorHex: widget.colorHex,
        sort: _sort,
        seed: _seed,
        categoryLabel: widget.title,
      );
      if (!mounted) return _items;
      final existing = _items.map((e) => e.id).toSet();
      final fresh = [for (final w in res.items) if (!existing.contains(w.id)) w];
      setState(() {
        _items = [..._items, ...fresh];
        _page = res.page;
        _hasMore = res.hasMore && res.items.isNotEmpty;
        _seed = res.seed ?? _seed;
      });
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
    return _items;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MX.bg,
      body: RefreshIndicator(
        color: MX.orange,
        onRefresh: _loadInitial,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverAppBar(
              pinned: true,
              expandedHeight: 120,
              backgroundColor: MX.bg,
              flexibleSpace: FlexibleSpaceBar(
                titlePadding: const EdgeInsets.fromLTRB(54, 0, 16, 14),
                title: Text(
                  widget.title,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                background: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [widget.accent.withAlpha(90), MX.bg],
                    ),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(widget.subtitle, style: const TextStyle(color: MX.textDim, fontSize: 13)),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 38,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  itemCount: WallpaperSort.values.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final sort = WallpaperSort.values[i];
                    final selected = _sort == sort;
                    return GestureDetector(
                      onTap: () {
                        setState(() => _sort = sort);
                        _loadInitial();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected ? MX.orange : MX.surface,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: selected ? MX.orange : MX.border),
                        ),
                        child: Text(
                          sort.label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: selected ? Colors.white : MX.textDim,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator(color: MX.orange)),
              )
            else if (_items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: ErrorView(message: 'No wallpapers loaded. Tap to retry.', onRetry: _loadInitial),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.62,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => _WallpaperTile(
                      item: _items[i],
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => WallpaperViewerScreen(
                            items: _items,
                            initialIndex: i,
                            onNeedMore: _loadMore,
                            onColorTap: (hex) => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => WallpaperCollectionScreen(
                                  service: widget.service,
                                  title: '#${hex.toUpperCase()} Palette',
                                  subtitle: 'Unlimited wallpapers matched to this color',
                                  colorHex: hex,
                                  accent: _colorFromHex(hex),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    childCount: _items.length,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: _loadingMore
                        ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.2, color: MX.orange))
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/* ============================================================================
 *  SHARED EDITORIAL CARDS & COMPONENTS
 * ============================================================================ */

class _CoverStoryCard extends StatelessWidget {
  const _CoverStoryCard({required this.item, required this.issueNumber, required this.onTap});
  final WallpaperItem item;
  final int issueNumber;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Material(
        color: MX.surface,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CachedNetworkImage(
                imageUrl: item.thumbUrl,
                fit: BoxFit.cover,
                fadeInDuration: const Duration(milliseconds: 220),
                placeholder: (_, _) => ColoredBox(color: item.accentColor.withAlpha(90)),
                errorWidget: (_, _, _) => const ColoredBox(color: MX.surface2),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x55000000), Color(0x00000000), Color(0xCC0B0B0D)],
                    stops: [0.0, 0.45, 1.0],
                  ),
                ),
              ),
              Positioned(
                top: 14,
                left: 14,
                right: 14,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: MX.orange,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        'ISSUE #0$issueNumber · PICK',
                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.8),
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withAlpha(150),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        item.qualityBadge,
                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -0.3),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text(
                          item.resolution,
                          style: const TextStyle(color: Color(0xFFD4D4DA), fontSize: 12, fontWeight: FontWeight.w500),
                        ),
                        const Spacer(),
                        for (final hex in item.colors.take(4))
                          Container(
                            width: 14,
                            height: 14,
                            margin: const EdgeInsets.only(left: 5),
                            decoration: BoxDecoration(
                              color: _colorFromHex(hex),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white.withAlpha(140), width: 1.2),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WallpaperTile extends StatelessWidget {
  const _WallpaperTile({required this.item, required this.onTap});
  final WallpaperItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final favs = context.watch<WallpaperFavorites>();
    final isFav = favs.isFavorite(item.id);

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Material(
        color: MX.surface,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CachedNetworkImage(
                imageUrl: item.thumbUrl,
                fit: BoxFit.cover,
                fadeInDuration: const Duration(milliseconds: 180),
                placeholder: (_, _) => Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [item.accentColor.withAlpha(90), MX.surface2],
                    ),
                  ),
                ),
                errorWidget: (_, _, _) => const ColoredBox(
                  color: MX.surface2,
                  child: Center(child: Icon(Icons.broken_image_outlined, color: MX.textDim)),
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x45000000), Color(0x00000000), Color(0x99000000)],
                    stops: [0.0, 0.35, 1.0],
                  ),
                ),
              ),
              // Quality badge
              Positioned(
                top: 9,
                left: 9,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withAlpha(155),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white.withAlpha(30)),
                  ),
                  child: Text(
                    item.qualityBadge,
                    style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.4),
                  ),
                ),
              ),
              // Quick favorite button
              Positioned(
                top: 6,
                right: 6,
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    favs.toggle(item);
                  },
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Colors.black.withAlpha(140),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      size: 16,
                      color: isFav ? Colors.redAccent : Colors.white,
                    ),
                  ),
                ),
              ),
              // Subtle resolution / color bar at bottom
              Positioned(
                left: 10,
                right: 10,
                bottom: 9,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.category,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          shadows: [Shadow(color: Colors.black, blurRadius: 6)],
                        ),
                      ),
                    ),
                    if (item.colors.isNotEmpty)
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: _colorFromHex(item.colors.first),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white.withAlpha(160), width: 1),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryMiniCard extends StatelessWidget {
  const _CategoryMiniCard({required this.category, required this.onTap});
  final WallpaperCategory category;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 140,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Material(
          color: category.accent,
          child: InkWell(
            onTap: onTap,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CachedNetworkImage(
                  imageUrl: category.coverUrl,
                  fit: BoxFit.cover,
                  placeholder: (_, _) => const SizedBox.shrink(),
                  errorWidget: (_, _, _) => const SizedBox.shrink(),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [category.accent.withAlpha(200), category.accentEnd.withAlpha(175)],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Icon(category.icon, size: 20, color: Colors.white),
                      Text(
                        category.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryGridCard extends StatelessWidget {
  const _CategoryGridCard({required this.category, required this.onTap});
  final WallpaperCategory category;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Material(
        color: category.accent,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CachedNetworkImage(
                imageUrl: category.coverUrl,
                fit: BoxFit.cover,
                placeholder: (_, _) => const SizedBox.shrink(),
                errorWidget: (_, _, _) => const SizedBox.shrink(),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [category.accent.withAlpha(205), category.accentEnd.withAlpha(170)],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Colors.white.withAlpha(34),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(category.icon, size: 19, color: Colors.white),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          category.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          category.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: Colors.white.withAlpha(215)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MagazineSectionHeader extends StatelessWidget {
  const _MagazineSectionHeader({required this.title, this.actionLabel, this.onAction});
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 16, 10, 8),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 15,
            decoration: BoxDecoration(color: MX.orange, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
          ),
          if (onAction != null && actionLabel != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(actionLabel!, style: const TextStyle(color: MX.orange, fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 2),
                  const Icon(Icons.chevron_right_rounded, color: MX.orange, size: 18),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _MagazineBottomBar extends StatelessWidget {
  const _MagazineBottomBar({
    required this.index,
    required this.favCount,
    required this.items,
    required this.onTap,
  });

  final int index;
  final int favCount;
  final List<(IconData, IconData, String)> items;
  final ValueChanged<int> onTap;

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
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: InkWell(
                    onTap: () => onTap(i),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Badge(
                              isLabelVisible: i == 2 && favCount > 0,
                              backgroundColor: MX.orange,
                              label: Text('$favCount', style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700)),
                              child: Icon(
                                i == index ? items[i].$1 : items[i].$2,
                                size: 22,
                                color: i == index ? MX.orange : MX.textDim,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              items[i].$3,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: i == index ? FontWeight.w600 : FontWeight.w400,
                                color: i == index ? MX.orange : MX.textDim,
                              ),
                            ),
                          ],
                        ),
                        if (i == index)
                          Positioned(
                            top: 0,
                            child: Container(
                              width: 30,
                              height: 2.5,
                              decoration: BoxDecoration(color: MX.orange, borderRadius: BorderRadius.circular(2)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Color _colorFromHex(String hex) {
  final clean = hex.replaceAll('#', '').trim();
  final parsed = int.tryParse('FF$clean', radix: 16);
  return parsed == null ? MX.orange : Color(parsed);
}
