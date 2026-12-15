import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';
import 'player_launcher.dart';

class ChannelsScreen extends StatefulWidget {
  const ChannelsScreen({super.key});
  @override
  State<ChannelsScreen> createState() => _ChannelsScreenState();
}

class _ChannelsScreenState extends State<ChannelsScreen> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  String? _category; // null = Zote
  List<Channel>? _results;
  bool _loading = false;
  String? _error;
  Timer? _debounce;

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  bool get _filtering => _category != null || _search.text.trim().isNotEmpty;

  Future<void> _query() async {
    if (!_filtering) {
      setState(() {
        _results = null;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await context.read<AppState>().searchChannels(category: _category, q: _search.text);
      if (mounted) setState(() => _results = r);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _onSearchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _query);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final list = _results ?? s.channels;

    return SafeArea(
      bottom: false,
      child: Column(children: [
        BrandHeader(
          subtitle: 'Channel zote',
          trailing: Material(
            color: MX.orange,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => _focus.requestFocus(),
              child: const Padding(padding: EdgeInsets.all(10), child: Icon(Icons.search, size: 20)),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: TextField(
            controller: _search,
            focusNode: _focus,
            onChanged: _onSearchChanged,
            textInputAction: TextInputAction.search,
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(
              hintText: 'Tafuta kituo...',
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _search.clear();
                        _query();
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
              _chip('Zote', null),
              for (final c in s.categories) _chip(c.name, c.id),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: _error != null
              ? ErrorView(message: _error!, onRetry: _query)
              : _loading && _results == null
                  ? const Center(child: CircularProgressIndicator(color: MX.orange))
                  : RefreshIndicator(
                      color: MX.orange,
                      onRefresh: () async => _filtering ? _query() : s.loadHome(),
                      child: CustomScrollView(slivers: [
                        if (list.isEmpty)
                          const SliverFillRemaining(
                            hasScrollBody: false,
                            child: Center(child: Text('Hakuna kituo kilichopatikana', style: TextStyle(color: MX.textDim))),
                          ),
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(ChannelGrid.hPad, 8, ChannelGrid.hPad, 16),
                          sliver: SliverGrid(
                            gridDelegate: ChannelGrid.delegate,
                            delegate: SliverChildBuilderDelegate(
                              (ctx, i) => ChannelCard(channel: list[i], onTap: () => openChannel(ctx, list[i])),
                              childCount: list.length,
                            ),
                          ),
                        ),
                        if (!_filtering) SliverToBoxAdapter(child: _moreBanner(s)),
                      ]),
                    ),
        ),
      ]),
    );
  }

  Widget _chip(String label, String? id) {
    final sel = _category == id;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: ChoiceChip(
        label: Text(label),
        selected: sel,
        showCheckmark: false,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        onSelected: (_) {
          setState(() => _category = id);
          _query();
        },
        labelStyle: TextStyle(fontSize: 12.5, fontWeight: sel ? FontWeight.w600 : FontWeight.w500, color: Colors.white),
        selectedColor: MX.orange,
        backgroundColor: MX.surface2,
        side: BorderSide(color: sel ? MX.orange : MX.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      ),
    );
  }

  Widget _moreBanner(AppState s) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
      child: Material(
        color: MX.orange,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => s.isSubscribed ? showSnack(context, 'Vituo vipya vinaongezwa kila wiki!') : s.goToPayments(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: const Color(0x55000000), borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.live_tv_rounded, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.config.moreChannelsTitle, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  Text(s.config.moreChannelsSubtitle, style: const TextStyle(fontSize: 11.5, color: Color(0xEEFFFFFF))),
                ]),
              ),
              const Icon(Icons.chevron_right, size: 22),
            ]),
          ),
        ),
      ),
    );
  }
}
