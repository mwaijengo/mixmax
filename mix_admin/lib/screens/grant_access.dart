import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';

/// Grant, start fresh or remove viewing time for one user, in minutes, hours, days, weeks or months.
/// Returns true when something was saved.
class GrantAccessSheet extends StatefulWidget {
  const GrantAccessSheet({super.key, required this.api, required this.userId, required this.userName, this.currentExpiry});
  final AdminApi api;
  final int userId;
  final String userName;
  final DateTime? currentExpiry;

  @override
  State<GrantAccessSheet> createState() => _GrantAccessSheetState();
}

class _GrantAccessSheetState extends State<GrantAccessSheet> {
  static const _units = [
    ('minutes', 'Min', Icons.timer_outlined),
    ('hours', 'Hours', Icons.schedule_rounded),
    ('days', 'Days', Icons.today_rounded),
    ('weeks', 'Weeks', Icons.date_range_rounded),
    ('months', 'Months', Icons.calendar_month_rounded),
  ];
  static const _max = {'minutes': 525600, 'hours': 8760, 'days': 1825, 'weeks': 260, 'months': 60};
  static const _presets = [
    (30, 'minutes', '30 min'),
    (1, 'hours', '1 hour'),
    (6, 'hours', '6 hours'),
    (1, 'days', '1 day'),
    (3, 'days', '3 days'),
    (1, 'weeks', '1 week'),
    (2, 'weeks', '2 weeks'),
    (1, 'months', '1 month'),
    (3, 'months', '3 months'),
    (6, 'months', '6 months'),
  ];

  final _amount = TextEditingController(text: '1');
  final _note = TextEditingController();
  String _unit = 'days';
  String _mode = 'extend'; // extend | replace | reduce
  String _planId = 'gift';
  List<Map<String, dynamic>> _plans = [];
  bool _saving = false;

  bool get _hasTime => widget.currentExpiry != null && widget.currentExpiry!.isAfter(DateTime.now());

  @override
  void initState() {
    super.initState();
    _loadPlans();
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _loadPlans() async {
    try {
      final rows = await widget.api.list('/plans');
      if (mounted) setState(() => _plans = [for (final r in rows) Map<String, dynamic>.from(r as Map)]);
    } on ApiError {/* the gift plan still works */}
  }

  int? get _n {
    final n = int.tryParse(_amount.text.trim());
    if (n == null || n < 1 || n > _max[_unit]!) return null;
    return n;
  }

  DateTime _shift(DateTime d, int n, String unit, int sign) => switch (unit) {
        'minutes' => d.add(Duration(minutes: sign * n)),
        'hours' => d.add(Duration(hours: sign * n)),
        'days' => d.add(Duration(days: sign * n)),
        'weeks' => d.add(Duration(days: sign * n * 7)),
        _ => () {
            final m = DateTime(d.year, d.month + sign * n, 1, d.hour, d.minute, d.second);
            final last = DateTime(m.year, m.month + 1, 0).day;
            return DateTime(m.year, m.month, d.day > last ? last : d.day, d.hour, d.minute, d.second);
          }(),
      };

  /// What the expiry will be after saving (same rules as the server).
  DateTime? get _preview {
    final n = _n;
    if (n == null) return null;
    final now = DateTime.now();
    final cur = _hasTime ? widget.currentExpiry! : null;
    switch (_mode) {
      case 'reduce':
        if (cur == null) return null;
        final e = _shift(cur, n, _unit, -1);
        return e.isBefore(now) ? now : e;
      case 'replace':
        return _shift(now, n, _unit, 1);
      default:
        return _shift(cur ?? now, n, _unit, 1);
    }
  }

  static String _left(Duration d) {
    if (d <= Duration.zero) return 'no time';
    final days = d.inDays, h = d.inHours % 24, m = d.inMinutes % 60;
    if (days > 0) return '${days}d ${h}h';
    if (d.inHours > 0) return '${d.inHours}h ${m}m';
    return '${d.inMinutes.clamp(1, 59)}m';
  }

  Future<void> _save() async {
    final n = _n;
    if (n == null) {
      toast(context, 'Enter a whole number from 1 to ${_max[_unit]}', error: true);
      return;
    }
    if (_mode == 'reduce' && !_hasTime) {
      toast(context, 'This user has no time to remove', error: true);
      return;
    }
    if (_mode != 'extend') {
      final ok = await confirmDialog(
        context,
        title: _mode == 'replace' ? 'Start fresh?' : 'Remove time?',
        message: _mode == 'replace'
            ? 'The user\'s current time is ended and the new $n $_unit start now.'
            : '$n $_unit will be taken off the user\'s time.',
        confirmLabel: _mode == 'replace' ? 'Start fresh' : 'Remove',
        danger: _mode == 'reduce',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _saving = true);
    try {
      await widget.api.post('/users/${widget.userId}/grant', {
        'amount': n,
        'unit': _unit,
        'mode': _mode,
        'planId': _planId,
        'note': _note.text.trim(),
      });
      if (!mounted) return;
      toast(context, switch (_mode) { 'reduce' => 'Time removed', 'replace' => 'New period started', _ => 'Access granted' });
      Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        toast(context, e.message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final now = DateTime.now();
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
        child: Row(children: [
          const Icon(Icons.card_giftcard_rounded, color: C.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Manage access', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              Text(widget.userName, style: const TextStyle(color: C.dim, fontSize: 13)),
            ]),
          ),
          IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, color: C.dim)),
        ]),
      ),
      Flexible(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 6, 20, 16), children: [
          // Current state
          Panel(
            color: C.surface2,
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Icon(_hasTime ? Icons.verified_rounded : Icons.lock_outline_rounded, color: _hasTime ? C.ok : C.dim, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _hasTime
                      ? 'Has access until ${Fmt.dateTime(widget.currentExpiry!.toIso8601String())} · ${_left(widget.currentExpiry!.difference(now))} left'
                      : 'No active access right now',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 16),
          const _Label('What to do'),
          SegmentedButton<String>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(selectedBackgroundColor: C.accent, selectedForegroundColor: Colors.white, foregroundColor: C.dim, side: const BorderSide(color: C.line)),
            segments: [
              const ButtonSegment(value: 'extend', label: Text('Add time'), icon: Icon(Icons.add_rounded, size: 18)),
              const ButtonSegment(value: 'replace', label: Text('Start fresh'), icon: Icon(Icons.restart_alt_rounded, size: 18)),
              ButtonSegment(value: 'reduce', enabled: _hasTime, label: const Text('Remove'), icon: const Icon(Icons.remove_rounded, size: 18)),
            ],
            selected: {_mode},
            onSelectionChanged: (s) => setState(() => _mode = s.first),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              switch (_mode) {
                'replace' => 'Ends the current time and starts the new period now.',
                'reduce' => 'Takes time off the end. It never goes below now.',
                _ => _hasTime ? 'Added on top of the time the user already has.' : 'Starts now.',
              },
              style: const TextStyle(color: C.dim, fontSize: 12.5),
            ),
          ),
          const SizedBox(height: 16),
          const _Label('Quick pick'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (n, unit, label) in _presets)
              ChoiceChip(
                label: Text(label),
                selected: _unit == unit && _amount.text.trim() == '$n',
                onSelected: (_) => setState(() {
                  _unit = unit;
                  _amount.text = '$n';
                }),
              ),
          ]),
          const SizedBox(height: 16),
          const _Label('Or exact amount'),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _stepButton(Icons.remove_rounded, () => _step(-1)),
            const SizedBox(width: 8),
            SizedBox(
              width: 90,
              child: TextField(
                controller: _amount,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(errorText: _n == null ? '1–${_max[_unit]}' : null, isDense: true),
              ),
            ),
            const SizedBox(width: 8),
            _stepButton(Icons.add_rounded, () => _step(1)),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (id, label, icon) in _units)
              ChoiceChip(
                avatar: Icon(icon, size: 16, color: _unit == id ? Colors.white : C.dim),
                label: Text(label),
                selected: _unit == id,
                selectedColor: C.accent,
                labelStyle: TextStyle(color: _unit == id ? Colors.white : C.text, fontWeight: FontWeight.w600),
                showCheckmark: false,
                onSelected: (_) => setState(() => _unit = id),
              ),
          ]),
          if (_mode != 'reduce') ...[
            const SizedBox(height: 16),
            const _Label('Plan name the user sees'),
            DropdownButtonFormField<String>(
              initialValue: _planId,
              isExpanded: true,
              items: [
                const DropdownMenuItem(value: 'gift', child: Text('Zawadi (gift)')),
                for (final p in _plans)
                  if (p['id'] != 'gift')
                    DropdownMenuItem(value: p['id'].toString(), child: Text('${p['name']} · ${p['duration_days']} days')),
              ],
              onChanged: (v) => setState(() {
                _planId = v ?? 'gift';
                // Picking a real plan fills in its length; you can still change it.
                final p = _plans.where((x) => x['id'].toString() == _planId).firstOrNull;
                if (p != null) {
                  _unit = 'days';
                  _amount.text = '${p['duration_days']}';
                }
              }),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _note,
            maxLength: 200,
            decoration: const InputDecoration(labelText: 'Note (optional)', hintText: 'e.g. Compensation for outage, paid cash…'),
          ),
          // Result preview
          Panel(
            color: (_mode == 'reduce' ? C.bad : C.ok).withAlpha(25),
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Icon(Icons.event_available_rounded, color: _mode == 'reduce' ? C.bad : C.ok),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  preview == null
                      ? (_mode == 'reduce' && !_hasTime ? 'Nothing to remove.' : 'Enter a valid amount.')
                      : 'Access until ${Fmt.dateTime(preview.toIso8601String())}  ·  ${_left(preview.difference(now))} from now',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _saving || preview == null ? null : _save,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: _mode == 'reduce' ? C.bad : C.accent,
            ),
            icon: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Icon(_mode == 'reduce' ? Icons.remove_circle_outline_rounded : Icons.check_circle_outline_rounded),
            label: Text(switch (_mode) {
              'reduce' => 'Remove ${_amount.text.trim()} ${_unitWord()}',
              'replace' => 'Start ${_amount.text.trim()} ${_unitWord()} now',
              _ => 'Give ${_amount.text.trim()} ${_unitWord()}',
            }),
          ),
        ]),
      ),
    ]);
  }

  String _unitWord() {
    final one = _amount.text.trim() == '1';
    return switch (_unit) {
      'minutes' => one ? 'minute' : 'minutes',
      'hours' => one ? 'hour' : 'hours',
      'days' => one ? 'day' : 'days',
      'weeks' => one ? 'week' : 'weeks',
      _ => one ? 'month' : 'months',
    };
  }

  void _step(int by) {
    final n = (int.tryParse(_amount.text.trim()) ?? 0) + by;
    setState(() => _amount.text = '${n.clamp(1, _max[_unit]!)}');
  }

  Widget _stepButton(IconData icon, VoidCallback onTap) => IconButton.filledTonal(onPressed: onTap, icon: Icon(icon));
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text.toUpperCase(), style: const TextStyle(color: C.dim, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
      );
}
