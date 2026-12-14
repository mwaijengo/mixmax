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
              child: const Padding(padding: EdgeInsets.all(16), child: Icon(Icons.search, size: 32)),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: _search,
            focusNode: _focus,
            onChanged: _onSearchChanged,
            textInputAction: TextInputAction.search,
            style: const TextStyle(fontSize: 17),
            decoration: InputDecoration(
              hintText: 'Tafuta kituo...',
              prefixIcon: const Icon(Icons.search, size: 28),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _search.clear();
                        _query();
                      },
                    ),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(40), borderSide: const BorderSide(color: MX.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(40), borderSide: const BorderSide(color: MX.border)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(40), borderSide: const BorderSide(color: MX.orange)),
            ),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            children: [
              _chip('Zote', null),
              for (final c in s.categories) _chip(c.name, c.id),
            ],
          ),
        ),
        const SizedBox(height: 8),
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
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: ChoiceChip(
        label: Text(label),
        selected: sel,
        showCheckmark: false,
        onSelected: (_) {
          setState(() => _category = id);
          _query();
        },
        labelStyle: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: Colors.white),
        selectedColor: MX.orange,
        backgroundColor: MX.surface2,
        side: BorderSide(color: sel ? MX.orange : MX.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      ),
    );
  }

  Widget _moreBanner(AppState s) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Material(
        color: MX.orange,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => s.isSubscribed ? showSnack(context, 'Vituo vipya vinaongezwa kila wiki!') : s.goToPayments(),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0x66000000), borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.live_tv_rounded, size: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.config.moreChannelsTitle, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500)),
                  Text(s.config.moreChannelsSubtitle, style: const TextStyle(fontSize: 15)),
                ]),
              ),
              const Icon(Icons.chevron_right, size: 34),
            ]),
          ),
        ),
      ),
    );
  }
}
