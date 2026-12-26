import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/app_mode_switch.dart';
import '../widgets/ui.dart';

class _Setting {
  const _Setting(this.key, this.label, {this.hint, this.multiline = false});
  final String key;
  final String label;
  final String? hint;
  final bool multiline;
}

class _Group {
  const _Group(this.title, this.icon, this.items);
  final String title;
  final IconData icon;
  final List<_Setting> items;
}

const _groups = [
  _Group('Customer care', Icons.support_agent_rounded, [
    _Setting('whatsappNumber', 'WhatsApp number', hint: '255712345678'),
    _Setting('companyName', 'Company name'),
  ]),
  _Group('App updates', Icons.system_update_rounded, [
    _Setting('latestVersion', 'Latest version', hint: '1.0.0'),
    _Setting('minVersion', 'Minimum version', hint: 'Older versions are forced to update'),
    _Setting('updateUrl', 'Download link', hint: 'https://…'),
    _Setting('updateNotes', 'What is new', multiline: true),
  ]),
  _Group('Home screen', Icons.home_rounded, [
    _Setting('moreChannelsTitle', 'More channels title'),
    _Setting('moreChannelsSubtitle', 'More channels subtitle'),
  ]),
  // About text and legal links moved to the About page (remote_settings_pages.dart).
];

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final Map<String, TextEditingController> _c = {
    for (final g in _groups)
      for (final s in g.items) s.key: TextEditingController(),
  };
  final Map<String, String> _original = {};
  bool _loading = true;
  bool _saving = false;
  String? _error;

  AdminApi get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await _api.list('/config');
      for (final r in rows) {
        final key = r['key'].toString();
        if (!_c.containsKey(key)) continue;
        var v = r['value'];
        if (v is String) {
          try {
            v = jsonDecode(v);
          } catch (_) {}
        }
        final text = v == null ? '' : v.toString();
        _c[key]!.text = text;
        _original[key] = text;
      }
      if (mounted) setState(() => _loading = false);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  bool get _dirty => _c.entries.any((e) => e.value.text != (_original[e.key] ?? ''));

  Future<void> _save() async {
    final changed = {
      for (final e in _c.entries)
        if (e.value.text != (_original[e.key] ?? '')) e.key: e.value.text.trim(),
    };
    if (changed.isEmpty) return;
    setState(() => _saving = true);
    try {
      await _api.put('/config', changed);
      for (final k in changed.keys) {
        _original[k] = changed[k]!;
      }
      if (mounted) toast(context, 'Settings saved. Users get them on next refresh.');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PageFrame(
      title: 'Settings',
      actions: [
        if (!_loading && _error == null)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _saving || !_dirty ? null : _save,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 38), padding: const EdgeInsets.symmetric(horizontal: 18)),
              child: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('Save'),
            ),
          ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? ErrorState(message: _error!, onRetry: () {
                  setState(() {
                    _loading = true;
                    _error = null;
                  });
                  _load();
                })
              : Constrained(
                  maxWidth: 720,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 40), children: [
                    const SectionLabel('App UI mode', trailing: Icon(Icons.swap_horiz_rounded, size: 20, color: C.dim)),
                    const AppModeSwitchCard(),
                    for (final g in _groups) ...[
                      SectionLabel(g.title, trailing: Icon(g.icon, size: 20, color: C.dim)),
                      Panel(
                        padding: const EdgeInsets.all(14),
                        child: Column(children: [
                          for (var i = 0; i < g.items.length; i++) ...[
                            if (i > 0) const SizedBox(height: 12),
                            TextField(
                              controller: _c[g.items[i].key],
                              minLines: g.items[i].multiline ? 3 : 1,
                              maxLines: g.items[i].multiline ? 6 : 1,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(labelText: g.items[i].label, hintText: g.items[i].hint),
                            ),
                          ],
                        ]),
                      ),
                    ],
                  ]),
                ),
    );
  }
}
