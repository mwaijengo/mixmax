import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../widgets/form.dart';
import '../widgets/ui.dart';

/// Opens the full-screen channel editor. [row] is null when creating.
Future<FormResult?> openChannelEditor(BuildContext context, AdminApi api, Map<String, dynamic>? row, Future<void> Function()? onDelete) {
  return Navigator.of(context).push<FormResult>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => ChannelEditor(api: api, row: row, onDelete: onDelete)),
  );
}

final _keyPair = RegExp(r'^[0-9a-fA-F]{32}:[0-9a-fA-F]{32}$');
bool _isHttp(String s) => RegExp(r'^https?://', caseSensitive: false).hasMatch(s);

class ChannelEditor extends StatefulWidget {
  const ChannelEditor({super.key, required this.api, this.row, this.onDelete});
  final AdminApi api;
  final Map<String, dynamic>? row;
  final Future<void> Function()? onDelete;

  @override
  State<ChannelEditor> createState() => _ChannelEditorState();
}

class _ChannelEditorState extends State<ChannelEditor> {
  final _form = GlobalKey<FormState>();
  late final bool _create = widget.row == null;

  // Text fields
  late final _name = _ctl('name');
  late final _slug = _ctl('slug');
  late final _thumb = _ctl('logo_url');
  late final _url = _ctl('stream_url');
  late final _license = _ctl('drm_license_url');
  late final _keys = _ctl('drm_keys');
  late final _referer = _ctl('referer');
  late final _origin = _ctl('origin');
  late final _ua = _ctl('user_agent');
  late final _extra = _ctl('extra_headers');
  late final _sort = _ctl('sort');

  // Choices
  late String _thumbStyle = _str('thumb_style', 'text');
  late String _format = _str('stream_format', 'auto');
  late String _drm = _str('drm_type', 'none');
  late String _engine = _str('player_engine', 'default');
  late String? _category = widget.row?['category_id']?.toString();
  late bool _free = _on('is_free', false);
  late bool _featured = _on('is_featured', false);
  late bool _live = _on('is_live', true);
  late bool _active = _on('is_active', true);

  List<Opt> _categories = const [];
  bool _showUa = false;
  bool _checking = false;
  Map<String, dynamic>? _check;
  bool _busy = false;
  late final String _initial;

  TextEditingController _ctl(String k) => TextEditingController(text: widget.row?[k]?.toString() ?? '');
  String _str(String k, String d) => (widget.row?[k] ?? d).toString();
  bool _on(String k, bool d) => widget.row == null ? d : (widget.row![k] == 1 || widget.row![k] == true);

  @override
  void initState() {
    super.initState();
    _showUa = _ua.text.isNotEmpty;
    _initial = _snapshot();
    for (final c in [_name, _thumb, _url]) {
      c.addListener(() => setState(() {}));
    }
    _loadCategories();
  }

  Future<void> _loadCategories() async {
    try {
      final cats = await widget.api.list('/categories');
      if (mounted) setState(() => _categories = [for (final c in cats) Opt(c['id'].toString(), c['name'].toString())]);
    } on ApiError catch (_) {/* the dropdown just stays empty */}
  }

  @override
  void dispose() {
    for (final c in [_name, _slug, _thumb, _url, _license, _keys, _referer, _origin, _ua, _extra, _sort]) {
      c.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------- data

  String? _t(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Map<String, dynamic> _data() {
    final thumbVal = _t(_thumb);
    final style = _thumbStyle == 'text' || thumbVal == null ? 'text' : _thumbStyle;
    final keys = _keys.text.split(RegExp(r'[\s,]+')).where((e) => e.isNotEmpty).map((e) => e.toLowerCase()).join('\n');
    final d = <String, dynamic>{
      'name': _name.text.trim(),
      'category_id': _category,
      'thumb_style': style,
      'logo_url': style == 'text' ? null : thumbVal,
      'stream_url': _t(_url),
      'stream_format': _format,
      'drm_type': _drm,
      'drm_license_url': _drm == 'widevine' ? _t(_license) : null,
      'drm_keys': _drm == 'clearkey' && keys.isNotEmpty ? keys : null,
      'referer': _t(_referer),
      'origin': _t(_origin),
      'user_agent': _t(_ua),
      'extra_headers': _t(_extra),
      'player_engine': _engine,
      'is_free': _free,
      'is_featured': _featured,
      'is_live': _live,
      'is_active': _active,
      'sort': int.tryParse(_sort.text.trim()) ?? 0,
    };
    final slug = _t(_slug);
    if (slug != null) {
      d['slug'] = Fmt.slug(slug);
    } else if (_create) {
      d['slug'] = Fmt.slug(_name.text);
    }
    return d;
  }

  String _snapshot() => _data().toString();
  bool get _dirty => _snapshot() != _initial;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) {
      toast(context, 'Fix the highlighted fields', error: true);
      return;
    }
    if (_t(_url) == null && _active) {
      final ok = await confirmDialog(
        context,
        title: 'No stream link',
        message: 'This channel is visible but has no stream, so users will see “not available”. Save anyway?',
        confirmLabel: 'Save',
        danger: false,
      );
      if (!ok || !mounted) return;
    }
    Navigator.pop(context, FormResult(data: _data()));
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(context, title: 'Delete ${_name.text.trim()}?', message: 'The channel will be removed from the app. This cannot be undone.');
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.onDelete!();
      if (mounted) Navigator.pop(context, const FormResult(deleted: true));
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      toast(context, e.message, error: true);
    }
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    return confirmDialog(context, title: 'Discard changes?', message: 'Your edits to this channel will be lost.', confirmLabel: 'Discard');
  }

  // ------------------------------------------------------- stream helpers

  /// Accepts links copied from IPTV lists: `https://…/index.m3u8|Referer=…&Origin=…&User-Agent=…`.
  void _onUrlChanged(String v) {
    final i = v.indexOf('|');
    if (i < 0) return;
    final moved = <String>[];
    for (final part in v.substring(i + 1).split('&')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      final k = part.substring(0, eq).trim().toLowerCase();
      final val = Uri.decodeComponent(part.substring(eq + 1).trim());
      if (k == 'referer' || k == 'referrer') {
        _referer.text = val;
        moved.add('Referer');
      } else if (k == 'origin') {
        _origin.text = val;
        moved.add('Origin');
      } else if (k == 'user-agent' || k == 'useragent') {
        _ua.text = val;
        _showUa = true;
        moved.add('User-Agent');
      }
    }
    final clean = v.substring(0, i).trim();
    _url.value = TextEditingValue(text: clean, selection: TextSelection.collapsed(offset: clean.length));
    setState(() => _check = null);
    if (moved.isNotEmpty) toast(context, 'Moved ${moved.join(', ')} from the link into the headers below');
  }

  String get _detected {
    final u = _url.text.toLowerCase();
    if (u.contains('.m3u8')) return 'HLS';
    if (u.contains('.mpd')) return 'DASH';
    return 'unknown';
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text?.trim();
    if (t == null || t.isEmpty) return;
    _url.text = t;
    _onUrlChanged(t);
  }

  Future<void> _runCheck() async {
    final url = _t(_url);
    if (url == null || !_isHttp(url)) {
      toast(context, 'Enter a stream link first', error: true);
      return;
    }
    setState(() {
      _checking = true;
      _check = null;
    });
    try {
      final r = await widget.api.post('/stream-check', {
        'url': url,
        'referer': _t(_referer),
        'origin': _t(_origin),
        'user_agent': _t(_ua),
        'extra_headers': _t(_extra),
      });
      if (!mounted) return;
      setState(() => _check = Map<String, dynamic>.from(r as Map));
      final enc = (_check!['encryption'] ?? '').toString();
      if (_drm == 'none' && enc.contains('widevine')) setState(() => _drm = 'widevine');
      if (_drm == 'none' && enc == 'clearkey') setState(() => _drm = 'clearkey');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (await _confirmLeave()) nav.pop();
      },
      child: Scaffold(
        backgroundColor: C.bg,
        appBar: AppBar(
          title: Text(_create ? 'New channel' : 'Edit channel'),
          actions: [
            if (!_create && widget.onDelete != null)
              IconButton(tooltip: 'Delete', onPressed: _busy ? null : _delete, icon: const Icon(Icons.delete_outline_rounded, color: C.bad)),
            const SizedBox(width: 4),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            // Align with heightFactor 1 keeps the bar as tall as the button; a plain Align
            // would stretch to the whole screen and hide the form.
            child: Align(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _save,
                    icon: const Icon(Icons.check_rounded),
                    label: Text(_create ? 'Create channel' : 'Save changes'),
                  ),
                ),
              ),
            ),
          ),
        ),
        body: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              Constrained(
                maxWidth: 720,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _preview(),
                  _section(Icons.badge_outlined, 'Basics', [
                    TextFormField(
                      controller: _name,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Channel name *', hintText: 'e.g. Wasafi TV'),
                      validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
                    ),
                    _gap,
                    DropdownButtonFormField<String?>(
                      key: ValueKey('cat-${_categories.length}'),
                      initialValue: _categories.any((o) => o.value == _category) ? _category : null,
                      isExpanded: true,
                      dropdownColor: C.surface2,
                      decoration: const InputDecoration(labelText: 'Category'),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('No category')),
                        for (final o in _categories) DropdownMenuItem<String?>(value: o.value as String, child: Text(o.label)),
                      ],
                      onChanged: (v) => setState(() => _category = v),
                    ),
                  ]),
                  _section(Icons.image_outlined, 'Thumbnail', [
                    _segments<String>(
                      value: _thumbStyle,
                      options: const [('text', 'Name', Icons.text_fields_rounded), ('url', 'Image', Icons.image_rounded), ('emoji', 'Emoji', Icons.emoji_emotions_outlined)],
                      onChanged: (v) => setState(() => _thumbStyle = v),
                    ),
                    if (_thumbStyle != 'text') ...[
                      _gap,
                      TextFormField(
                        controller: _thumb,
                        decoration: InputDecoration(
                          labelText: _thumbStyle == 'url' ? 'Image link' : 'Emoji',
                          hintText: _thumbStyle == 'url' ? 'https://…/logo.png' : '📺',
                          helperText: _thumbStyle == 'url' ? 'A square or wide PNG with a transparent background looks best.' : 'One emoji.',
                        ),
                        validator: (v) {
                          final t = (v ?? '').trim();
                          if (_thumbStyle == 'url' && t.isNotEmpty && !_isHttp(t)) return 'Must start with http:// or https://';
                          return null;
                        },
                      ),
                    ],
                  ]),
                  _streamSection(),
                  _drmSection(),
                  _headersSection(),
                  _playerSection(),
                  _section(Icons.visibility_outlined, 'Visibility', [
                    _toggle('Free for everyone', 'Plays without a subscription and shows a BURE tag.', _free, (v) => _free = v),
                    _toggle('Featured on Home', 'Shown in the “Chaneli za Bure” row.', _featured, (v) => _featured = v),
                    _toggle('Show LIVE badge', null, _live, (v) => _live = v),
                    _toggle('Visible in the app', 'Turn off to hide without deleting.', _active, (v) => _active = v),
                  ]),
                  _section(Icons.tune_rounded, 'Advanced', [
                    Row(children: [
                      Expanded(
                        child: TextFormField(
                          controller: _sort,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Order', hintText: '0', helperText: 'Smaller first.'),
                          validator: (v) => (v ?? '').trim().isNotEmpty && int.tryParse(v!.trim()) == null ? 'Whole number' : null,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          controller: _slug,
                          decoration: InputDecoration(
                            labelText: 'Slug',
                            hintText: _name.text.trim().isEmpty ? 'from the name' : Fmt.slug(_name.text),
                            helperText: 'Unique ID. Leave empty to use the name.',
                          ),
                        ),
                      ),
                    ]),
                  ]),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const _gap = SizedBox(height: 12);

  Widget _section(IconData icon, String title, List<Widget> children, {Widget? trailing, String? subtitle}) {
    return Panel(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(icon, size: 20, color: C.accent),
          const SizedBox(width: 8),
          Expanded(child: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700))),
          ?trailing,
        ]),
        if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(subtitle, style: const TextStyle(color: C.dim, fontSize: 12.5))),
        const SizedBox(height: 14),
        ...children,
      ]),
    );
  }

  Widget _segments<T>({required T value, required List<(T, String, IconData)> options, required ValueChanged<T> onChanged}) {
    return SegmentedButton<T>(
      showSelectedIcon: false,
      style: SegmentedButton.styleFrom(
        backgroundColor: C.surface2,
        selectedBackgroundColor: C.accent,
        selectedForegroundColor: Colors.white,
        foregroundColor: C.dim,
        side: const BorderSide(color: C.line),
      ),
      segments: [for (final o in options) ButtonSegment<T>(value: o.$1, label: Text(o.$2), icon: Icon(o.$3, size: 18))],
      selected: {value},
      onSelectionChanged: (s) => onChanged(s.first),
    );
  }

  Widget _toggle(String title, String? help, bool value, void Function(bool) set) {
    return SwitchListTile(
      value: value,
      onChanged: (v) => setState(() => set(v)),
      title: Text(title, style: const TextStyle(fontSize: 15)),
      subtitle: help == null ? null : Text(help, style: const TextStyle(color: C.dim, fontSize: 12)),
      contentPadding: EdgeInsets.zero,
    );
  }

  /// What the channel card will look like in the app, plus its status at a glance.
  Widget _preview() {
    final name = _name.text.trim().isEmpty ? 'Channel name' : _name.text.trim();
    final val = _thumb.text.trim();
    Widget thumb;
    if (_thumbStyle == 'emoji' && val.isNotEmpty) {
      thumb = Center(child: Text(val, style: const TextStyle(fontSize: 40)));
    } else if (_thumbStyle == 'url' && val.isNotEmpty) {
      thumb = Padding(padding: const EdgeInsets.all(10), child: Image.network(val, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: C.dim)));
    } else {
      thumb = Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: FittedBox(child: Text(name.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: -0.5))),
        ),
      );
    }
    final hasUrl = _url.text.trim().isNotEmpty;
    return Panel(
      margin: const EdgeInsets.only(top: 8),
      child: Row(children: [
        Container(
          width: 92,
          height: 68,
          decoration: BoxDecoration(color: C.surface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
          clipBehavior: Clip.antiAlias,
          child: Stack(children: [
            Positioned.fill(child: thumb),
            if (_free) Positioned(left: 4, top: 4, child: _miniTag('BURE', C.ok)),
            if (_live) Positioned(right: 4, top: 4, child: _miniTag('LIVE', C.bad)),
          ]),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 4, children: [
              hasUrl ? Pill(_format == 'auto' ? _detected.toUpperCase() : _format.toUpperCase(), color: C.ok) : const Pill('NO STREAM', color: C.bad),
              if (_drm != 'none') Pill(_drm == 'widevine' ? 'WIDEVINE' : 'CLEARKEY', color: C.accent),
              if (_referer.text.trim().isNotEmpty || _origin.text.trim().isNotEmpty) const Pill('HEADERS'),
              if (!_active) const Pill('HIDDEN', color: C.warn),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _miniTag(String t, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4)),
        child: Text(t, style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: Colors.white)),
      );

  Widget _streamSection() {
    return _section(
      Icons.live_tv_rounded,
      'Stream',
      subtitle: 'One link with all qualities (HLS master .m3u8 or DASH .mpd). The app reads HD/SD from it and lets users switch.',
      [
        TextFormField(
          controller: _url,
          keyboardType: TextInputType.url,
          minLines: 1,
          maxLines: 3,
          onChanged: _onUrlChanged,
          decoration: InputDecoration(
            labelText: 'Stream link',
            hintText: 'https://…/master.m3u8',
            helperText: 'Links copied as  link|Referer=…&Origin=…  are split for you.',
            helperMaxLines: 2,
            suffixIcon: IconButton(tooltip: 'Paste', onPressed: _paste, icon: const Icon(Icons.content_paste_rounded, color: C.dim)),
          ),
          validator: (v) {
            final t = (v ?? '').trim();
            if (t.isNotEmpty && !_isHttp(t)) return 'Must start with http:// or https://';
            return null;
          },
        ),
        _gap,
        Text('Format${_format == 'auto' && _url.text.trim().isNotEmpty ? '  ·  detected: $_detected' : ''}', style: const TextStyle(color: C.dim, fontSize: 12.5)),
        const SizedBox(height: 6),
        _segments<String>(
          value: _format,
          options: const [('auto', 'Auto', Icons.auto_awesome_rounded), ('hls', 'HLS', Icons.stream_rounded), ('dash', 'DASH', Icons.view_stream_rounded)],
          onChanged: (v) => setState(() => _format = v),
        ),
        _gap,
        OutlinedButton.icon(
          onPressed: _checking ? null : _runCheck,
          icon: _checking ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.network_check_rounded),
          label: Text(_checking ? 'Checking…' : 'Check stream'),
        ),
        if (_check != null) ...[_gap, _checkResult(_check!)],
      ],
    );
  }

  Widget _checkResult(Map<String, dynamic> r) {
    final ok = r['ok'] == true;
    final status = r['status'] as int? ?? 0;
    final kind = (r['kind'] ?? '').toString();
    final variants = ((r['variants'] as List?) ?? const []).cast<Map>();
    final enc = r['encryption']?.toString();
    final notes = <(Color, String)>[];
    if (!ok) {
      if (status == 401 || status == 403) {
        notes.add((C.bad, 'Blocked ($status). The server may need a Referer, Origin or User-Agent, or it blocks our server\'s country.'));
      } else if (status == 0) {
        notes.add((C.bad, r['error']?.toString() ?? 'Could not connect.'));
      } else {
        notes.add((C.bad, 'The link answered with error $status.'));
      }
    } else {
      if (kind == 'hls-media') notes.add((C.warn, 'This link has only one quality, so users can\'t switch HD/SD. Use the master playlist if there is one.'));
      if (kind == 'unknown') notes.add((C.warn, 'This doesn\'t look like an HLS or DASH playlist.'));
      if (enc != null && enc.contains('widevine') && _drm != 'widevine') notes.add((C.warn, 'The stream is Widevine-protected: choose Widevine below and add the license link.'));
      if (enc != null && _drm == 'none' && !enc.contains('widevine') && enc != 'AES-128') notes.add((C.warn, 'The stream is encrypted ($enc). Set DRM below.'));
      if (variants.length > 1) notes.add((C.ok, 'Users will be able to pick between ${variants.length} qualities.'));
    }
    String kindLabel() => switch (kind) {
          'hls-master' => 'HLS · multi-quality',
          'hls-media' => 'HLS · single quality',
          'dash' => 'DASH',
          _ => 'Unknown',
        };
    String fmtBw(num? b) => b == null ? '' : ' · ${(b / 1e6).toStringAsFixed(b >= 1e7 ? 0 : 1)} Mbps';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: C.surface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: ok ? C.ok.withAlpha(90) : C.bad.withAlpha(90))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(ok ? Icons.check_circle_rounded : Icons.error_rounded, color: ok ? C.ok : C.bad, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(ok ? 'Reachable · ${kindLabel()}' : 'Not reachable', style: const TextStyle(fontWeight: FontWeight.w700))),
          Text('${r['ms']} ms', style: const TextStyle(color: C.dim, fontSize: 12)),
        ]),
        if (variants.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final v in variants) Pill('${v['height'] != null ? '${v['height']}p' : 'stream'}${fmtBw(v['bandwidth'] as num?)}', color: C.text),
          ]),
        ],
        if (enc != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Encryption: $enc', style: const TextStyle(color: C.dim, fontSize: 12.5))),
        for (final n in notes)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.circle, size: 7, color: n.$1),
              const SizedBox(width: 8),
              Expanded(child: Text(n.$2, style: const TextStyle(fontSize: 13))),
            ]),
          ),
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Checked from the MixMax server, not from a phone. Links locked to Tanzania may fail here but play in the app.', style: TextStyle(color: C.dim, fontSize: 11.5)),
        ),
      ]),
    );
  }

  Widget _drmSection() {
    return _section(
      Icons.lock_outline_rounded,
      'DRM',
      subtitle: 'Only for protected streams. Keys are sent only to users allowed to watch this channel.',
      [
        _segments<String>(
          value: _drm,
          options: const [('none', 'None', Icons.lock_open_rounded), ('clearkey', 'ClearKey', Icons.key_rounded), ('widevine', 'Widevine', Icons.shield_outlined)],
          onChanged: (v) => setState(() => _drm = v),
        ),
        if (_drm == 'clearkey') ...[
          _gap,
          TextFormField(
            controller: _keys,
            minLines: 2,
            maxLines: 5,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: const InputDecoration(
              labelText: 'Keys (KID:KEY)',
              hintText: '0123…cdef:89ab…4567',
              helperText: 'One pair per line, each 32 hex characters. Several pairs for streams with separate audio/video keys.',
              helperMaxLines: 3,
              alignLabelWithHint: true,
            ),
            validator: (v) {
              final pairs = (v ?? '').split(RegExp(r'[\s,]+')).where((e) => e.isNotEmpty).toList();
              if (pairs.isEmpty) return 'Add at least one KID:KEY pair';
              final bad = pairs.where((p) => !_keyPair.hasMatch(p)).toList();
              if (bad.isNotEmpty) return '“${bad.first}” is not KID:KEY (32 hex : 32 hex)';
              return null;
            },
          ),
        ],
        if (_drm == 'widevine') ...[
          _gap,
          TextFormField(
            controller: _license,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Widevine license link (optional)',
              hintText: 'https://…/widevine/license',
              helperText: 'Leave empty if the stream works with the headers below alone.',
              helperMaxLines: 2,
            ),
            validator: _optionalUrl,
          ),
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('The Referer, Origin and User-Agent below are sent with the stream, and to the license server when there is one.', style: TextStyle(color: C.dim, fontSize: 12)),
          ),
        ],
      ],
    );
  }

  String? _optionalUrl(String? v) {
    final t = (v ?? '').trim();
    return t.isNotEmpty && !_isHttp(t) ? 'Must start with http:// or https://' : null;
  }

  Widget _headersSection() {
    return _section(
      Icons.http_rounded,
      'Request headers',
      subtitle: 'Some servers only play when these match their website.',
      [
        TextFormField(
          controller: _referer,
          keyboardType: TextInputType.url,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Referer', hintText: 'https://example.com/'),
          validator: _optionalUrl,
        ),
        _gap,
        TextFormField(
          controller: _origin,
          keyboardType: TextInputType.url,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Origin',
            hintText: 'https://example.com',
            suffixIcon: _referer.text.trim().isNotEmpty && _origin.text.trim().isEmpty
                ? TextButton(
                    onPressed: () {
                      final u = Uri.tryParse(_referer.text.trim());
                      if (u != null && u.hasScheme) setState(() => _origin.text = '${u.scheme}://${u.authority}');
                    },
                    child: const Text('From Referer'),
                  )
                : null,
          ),
          validator: _optionalUrl,
        ),
        if (_showUa) ...[
          _gap,
          TextFormField(
            controller: _ua,
            decoration: const InputDecoration(labelText: 'User-Agent', hintText: 'Mozilla/5.0 …', helperText: 'Leave empty to use the app\'s own.'),
          ),
        ] else
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => setState(() => _showUa = true), icon: const Icon(Icons.add_rounded, size: 18), label: const Text('Custom User-Agent')),
          ),
        _gap,
        TextFormField(
          controller: _extra,
          minLines: 1,
          maxLines: 5,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          decoration: const InputDecoration(
            labelText: 'More headers (optional)',
            hintText: 'Cookie: session=abc\nAuthorization: Bearer …',
            helperText: 'One  Name: value  per line, for servers that need cookies or tokens.',
            helperMaxLines: 2,
            alignLabelWithHint: true,
          ),
          validator: (v) {
            for (final l in (v ?? '').split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty)) {
              if (!RegExp(r'^[A-Za-z0-9-]+\s*:\s*\S').hasMatch(l)) return '“$l” must look like  Name: value';
            }
            return null;
          },
        ),
      ],
    );
  }

  Widget _playerSection() {
    return _section(
      Icons.smart_display_rounded,
      'Player',
      subtitle: 'Which built-in player plays this channel. Change it here if one engine has trouble with this link.',
      [
        _segments<String>(
          value: _engine,
          options: const [
            ('default', 'Default', Icons.settings_suggest_rounded),
            ('exo', 'Exo', Icons.hd_rounded),
            ('webview', 'Web', Icons.language_rounded),
            ('basic', 'Basic', Icons.play_circle_outline_rounded),
          ],
          onChanged: (v) => setState(() => _engine = v),
        ),
        Text(
          switch (_engine) {
            'exo' => 'ExoPlayer first: HD/SD switching and DRM. Others still take over if it fails.',
            'webview' => _drm != 'none' ? 'The web player doesn\'t do DRM here: this channel will still use ExoPlayer.' : 'Web player (Shaka) first: try it for links ExoPlayer refuses.',
            'basic' => _drm != 'none' ? 'Basic can\'t play DRM: this channel will still use ExoPlayer.' : 'Basic player first: no quality list, but plays some links ExoPlayer refuses.',
            _ => 'Uses the user\'s choice, then the engine chosen in Player settings.',
          },
          style: const TextStyle(color: C.dim, fontSize: 12.5),
        ),
      ],
    );
  }
}
