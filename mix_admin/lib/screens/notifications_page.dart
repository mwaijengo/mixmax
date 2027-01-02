import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/form.dart';
import '../widgets/ui.dart';
import 'content_pages.dart';

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  static const _audiences = ['all', 'subscribed', 'free'];
  static const _audienceLabels = ['Everyone', 'Subscribers', 'No plan'];

  final _title = TextEditingController();
  final _body = TextEditingController();
  int _audience = 0;
  int? _channel;
  List<Opt> _channels = [const Opt(null, 'Nothing')];
  Map<String, dynamic>? _stats;
  List<Map<String, dynamic>>? _history;
  String? _error;
  bool _sending = false;

  AdminApi get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        _api.list('/notifications'),
        _api.get('/stats'),
        loadOptions(_api, '/channels', none: 'Nothing'),
      ]);
      if (!mounted) return;
      setState(() {
        _history = results[0] as List<Map<String, dynamic>>;
        _stats = Map<String, dynamic>.from(results[1] as Map);
        _channels = results[2] as List<Opt>;
        _error = null;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  int get _reach {
    final s = _stats;
    if (s == null) return 0;
    final users = s['users'] as int;
    final active = s['activeSubscribers'] as int;
    return switch (_audience) { 1 => active, 2 => users - active, _ => users };
  }

  Future<void> _send() async {
    if (_title.text.trim().isEmpty || _body.text.trim().isEmpty) {
      toast(context, 'Write a title and a message first', error: true);
      return;
    }
    final ok = await confirmDialog(
      context,
      title: 'Send notification?',
      message: 'This will reach about $_reach user${_reach == 1 ? '' : 's'} (${_audienceLabels[_audience].toLowerCase()}).',
      confirmLabel: 'Send',
      danger: false,
    );
    if (!ok) return;
    setState(() => _sending = true);
    try {
      final res = await _api.post('/notifications', {
        'title': _title.text.trim(),
        'body': _body.text.trim(),
        'audience': _audiences[_audience],
        if (_channel != null) 'channel_id': _channel,
      });
      _title.clear();
      _body.clear();
      if (mounted) {
        final push = res is Map ? res['push'] as Map? : null;
        final configured = push?['configured'] == true;
        final sent = (push?['sent'] as num?)?.toInt() ?? 0;
        final mode = push?['mode']?.toString() ?? '';
        final msg = !configured
            ? 'Saved to inbox (Firebase push is not configured on the server yet).'
            : mode == 'topic'
                ? 'Notification pushed to all subscribed devices.'
                : sent > 0
                    ? 'Notification pushed to $sent device${sent == 1 ? '' : 's'}.'
                    : 'Notification saved (no devices with push enabled matched yet).';
        toast(context, msg, error: !configured);
      }
      await _load();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _delete(Map<String, dynamic> n) async {
    final ok = await confirmDialog(context, title: 'Delete notification?', message: 'It disappears from users\' inboxes.');
    if (!ok) return;
    try {
      await _api.delete('/notifications/${n['id']}');
      await _load();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PageFrame(
      title: 'Notifications',
      body: _error != null && _history == null
          ? ErrorState(message: _error!, onRetry: _load)
          : _history == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  color: C.accent,
                  onRefresh: _load,
                  child: Constrained(
                    maxWidth: 760,
                    child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
                      Panel(
                        padding: const EdgeInsets.all(16),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('New notification', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 14),
                          TextField(controller: _title, maxLength: 80, decoration: const InputDecoration(labelText: 'Title', counterText: '')),
                          const SizedBox(height: 12),
                          TextField(controller: _body, maxLength: 500, minLines: 3, maxLines: 6, decoration: const InputDecoration(labelText: 'Message')),
                          const SizedBox(height: 14),
                          const Text('Send to', style: TextStyle(color: C.dim, fontSize: 13)),
                          const SizedBox(height: 8),
                          FilterChips(labels: _audienceLabels, selected: _audience, onSelected: (i) => setState(() => _audience = i)),
                          const SizedBox(height: 14),
                          DropdownButtonFormField<dynamic>(
                            initialValue: _channel,
                            isExpanded: true,
                            dropdownColor: C.surface2,
                            hint: const Text('Nothing', style: TextStyle(color: C.dim)),
                            decoration: const InputDecoration(labelText: 'Opens channel when tapped (optional)'),
                            items: [for (final o in _channels) DropdownMenuItem<dynamic>(value: o.value, child: Text(o.label, overflow: TextOverflow.ellipsis))],
                            onChanged: (v) => setState(() => _channel = v as int?),
                          ),
                          const SizedBox(height: 16),
                          Row(children: [
                            Expanded(child: Text('Reaches about $_reach user${_reach == 1 ? '' : 's'}', style: const TextStyle(color: C.dim, fontSize: 13))),
                            FilledButton.icon(
                              onPressed: _sending ? null : _send,
                              icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.send_rounded, size: 19),
                              label: const Text('Send'),
                            ),
                          ]),
                        ]),
                      ),
                      const SizedBox(height: 4),
                      SectionLabel('History (${_history!.length})'),
                      if (_history!.isEmpty)
                        const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Nothing sent yet.', style: TextStyle(color: C.dim))))
                      else
                        for (final n in _history!)
                          Panel(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(n['title'].toString(), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                                  const SizedBox(height: 3),
                                  Text(n['body'].toString(), style: const TextStyle(color: C.dim, fontSize: 13.5)),
                                  const SizedBox(height: 8),
                                  Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                                    Pill(_audienceName(n), color: C.accent),
                                    Pill('${n['recipients']} users'),
                                    if (((n['push_sent'] as num?)?.toInt() ?? 0) > 0)
                                      Pill('${n['push_sent']} pushed', color: C.ok),
                                    if (n['channel_name'] != null) Pill('→ ${n['channel_name']}', color: C.ok),
                                    Text(Fmt.ago(n['created_at']), style: const TextStyle(color: C.dim, fontSize: 12)),
                                  ]),
                                ]),
                              ),
                              IconButton(onPressed: () => _delete(n), icon: const Icon(Icons.delete_outline_rounded, color: C.dim)),
                            ]),
                          ),
                    ]),
                  ),
                ),
    );
  }

  String _audienceName(Map<String, dynamic> n) => switch (n['audience']) {
        'subscribed' => 'Subscribers',
        'free' => 'No plan',
        'user' => 'To ${n['user_name'] ?? n['user_phone'] ?? 'one user'}',
        _ => 'Everyone',
      };
}
