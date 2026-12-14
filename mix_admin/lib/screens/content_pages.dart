import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../widgets/form.dart';
import '../widgets/resource_page.dart';
import '../widgets/ui.dart';
import 'channel_editor.dart';

bool _on(dynamic v) => v == 1 || v == true;

Widget _row({required Widget leading, required String title, String? subtitle, List<Widget> pills = const [], Widget? trailing}) {
  return Row(children: [
    leading,
    const SizedBox(width: 12),
    Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
        if (subtitle != null && subtitle.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 2), child: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.dim, fontSize: 13))),
        if (pills.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(spacing: 6, runSpacing: 4, children: pills)),
      ]),
    ),
    trailing ?? const Icon(Icons.chevron_right_rounded, color: C.dim),
  ]);
}

/* ------------------------------ Channels ------------------------------ */

class ChannelsPage extends StatelessWidget {
  const ChannelsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      title: 'Channels',
      itemName: 'channel',
      listPath: '/channels',
      crudPath: '/channels',
      emptyIcon: Icons.live_tv_rounded,
      emptyTitle: 'No channels yet',
      deleteMessage: 'The channel and its streams will be removed from the app.',
      actions: [
        IconButton(
          tooltip: 'Categories',
          icon: const Icon(Icons.category_rounded),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CategoriesPage())),
        ),
      ],
      search: (r) => '${r['name']} ${r['slug']} ${r['stream_url'] ?? ''}',
      filters: [
        FilterSpec('Free', (r) => _on(r['is_free'])),
        FilterSpec('Featured', (r) => _on(r['is_featured'])),
        FilterSpec('DRM', (r) => (r['drm_type'] ?? 'none') != 'none'),
        FilterSpec('No stream', (r) => (r['stream_url'] ?? '').toString().trim().isEmpty),
        FilterSpec('Hidden', (r) => !_on(r['is_active'])),
      ],
      editor: openChannelEditor,
      fields: (_) => const [],
      rowBuilder: (ctx, r, _) {
        final url = (r['stream_url'] ?? '').toString().trim();
        final drm = (r['drm_type'] ?? 'none').toString();
        final host = Uri.tryParse(url)?.host ?? '';
        return _row(
          leading: _channelThumb(r, size: 46),
          title: r['name'].toString(),
          subtitle: [r['category_id'] ?? 'no category', if (host.isNotEmpty) host].join(' · '),
          pills: [
            if (url.isEmpty) const Pill('NO STREAM', color: C.bad),
            if (drm != 'none') Pill(drm.toUpperCase(), color: C.accent),
            if ((r['referer'] ?? r['origin']) != null) const Pill('HEADERS'),
            if (_on(r['is_free'])) const Pill('FREE', color: C.ok),
            if (_on(r['is_featured'])) const Pill('FEATURED', color: C.accent),
            if (!_on(r['is_active'])) const Pill('HIDDEN', color: C.warn),
          ],
        );
      },
    );
  }
}

Widget _channelThumb(Map<String, dynamic> r, {double size = 46}) {
  final style = (r['thumb_style'] ?? 'text').toString();
  final val = (r['logo_url'] as String?)?.trim();
  if (style == 'emoji' && val != null && val.isNotEmpty) {
    return SizedBox(width: size, height: size, child: Center(child: Text(val, style: TextStyle(fontSize: size * 0.7))));
  }
  if (style == 'url' && val != null && val.isNotEmpty) {
    return NetThumb(url: val, fallback: r['name'].toString(), size: size);
  }
  return Avatar(r['name'].toString(), size: size, icon: Icons.text_fields_rounded);
}

class CategoriesPage extends StatelessWidget {
  const CategoriesPage({super.key});
  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      title: 'Categories',
      itemName: 'category',
      listPath: '/categories',
      crudPath: '/categories',
      emptyIcon: Icons.category_rounded,
      deleteMessage: 'Channels in this category will become uncategorised.',
      fields: (_) => const [
        F('id', 'ID', FT.text, required: true, createOnly: true, hint: 'e.g. sports', help: 'Lowercase, no spaces. Cannot be changed later.'),
        F('name', 'Name', FT.text, required: true, hint: 'e.g. Sports'),
        F('sort', 'Order', FT.number, hint: '0'),
      ],
      rowBuilder: (ctx, r, _) => _row(
        leading: Avatar(r['name'].toString(), icon: Icons.category_rounded),
        title: r['name'].toString(),
        subtitle: 'id: ${r['id']}',
      ),
    );
  }
}

/* ------------------------------ Banners ------------------------------ */

class BannersPage extends StatelessWidget {
  const BannersPage({super.key});
  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      title: 'Banners',
      itemName: 'banner',
      listPath: '/banners',
      crudPath: '/banners',
      emptyIcon: Icons.view_carousel_rounded,
      emptyTitle: 'No banners yet',
      createDefaults: const {'is_active': true},
      filters: [FilterSpec('Hidden', (r) => !_on(r['is_active']))],
      fields: (api) async {
        final channels = await api.list('/channels');
        return [
          const F('image_url', 'Banner image URL', FT.text, hint: 'https://…/banner.jpg', help: 'The home carousel shows only this image. Use a wide image, around 2:1.'),
          const F('title', 'Name (for you)', FT.text, required: true, help: 'Only used in this admin to recognise the banner.'),
          F('channel_id', 'Opens channel when tapped', FT.select, options: [const Opt(null, 'Channels tab'), for (final c in channels) Opt(c['id'], c['name'].toString())]),
          const F('sort', 'Order', FT.number, hint: '0'),
          const F('is_active', 'Visible in the app', FT.toggle),
        ];
      },
      rowBuilder: (ctx, r, _) => _row(
        leading: NetThumb(url: r['image_url'] as String?, fallback: r['title'].toString(), size: 48, width: 96, fit: BoxFit.cover),
        title: r['title'].toString(),
        subtitle: (r['image_url'] ?? '').toString().isEmpty ? 'No image: shows the orange placeholder' : 'Order ${r['sort']}',
        pills: [if (!_on(r['is_active'])) const Pill('HIDDEN', color: C.warn)],
      ),
    );
  }
}

/* ------------------------------ Plans ------------------------------ */

class PlansPage extends StatelessWidget {
  const PlansPage({super.key});
  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      title: 'Plans & prices',
      itemName: 'plan',
      listPath: '/plans',
      crudPath: '/plans',
      emptyIcon: Icons.sell_rounded,
      deleteMessage: 'Plans that already have payments cannot be deleted. Hide them instead.',
      createDefaults: const {'is_active': true},
      fields: (_) => const [
        F('id', 'ID', FT.text, required: true, createOnly: true, hint: 'e.g. month1', help: 'Lowercase, no spaces. Cannot be changed later.'),
        F('name', 'Name shown to users', FT.text, required: true, hint: 'e.g. Mwezi 1'),
        F('price', 'Price (TSh)', FT.number, required: true, hint: '5000'),
        F('duration_days', 'Duration (days)', FT.number, required: true, hint: '30'),
        F('is_popular', 'Popular ribbon', FT.toggle),
        F('is_active', 'Available to buy', FT.toggle),
        F('sort', 'Order', FT.number, hint: '0'),
      ],
      rowBuilder: (ctx, r, _) => _row(
        leading: const Avatar('', icon: Icons.sell_rounded),
        title: r['name'].toString(),
        subtitle: '${Fmt.tzs(r['price'] as num)} · ${r['duration_days']} days',
        pills: [
          if (_on(r['is_popular'])) const Pill('POPULAR', color: C.accent),
          if (!_on(r['is_active'])) const Pill('HIDDEN', color: C.warn),
        ],
      ),
    );
  }
}

/* ------------------------------ Leagues ------------------------------ */

class LeaguesPage extends StatelessWidget {
  const LeaguesPage({super.key});
  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      title: 'Leagues',
      itemName: 'league',
      listPath: '/leagues',
      crudPath: '/leagues',
      emptyIcon: Icons.emoji_events_rounded,
      deleteMessage: 'All matches in this league will be deleted too.',
      search: (r) => '${r['name']} ${r['country']}',
      fields: (_) => const [
        F('id', 'ID', FT.text, required: true, createOnly: true, hint: 'e.g. tpl', help: 'Lowercase, no spaces. Cannot be changed later.'),
        F('name', 'League name', FT.text, required: true, hint: 'e.g. NBC Premier League'),
        F('country', 'Country / region', FT.text, hint: 'e.g. Tanzania'),
        F('logo_url', 'Logo URL', FT.text, hint: 'https://…/logo.png'),
        F('sort', 'Order', FT.number, hint: '0', help: 'Smaller numbers appear first on Ratiba.'),
      ],
      rowBuilder: (ctx, r, _) => _row(
        leading: NetThumb(url: r['logo_url'] as String?, fallback: r['name'].toString(), size: 44),
        title: r['name'].toString(),
        subtitle: [r['country'], 'id: ${r['id']}'].where((e) => e != null && e.toString().isNotEmpty).join(' · '),
      ),
    );
  }
}

// Used by other screens that need the raw option lists.
Future<List<Opt>> loadOptions(AdminApi api, String path, {String label = 'name', String value = 'id', String? none}) async {
  final items = await api.list(path);
  return [
    if (none != null) Opt(null, none),
    for (final i in items) Opt(i[value], i[label].toString()),
  ];
}
