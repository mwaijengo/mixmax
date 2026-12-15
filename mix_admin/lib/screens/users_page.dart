import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/form.dart';
import '../widgets/ui.dart';
import 'grant_access.dart';
import 'content_pages.dart';

typedef _Map = Map<String, dynamic>;

class UsersPage extends StatefulWidget {
  const UsersPage({super.key});
  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  static const _filters = ['all', 'active', 'expired', 'none'];
  static const _labels = ['All', 'Subscribed', 'Expired', 'No plan'];

  final List<_Map> _items = [];
  int _total = 0;
  int _filter = 0;
  String _q = '';
  bool _loading = true;
  bool _more = false;
  String? _error;
  Timer? _debounce;

  AdminApi get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    setState(() {
      if (more) {
        _more = true;
      } else {
        _loading = _items.isEmpty;
      }
    });
    try {
      final offset = more ? _items.length : 0;
      final r = await _api.get('/users?limit=40&offset=$offset&filter=${_filters[_filter]}&q=${Uri.encodeQueryComponent(_q)}') as Map;
      if (!mounted) return;
      final list = (r['items'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      setState(() {
        if (!more) _items.clear();
        _items.addAll(list);
        _total = r['total'] as int;
        _error = null;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _more = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PageFrame(
      title: 'Users',
      actions: [Center(child: Padding(padding: const EdgeInsets.only(right: 8), child: Pill('$_total total', color: C.dim)))],
      body: Constrained(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: SearchBox(
              hint: 'Search name, phone or ID',
              onChanged: (v) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 350), () {
                  _q = v.trim();
                  _load();
                });
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: FilterChips(
              labels: _labels,
              selected: _filter,
              onSelected: (i) {
                setState(() => _filter = i);
                _load();
              },
            ),
          ),
          Expanded(child: _list()),
        ]),
      ),
    );
  }

  Widget _list() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null && _items.isEmpty) return ErrorState(message: _error!, onRetry: _load);
    if (_items.isEmpty) {
      return const EmptyState(icon: Icons.people_alt_rounded, title: 'No users found', subtitle: 'Users appear here when they open the app.');
    }
    return RefreshIndicator(
      color: C.accent,
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        itemCount: _items.length + (_items.length < _total ? 1 : 0),
        itemBuilder: (ctx, i) {
          if (i == _items.length) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: OutlinedButton(onPressed: _more ? null : () => _load(more: true), child: Text(_more ? 'Loading…' : 'Load more (${_total - _items.length} left)')),
            );
          }
          return _UserTile(user: _items[i], onTap: () async {
            await showPanel<void>(ctx, UserDetail(userId: _items[i]['id'] as int));
            if (mounted) _load();
          });
        },
      ),
    );
  }
}

class _UserTile extends StatelessWidget {
  const _UserTile({required this.user, required this.onTap});
  final _Map user;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final sub = user['subscription'] as Map?;
    final name = (user['name'] ?? '').toString();
    final phone = (user['phone'] ?? '').toString();
    return Panel(
      margin: const EdgeInsets.only(bottom: 10),
      onTap: onTap,
      child: Row(children: [
        Avatar(name.isNotEmpty ? name : 'U'),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name.isNotEmpty ? name : 'Guest #${user['id']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(phone.isNotEmpty ? phone : 'No phone · joined ${Fmt.ago(user['created_at'])}', style: const TextStyle(color: C.dim, fontSize: 13)),
          ]),
        ),
        const SizedBox(width: 8),
        sub == null
            ? const Pill('NO PLAN')
            : Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Pill(sub['planName'].toString().toUpperCase(), color: C.ok),
                const SizedBox(height: 4),
                Text('${_timeLeft(sub['expiresAt'])} left', style: const TextStyle(color: C.dim, fontSize: 12)),
              ]),
      ]),
    );
  }
}

/// Full user record with every admin action.
class UserDetail extends StatefulWidget {
  const UserDetail({super.key, required this.userId});
  final int userId;
  @override
  State<UserDetail> createState() => _UserDetailState();
}

class _UserDetailState extends State<UserDetail> {
  _Map? _u;
  String? _error;
  bool _busy = false;

  AdminApi get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _api.get('/users/${widget.userId}');
      if (mounted) setState(() => _u = Map<String, dynamic>.from(r as Map));
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _run(Future<void> Function() fn, String done) async {
    setState(() => _busy = true);
    try {
      await fn();
      if (mounted) toast(context, done);
      await _load();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _grant() async {
    final u = _u!;
    final sub = u['subscription'] as Map?;
    final name = (u['name'] ?? '').toString();
    final saved = await showPanel<bool>(
      context,
      GrantAccessSheet(
        api: _api,
        userId: widget.userId,
        userName: name.isNotEmpty ? name : 'Guest #${u['id']}',
        currentExpiry: sub == null ? null : DateTime.tryParse(sub['expiresAt'].toString())?.toLocal(),
      ),
    );
    if (saved == true) await _load();
  }

  Future<void> _revoke() async {
    final ok = await confirmDialog(context, title: 'End access now?', message: 'The user loses their subscription immediately.', confirmLabel: 'End access');
    if (ok) await _run(() => _api.post('/users/${widget.userId}/revoke'), 'Access ended');
  }

  Future<void> _edit() async {
    final r = await showForm(
      context,
      title: 'Edit user',
      fields: const [F('name', 'Name', FT.text), F('phone', 'Phone', FT.text, hint: '2557…')],
      values: {'name': _u!['name'], 'phone': _u!['phone']},
    );
    if (r?.data == null) return;
    await _run(() => _api.patch('/users/${widget.userId}', r!.data!), 'User saved');
  }

  Future<void> _notify() async {
    final channels = await loadOptions(_api, '/channels', none: 'Nothing');
    if (!mounted) return;
    final r = await showForm(
      context,
      title: 'Message this user',
      submitLabel: 'Send',
      isCreate: true,
      fields: [
        const F('title', 'Title', FT.text, required: true),
        const F('body', 'Message', FT.multiline, required: true),
        F('channel_id', 'Opens channel when tapped', FT.select, options: channels),
      ],
    );
    if (r?.data == null) return;
    await _run(() => _api.post('/notifications', {...r!.data!, 'audience': 'user', 'user_id': widget.userId}), 'Message sent');
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(context, title: 'Delete this user?', message: 'Their account, payments and subscriptions are permanently removed.');
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await _api.delete('/users/${widget.userId}');
      if (mounted) {
        toast(context, 'User deleted');
        Navigator.pop(context);
      }
    } on ApiError catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, e.message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return SizedBox(height: 260, child: ErrorState(message: _error!, onRetry: _load));
    final u = _u;
    if (u == null) return const SizedBox(height: 260, child: Center(child: CircularProgressIndicator()));
    final sub = u['subscription'] as Map?;
    final name = (u['name'] ?? '').toString();
    final payments = (u['payments'] as List).cast<Map>();

    return Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 8, 6),
        child: Row(children: [
          Avatar(name.isNotEmpty ? name : 'U', size: 52),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name.isNotEmpty ? name : 'Guest #${u['id']}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
              Text('${(u['phone'] ?? 'No phone')}  ·  ID ${u['id']}', style: const TextStyle(color: C.dim, fontSize: 13)),
              Text('Joined ${Fmt.date(u['created_at'])}', style: const TextStyle(color: C.dim, fontSize: 12.5)),
            ]),
          ),
          IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, color: C.dim)),
        ]),
      ),
      Flexible(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Panel(
              color: C.surface2,
              child: Row(children: [
                Icon(sub == null ? Icons.lock_outline_rounded : Icons.verified_rounded, color: sub == null ? C.dim : C.ok),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(sub == null ? 'No active plan' : sub['planName'].toString(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    Text(sub == null ? 'This user cannot watch paid channels.' : 'Until ${Fmt.dateTime(sub['expiresAt'])} · ${_timeLeft(sub['expiresAt'])} left', style: const TextStyle(color: C.dim, fontSize: 13)),
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 10, children: [
              FilledButton.icon(onPressed: _busy ? null : _grant, icon: const Icon(Icons.more_time_rounded, size: 19), label: Text(sub == null ? 'Grant access' : 'Manage time')),
              if (sub != null) OutlinedButton.icon(onPressed: _busy ? null : _revoke, icon: const Icon(Icons.block_rounded, size: 19), label: const Text('End access')),
              OutlinedButton.icon(onPressed: _busy ? null : _notify, icon: const Icon(Icons.notifications_active_outlined, size: 19), label: const Text('Message')),
              OutlinedButton.icon(onPressed: _busy ? null : _edit, icon: const Icon(Icons.edit_outlined, size: 19), label: const Text('Edit')),
              OutlinedButton.icon(
                onPressed: _busy ? null : _delete,
                icon: const Icon(Icons.delete_outline_rounded, size: 19),
                label: const Text('Delete'),
                style: OutlinedButton.styleFrom(foregroundColor: C.bad, side: BorderSide(color: C.bad.withAlpha(90))),
              ),
            ]),
            const SectionLabel('Access history'),
            if ((u['subscriptions'] as List? ?? const []).isEmpty)
              const Text('No access granted yet.', style: TextStyle(color: C.dim))
            else
              for (final h in (u['subscriptions'] as List).cast<Map>().take(10)) _historyRow(h),
            const SectionLabel('Payments'),
            if (payments.isEmpty)
              const Text('No payments yet.', style: TextStyle(color: C.dim))
            else
              for (final p in payments.take(10))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Panel(
                    color: C.surface2,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${Fmt.tzs(p['amount'] as num)} · ${p['plan_id']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text('${p['network']} · ${Fmt.dateTime(p['created_at'])}', style: const TextStyle(color: C.dim, fontSize: 12.5)),
                        ]),
                      ),
                      Pill(p['status'].toString().toUpperCase(), color: statusColor(p['status'].toString())),
                    ]),
                  ),
                ),
          ]),
        ),
      ),
    ]);
  }
}

String _timeLeft(dynamic iso) {
  final end = DateTime.tryParse('$iso');
  if (end == null) return '';
  final d = end.difference(DateTime.now());
  if (d <= Duration.zero) return 'no time';
  if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h';
  if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
  return '${d.inMinutes.clamp(1, 59)}m';
}

Widget _historyRow(Map h) {
  final end = DateTime.tryParse('${h['expires_at']}');
  final active = end != null && end.isAfter(DateTime.now()) && (DateTime.tryParse('${h['starts_at']}')?.isBefore(end) ?? true);
  final admin = h['source'] == 'admin';
  final note = (h['note'] ?? '').toString();
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Panel(
      color: C.surface2,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(children: [
        Icon(admin ? Icons.card_giftcard_rounded : Icons.payments_rounded, size: 20, color: active ? C.ok : C.dim),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${h['plan_name'] ?? h['plan_id']} · ${admin ? 'by admin' : 'paid'}', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('${Fmt.dateTime(h['starts_at'])} → ${Fmt.dateTime(h['expires_at'])}', style: const TextStyle(color: C.dim, fontSize: 12.5)),
            if (note.isNotEmpty) Text(note, style: const TextStyle(color: C.dim, fontSize: 12.5, fontStyle: FontStyle.italic)),
          ]),
        ),
        if (active) const Pill('ACTIVE', color: C.ok),
      ]),
    ),
  );
}

Color statusColor(String s) => switch (s) {
      'success' => C.ok,
      'pending' => C.warn,
      'failed' => C.bad,
      _ => C.dim,
    };
