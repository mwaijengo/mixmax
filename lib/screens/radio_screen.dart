import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/tanzania_radio_service.dart';
import '../core/theme.dart';
import '../state/radio_controller.dart';
import '../widgets/common.dart';

class RadioScreen extends StatefulWidget {
  const RadioScreen({super.key});
  @override
  State<RadioScreen> createState() => _RadioScreenState();
}

class _RadioScreenState extends State<RadioScreen> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  String _category = 'all'; // all | favorites | muziki | habari | michezo | dini | burudani

  static const _categories = [
    ('all', 'Zote'),
    ('favorites', 'Vipendwa'),
    ('muziki', 'Muziki'),
    ('habari', 'Habari'),
    ('michezo', 'Michezo'),
    ('dini', 'Dini'),
    ('burudani', 'Burudani'),
  ];

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  List<RadioStation> _filtered(RadioController radio) {
    final q = _search.text.trim().toLowerCase();
    return radio.stations.where((s) {
      if (_category == 'favorites' && !radio.isFavorite(s.id)) return false;
      if (_category != 'all' && _category != 'favorites' && s.category != _category) return false;
      if (q.isNotEmpty) {
        final hay = '${s.name} ${s.city} ${s.frequency ?? ''} ${s.category}'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final radio = context.watch<RadioController>();
    final list = _filtered(radio);

    return SafeArea(
      bottom: false,
      child: Column(children: [
        BrandHeader(
          subtitle: 'Redio za Tanzania · Bure',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: MX.free.withAlpha(32),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: MX.free.withAlpha(150)),
              ),
              child: Text(
                '${radio.stations.length} BURE',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: MX.free),
              ),
            ),
            const SizedBox(width: 8),
            Material(
              color: MX.surface2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: MX.border),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: radio.loadingList ? null : () => radio.loadStations(force: true),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: radio.loadingList
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: MX.orange),
                        )
                      : const Icon(Icons.refresh_rounded, size: 20, color: MX.orange),
                ),
              ),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: TextField(
            controller: _search,
            focusNode: _focus,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(
              hintText: 'Tafuta redio ya Tanzania (Clouds, E-FM, TBC...)',
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _search.clear();
                        setState(() {});
                      },
                    ),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: const BorderSide(color: MX.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: const BorderSide(color: MX.border)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: const BorderSide(color: MX.orange)),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final (id, label) in _categories)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: ChoiceChip(
                    label: Text(
                      id == 'favorites' && radio.favorites.isNotEmpty
                          ? '$label (${radio.favorites.length})'
                          : label,
                    ),
                    selected: _category == id,
                    showCheckmark: false,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _category = id),
                    labelStyle: TextStyle(
                      fontSize: 12.5,
                      fontWeight: _category == id ? FontWeight.w600 : FontWeight.w500,
                      color: Colors.white,
                    ),
                    selectedColor: MX.orange,
                    backgroundColor: MX.surface2,
                    side: BorderSide(color: _category == id ? MX.orange : MX.border),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: RefreshIndicator(
            color: MX.orange,
            onRefresh: () => radio.loadStations(force: true),
            child: list.isEmpty
                ? ListView(children: [
                    const SizedBox(height: 100),
                    Icon(
                      _category == 'favorites' ? Icons.favorite_border_rounded : Icons.radio_rounded,
                      size: 44,
                      color: MX.textDim,
                    ),
                    const SizedBox(height: 10),
                    Center(
                      child: Text(
                        _category == 'favorites'
                            ? 'Bado hujaongeza redio kwenye vipendwa'
                            : 'Hakuna redio iliyopatikana',
                        style: const TextStyle(color: MX.textDim, fontSize: 13.5),
                      ),
                    ),
                  ])
                : GridView.builder(
                    padding: EdgeInsets.fromLTRB(
                      ChannelGrid.hPad,
                      8,
                      ChannelGrid.hPad,
                      radio.current != null ? 16 : 24,
                    ),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 9,
                      crossAxisSpacing: 9,
                      childAspectRatio: 0.84,
                    ),
                    itemCount: list.length,
                    itemBuilder: (ctx, i) {
                      final station = list[i];
                      final isCurrent = radio.current?.id == station.id;
                      return _RadioStationCard(
                        station: station,
                        isCurrent: isCurrent,
                        isPlaying: isCurrent && radio.playing,
                        isBuffering: isCurrent && radio.buffering,
                        isFavorite: radio.isFavorite(station.id),
                        onTap: () {
                          if (isCurrent) {
                            showRadioNowPlayingSheet(ctx);
                          } else {
                            radio.playStation(station);
                          }
                        },
                        onToggleFavorite: () => radio.toggleFavorite(station.id),
                      );
                    },
                  ),
          ),
        ),
      ]),
    );
  }
}

class _RadioStationCard extends StatelessWidget {
  const _RadioStationCard({
    required this.station,
    required this.isCurrent,
    required this.isPlaying,
    required this.isBuffering,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
  });

  final RadioStation station;
  final bool isCurrent;
  final bool isPlaying;
  final bool isBuffering;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isCurrent ? MX.orange.withAlpha(24) : MX.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: isCurrent ? MX.orange : MX.border, width: isCurrent ? 1.5 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(7, 6, 7, 7),
          child: Column(children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: isCurrent ? MX.live : MX.free,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  isCurrent ? 'LIVE' : 'BURE',
                  style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: onToggleFavorite,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    size: 16,
                    color: isFavorite ? MX.live : MX.textDim,
                  ),
                ),
              ),
            ]),
            Expanded(
              child: Center(
                child: Stack(alignment: Alignment.center, children: [
                  _StationArtwork(station: station, size: 52),
                  if (isBuffering)
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Padding(
                        padding: EdgeInsets.all(14),
                        child: CircularProgressIndicator(strokeWidth: 2.5, color: MX.orange),
                      ),
                    )
                  else if (isPlaying)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: MX.orange,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const _MiniEqualizer(color: Colors.white, height: 11),
                      ),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              station.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                color: isCurrent ? MX.orange : MX.text,
              ),
            ),
            Text(
              station.frequency ?? station.city,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 9.5, color: MX.textDim),
            ),
          ]),
        ),
      ),
    );
  }
}

class _StationArtwork extends StatelessWidget {
  const _StationArtwork({required this.station, required this.size});
  final RadioStation station;
  final double size;

  static const _palettes = [
    [Color(0xFFFF6A00), Color(0xFFB83A00)],
    [Color(0xFF0077FF), Color(0xFF003B8E)],
    [Color(0xFF16A34A), Color(0xFF0B5E2A)],
    [Color(0xFF9333EA), Color(0xFF581C87)],
    [Color(0xFFE11D48), Color(0xFF881337)],
    [Color(0xFF0891B2), Color(0xFF164E63)],
  ];

  Widget _monogram() {
    final palette = _palettes[station.name.hashCode.abs() % _palettes.length];
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: palette),
        borderRadius: BorderRadius.circular(size * 0.24),
      ),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(Icons.radio_rounded, size: size * 0.36, color: Colors.white.withAlpha(235)),
        Text(
          station.initials,
          style: TextStyle(fontSize: size * 0.23, fontWeight: FontWeight.w800, color: Colors.white, height: 1.05),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final logo = station.logoUrl;
    if (logo == null || logo.isEmpty) return _monogram();
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.24),
      child: Container(
        width: size,
        height: size,
        color: MX.surface2,
        child: CachedNetworkImage(
          imageUrl: logo,
          width: size,
          height: size,
          fit: BoxFit.cover,
          placeholder: (_, _) => _monogram(),
          errorWidget: (_, _, _) => _monogram(),
        ),
      ),
    );
  }
}

/// Persistent mini-player bar shown above the bottom navigation bar across all tabs
/// whenever a Tanzanian radio station is active.
class RadioMiniPlayer extends StatelessWidget {
  const RadioMiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final radio = context.watch<RadioController>();
    final station = radio.current;
    if (station == null) return const SizedBox.shrink();

    final subtitle = radio.error != null
        ? radio.error!
        : radio.buffering
            ? 'Inaunganisha na kituo...'
            : radio.nowPlayingTitle.isNotEmpty
                ? radio.nowPlayingTitle
                : 'LIVE · ${station.subtitle}';

    return Material(
      color: const Color(0xFF1A1A20),
      child: InkWell(
        onTap: () => showRadioNowPlayingSheet(context),
        child: Container(
          decoration: const BoxDecoration(
            border: Border(
              top: BorderSide(color: MX.orange, width: 1.5),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
          child: Row(children: [
            _StationArtwork(station: station, size: 42),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  if (radio.playing) ...[
                    const _MiniEqualizer(color: MX.orange, height: 11),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      station.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ]),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: radio.error != null ? MX.live : MX.textDim,
                  ),
                ),
              ]),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 22,
              icon: const Icon(Icons.skip_previous_rounded),
              onPressed: radio.previous,
            ),
            radio.buffering
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10),
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5, color: MX.orange),
                    ),
                  )
                : IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 28,
                    color: MX.orange,
                    icon: Icon(radio.playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded),
                    onPressed: radio.togglePlayPause,
                  ),
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 22,
              icon: const Icon(Icons.skip_next_rounded),
              onPressed: radio.next,
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 20,
              color: MX.textDim,
              icon: const Icon(Icons.close_rounded),
              onPressed: radio.stop,
            ),
          ]),
        ),
      ),
    );
  }
}

void showRadioNowPlayingSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: MX.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => Consumer<RadioController>(
      builder: (ctx, radio, _) {
        final station = radio.current;
        if (station == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
          });
          return const SizedBox.shrink();
        }
        final fav = radio.isFavorite(station.id);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: radio.playing ? MX.live.withAlpha(35) : MX.free.withAlpha(35),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (radio.playing) ...[
                      const _MiniEqualizer(color: MX.live, height: 11),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      radio.playing ? 'INACHEZA LIVE · BURE' : 'REDIO TANZANIA · BURE',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: radio.playing ? MX.live : MX.free,
                      ),
                    ),
                  ]),
                ),
                const Spacer(),
                IconButton(
                  icon: Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: fav ? MX.live : MX.textDim),
                  onPressed: () => radio.toggleFavorite(station.id),
                ),
              ]),
              const SizedBox(height: 16),
              _StationArtwork(station: station, size: 118),
              const SizedBox(height: 16),
              Text(
                station.name,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                radio.error != null
                    ? radio.error!
                    : radio.nowPlayingTitle.isNotEmpty
                        ? radio.nowPlayingTitle
                        : station.subtitle,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: radio.error != null ? MX.live : MX.textDim),
              ),
              const SizedBox(height: 8),
              Text(
                [
                  station.codec,
                  if (station.bitrate > 0) '${station.bitrate} kbps',
                  station.city,
                ].join(' · '),
                style: const TextStyle(fontSize: 11.5, color: MX.textDim),
              ),
              const SizedBox(height: 22),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton(
                  iconSize: 36,
                  icon: const Icon(Icons.skip_previous_rounded),
                  onPressed: radio.previous,
                ),
                const SizedBox(width: 18),
                Material(
                  color: MX.orange,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: radio.togglePlayPause,
                    child: SizedBox(
                      width: 68,
                      height: 68,
                      child: Center(
                        child: radio.buffering
                            ? const SizedBox(
                                width: 28,
                                height: 28,
                                child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white),
                              )
                            : Icon(
                                radio.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                size: 40,
                                color: Colors.white,
                              ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 18),
                IconButton(
                  iconSize: 36,
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: radio.next,
                ),
              ]),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () {
                  radio.stop();
                  Navigator.of(ctx).pop();
                },
                icon: const Icon(Icons.stop_circle_outlined, size: 18, color: MX.textDim),
                label: const Text('Zima Redio', style: TextStyle(color: MX.textDim)),
              ),
            ]),
          ),
        );
      },
    ),
  );
}

class _MiniEqualizer extends StatefulWidget {
  const _MiniEqualizer({required this.color, this.height = 12});
  final Color color;
  final double height;

  @override
  State<_MiniEqualizer> createState() => _MiniEqualizerState();
}

class _MiniEqualizerState extends State<_MiniEqualizer> with TickerProviderStateMixin {
  late final List<AnimationController> _bars = List.generate(
    3,
    (i) => AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 450 + i * 140),
    )
      ..value = i * 0.3
      ..repeat(reverse: true),
  );

  @override
  void dispose() {
    for (final c in _bars) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final c in _bars)
          AnimatedBuilder(
            animation: c,
            builder: (_, _) => Container(
              width: 2.6,
              height: widget.height * (0.3 + 0.7 * c.value),
              margin: const EdgeInsets.symmetric(horizontal: 1),
              decoration: BoxDecoration(
                color: widget.color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
      ],
    );
  }
}
