import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';

/// Loads, edits and saves one server settings section (/admin/settings/<section>).
/// The app reads these on every play / payment, so changes reach users without an update.
abstract class _SettingsState<T extends StatefulWidget> extends State<T> {
  String get section;
  Map<String, dynamic> values = {};
  Map<String, dynamic> defaults = {};
  Map<String, dynamic> extra = {};
  final Map<String, TextEditingController> ctl = {};
  String _saved = '';
  bool loading = true;
  bool saving = false;
  String? error;

  AdminApi get api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final c in ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final r = Map<String, dynamic>.from(await api.get('/settings/$section') as Map);
      values = Map<String, dynamic>.from(r['values'] as Map);
      defaults = Map<String, dynamic>.from(r['defaults'] as Map);
      extra = r;
      for (final e in values.entries) {
        if (e.value is String || e.value is num) (ctl[e.key] ??= TextEditingController()).text = e.value.toString();
      }
      afterLoad();
      _saved = collect().toString();
      if (mounted) setState(() => loading = false);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          loading = false;
        });
      }
    }
  }

  void afterLoad() {}

  /// Current form values to send.
  Map<String, dynamic> collect() {
    final out = Map<String, dynamic>.from(values);
    for (final e in ctl.entries) {
      final d = defaults[e.key];
      out[e.key] = d is num ? (num.tryParse(e.value.text.trim()) ?? e.value.text.trim()) : e.value.text;
    }
    return out;
  }

  bool get dirty => !loading && collect().toString() != _saved;

  Future<void> save() async {
    setState(() => saving = true);
    try {
      final data = collect();
      final r = await api.put('/settings/$section', data);
      values = Map<String, dynamic>.from((r as Map)['values'] as Map);
      _saved = collect().toString();
      if (mounted) toast(context, 'Saved. Users get it the next time they open a channel or the payment screen.');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> resetDefaults() async {
    final ok = await confirmDialog(context, title: 'Reset to defaults?', message: 'All values on this page go back to the built-in defaults. Press Save to apply.', confirmLabel: 'Reset', danger: false);
    if (!ok) return;
    setState(() {
      values = Map<String, dynamic>.from(defaults);
      for (final e in defaults.entries) {
        if (ctl.containsKey(e.key)) ctl[e.key]!.text = e.value.toString();
      }
      afterLoad();
    });
  }

  String get title;
  List<Widget> buildSections();

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (await confirmDialog(context, title: 'Discard changes?', message: 'Your edits on this page will be lost.', confirmLabel: 'Discard')) nav.pop();
      },
      child: PageFrame(
        title: title,
        actions: [
          if (!loading && error == null) ...[
            IconButton(tooltip: 'Reset to defaults', onPressed: resetDefaults, icon: const Icon(Icons.settings_backup_restore_rounded)),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: saving || !dirty ? null : save,
                style: FilledButton.styleFrom(minimumSize: const Size(0, 38), padding: const EdgeInsets.symmetric(horizontal: 18)),
                child: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('Save'),
              ),
            ),
          ],
        ],
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : error != null
                ? ErrorState(message: error!, onRetry: load)
                : Constrained(
                    maxWidth: 720,
                    child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 40), children: buildSections()),
                  ),
      ),
    );
  }

  // ---------- field helpers ----------

  Widget group(String title, IconData icon, List<Widget> children, {String? subtitle}) => Panel(
        margin: const EdgeInsets.only(top: 14),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(icon, size: 20, color: C.accent),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700))),
          ]),
          if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(subtitle, style: const TextStyle(color: C.dim, fontSize: 12.5))),
          const SizedBox(height: 12),
          for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 12), children[i]],
        ]),
      );

  Widget text(String key, String label, {String? help, bool multiline = false}) => TextField(
        controller: ctl[key] ??= TextEditingController(text: (values[key] ?? '').toString()),
        minLines: multiline ? 2 : 1,
        maxLines: multiline ? 5 : 1,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(labelText: label, helperText: help, helperMaxLines: 3),
      );

  Widget number(String key, String label, {String? unit, String? help}) => TextField(
        controller: ctl[key] ??= TextEditingController(text: (values[key] ?? '').toString()),
        keyboardType: TextInputType.number,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(labelText: label, suffixText: unit, helperText: help ?? 'Default ${defaults[key]}', helperMaxLines: 2),
      );

  Widget toggle(String key, String label, {String? help}) => SwitchListTile(
        value: values[key] == true,
        onChanged: (v) => setState(() => values[key] = v),
        title: Text(label, style: const TextStyle(fontSize: 15)),
        subtitle: help == null ? null : Text(help, style: const TextStyle(color: C.dim, fontSize: 12)),
        contentPadding: EdgeInsets.zero,
      );

  Widget pair(Widget a, Widget b) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]);
}

/* ------------------------------ Player ------------------------------ */

class PlayerSettingsPage extends StatefulWidget {
  const PlayerSettingsPage({super.key});
  @override
  State<PlayerSettingsPage> createState() => _PlayerSettingsPageState();
}

class _PlayerSettingsPageState extends _SettingsState<PlayerSettingsPage> {
  @override
  String get section => 'player';
  @override
  String get title => 'Player settings';

  @override
  List<Widget> buildSections() => [
        group('Engine', Icons.smart_display_rounded, subtitle: 'The app has two players built in. A channel can override this in its editor.', [
          SegmentedButton<String>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(selectedBackgroundColor: C.accent, selectedForegroundColor: Colors.white, foregroundColor: C.dim, side: const BorderSide(color: C.line)),
            segments: const [
              ButtonSegment(value: 'exo', label: Text('ExoPlayer'), icon: Icon(Icons.hd_rounded, size: 18)),
              ButtonSegment(value: 'basic', label: Text('Basic'), icon: Icon(Icons.play_circle_outline_rounded, size: 18)),
            ],
            selected: {(values['engine'] ?? 'exo').toString()},
            onSelectionChanged: (s) => setState(() => values['engine'] = s.first),
          ),
          Text(
            values['engine'] == 'basic'
                ? 'Basic: Flutter\'s own player. No DRM or in-player quality list, but sometimes plays links ExoPlayer refuses.'
                : 'ExoPlayer: quality switching (HD/SD), ClearKey and Widevine, buffering control. Recommended.',
            style: const TextStyle(color: C.dim, fontSize: 12.5),
          ),
          toggle('fallbackEngine', 'Try the other engine on failure', help: 'If a channel fails after all retries, switch engines once before showing an error. DRM channels always use ExoPlayer.'),
        ]),
        group('Reconnecting', Icons.sync_rounded, [
          pair(number('retries', 'Retries', help: 'Per engine. Default ${defaults['retries']}'), number('retryDelaySeconds', 'Retry delay', unit: 's', help: 'Grows each try. Default ${defaults['retryDelaySeconds']}')),
          number('startTimeoutSeconds', 'Start timeout', unit: 's', help: 'No picture after this long counts as a failure. Default ${defaults['startTimeoutSeconds']}'),
        ]),
        group('Buffering (ExoPlayer)', Icons.hourglass_bottom_rounded, subtitle: 'Bigger buffers stall less on weak networks but start slower.', [
          pair(number('minBufferMs', 'Min buffer', unit: 'ms'), number('maxBufferMs', 'Max buffer', unit: 'ms')),
          pair(number('bufferForPlaybackMs', 'Start after', unit: 'ms'), number('bufferForPlaybackAfterRebufferMs', 'Resume after stall', unit: 'ms')),
        ]),
        group('Requests & quality', Icons.tune_rounded, [
          text('userAgent', 'Default User-Agent', help: 'Sent when a channel has no User-Agent of its own.'),
          number('mediumMaxHeight', '"Wastani" quality up to', unit: 'p', help: 'Users who choose Wastani get the best variant at or below this. Default ${defaults['mediumMaxHeight']}p'),
          toggle('liveStream', 'Treat streams as live', help: 'Turn off only if most channels are recorded videos.'),
          toggle('allowExternal', 'Allow outside players (VLC, MX Player)', help: 'When off, everyone uses the MixMax player even if they chose another one.'),
        ]),
        group('Messages', Icons.chat_bubble_outline_rounded, [
          text('errorMessage', 'Error shown when a channel won\'t play', multiline: true),
          text('notice', 'Notice above the video (optional)', help: 'e.g. "Tunarekebisha vituo vya michezo, samahani." Leave empty for none.', multiline: true),
        ]),
      ];
}

/* ------------------------------ Payments ------------------------------ */

class PaymentSettingsPage extends StatefulWidget {
  const PaymentSettingsPage({super.key});
  @override
  State<PaymentSettingsPage> createState() => _PaymentSettingsPageState();
}

class _Net {
  _Net(Map m)
      : id = TextEditingController(text: (m['id'] ?? '').toString()),
        name = TextEditingController(text: (m['name'] ?? '').toString()),
        prefixes = TextEditingController(text: ((m['prefixes'] as List?) ?? const []).join(', ')),
        enabled = m['enabled'] != false;
  final TextEditingController id, name, prefixes;
  bool enabled;
  Map<String, dynamic> toJson() => {'id': id.text.trim().toLowerCase(), 'name': name.text.trim(), 'enabled': enabled, 'prefixes': prefixes.text};
  void dispose() {
    id.dispose();
    name.dispose();
    prefixes.dispose();
  }
}

class _PaymentSettingsPageState extends _SettingsState<PaymentSettingsPage> {
  @override
  String get section => 'payments';
  @override
  String get title => 'Payment settings';

  List<_Net> _nets = [];

  @override
  void afterLoad() {
    for (final n in _nets) {
      n.dispose();
    }
    _nets = [for (final n in (values['networks'] as List? ?? const [])) _Net(n as Map)];
  }

  @override
  Map<String, dynamic> collect() => {...super.collect(), 'networks': [for (final n in _nets) n.toJson()]};

  @override
  void dispose() {
    for (final n in _nets) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  List<Widget> buildSections() {
    final providers = ((extra['providers'] as List?) ?? const []).map((e) => e.toString()).toList();
    final env = (extra['envProvider'] ?? '').toString();
    final active = (extra['activeProvider'] ?? '').toString();
    final cur = (values['provider'] ?? '').toString();
    return [
      group('Status', Icons.power_settings_new_rounded, [
        toggle('enabled', 'Accept payments', help: 'Turn off during provider outages. Users see the message below instead of the pay button.'),
        if (values['enabled'] != true) text('disabledMessage', 'Message while payments are off', multiline: true),
      ]),
      group('Provider', Icons.account_balance_rounded, subtitle: 'Live now: $active. Provider keys stay in the server environment (Railway variables).', [
        DropdownButtonFormField<String>(
          key: ValueKey('prov-$cur'),
          initialValue: providers.contains(cur) ? cur : '',
          dropdownColor: C.surface2,
          decoration: const InputDecoration(labelText: 'Provider for new payments'),
          items: [
            DropdownMenuItem(value: '', child: Text('Server default ($env)')),
            for (final p in providers) DropdownMenuItem(value: p, child: Text(p)),
          ],
          onChanged: (v) => setState(() => values['provider'] = v ?? ''),
        ),
        const Text('Payments already waiting finish with the provider they started with.', style: TextStyle(color: C.dim, fontSize: 12)),
      ]),
      group('Networks', Icons.sim_card_outlined, subtitle: 'Shown on the payment screen in this order. Prefixes pick the network from the phone number.', [
        for (var i = 0; i < _nets.length; i++) _netRow(i),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _nets.add(_Net(const {'enabled': true}))),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add network'),
          ),
        ),
      ]),
      group('Waiting for the PIN', Icons.timer_outlined, [
        pair(number('pollSeconds', 'Check every', unit: 's'), number('waitSeconds', 'Wait up to', unit: 's')),
        number('expireMinutes', 'Mark unpaid after', unit: 'min', help: 'Pending payments older than this are marked failed. Default ${defaults['expireMinutes']}'),
      ]),
      group('Messages', Icons.chat_bubble_outline_rounded, subtitle: 'In the wait message you can use {amount}, {network} and {phone}.', [
        text('waitMessage', 'While waiting for the PIN', multiline: true),
        text('successMessage', 'After a successful payment', multiline: true),
        text('pendingMessage', 'If the user closes before confirmation', multiline: true),
        text('secureNote', 'Note under the pay button'),
        text('notice', 'Notice at the top of the payment screen (optional)', multiline: true),
      ]),
    ];
  }

  Widget _netRow(int i) {
    final n = _nets[i];
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(color: C.surface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
      child: Column(children: [
        Row(children: [
          Expanded(child: TextField(controller: n.name, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Name', isDense: true))),
          const SizedBox(width: 8),
          SizedBox(width: 110, child: TextField(controller: n.id, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'ID', isDense: true))),
          Switch(value: n.enabled, onChanged: (v) => setState(() => n.enabled = v)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(controller: n.prefixes, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Prefixes', hintText: '074, 075', isDense: true)),
          ),
          IconButton(tooltip: 'Up', onPressed: i == 0 ? null : () => setState(() => _nets.insert(i - 1, _nets.removeAt(i))), icon: const Icon(Icons.arrow_upward_rounded, size: 20)),
          IconButton(
            tooltip: 'Remove',
            onPressed: _nets.length <= 1 ? null : () => setState(() => _nets.removeAt(i).dispose()),
            icon: const Icon(Icons.delete_outline_rounded, size: 20, color: C.bad),
          ),
        ]),
      ]),
    );
  }
}
