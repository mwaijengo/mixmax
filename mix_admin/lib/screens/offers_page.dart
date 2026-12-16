import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';

class OffersPage extends StatefulWidget {
  const OffersPage({super.key});
  @override
  State<OffersPage> createState() => _OffersPageState();
}

class _OffersPageState extends State<OffersPage> {
  List<Map<String, dynamic>>? _offers;
  String? _error;
  Timer? _tick;

  AdminApi get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && (_offers?.isNotEmpty ?? false)) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await _api.list('/offers');
      if (!mounted) return;
      setState(() {
        _offers = [for (final r in rows) Map<String, dynamic>.from(r as Map)];
        _error = null;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _openEditor([Map<String, dynamic>? existing]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.92),
      builder: (_) => _OfferEditorSheet(api: _api, existing: existing),
    );
    if (saved == true) await _load();
  }

  Future<void> _toggleActive(Map<String, dynamic> o) async {
    final next = !(o['isActive'] == true);
    try {
      await _api.patch('/offers/${o['id']}', {'is_active': next});
      if (mounted) toast(context, next ? 'Offer resumed' : 'Offer paused');
      await _load();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _delete(Map<String, dynamic> o) async {
    final ok = await confirmDialog(
      context,
      title: 'Delete offer?',
      message: 'Remove "${o['name']}"? Users who already claimed keep their subscription time.',
    );
    if (!ok) return;
    try {
      await _api.delete('/offers/${o['id']}');
      await _load();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  String _durationText(Map<String, dynamic> o) {
    final v = (o['durationValue'] as num?)?.toInt() ?? 1;
    final u = (o['durationUnit'] ?? 'days').toString();
    final singular = v == 1;
    return switch (u) {
      'hours' => '$v ${singular ? 'hour' : 'hours'}',
      'weeks' => '$v ${singular ? 'week' : 'weeks'}',
      'months' => '$v ${singular ? 'month' : 'months'}',
      _ => '$v ${singular ? 'day' : 'days'}',
    };
  }

  String _countdown(String? iso) {
    final dt = iso == null ? null : DateTime.tryParse(iso);
    if (dt == null) return '—';
    final diff = dt.toLocal().difference(DateTime.now());
    if (diff <= Duration.zero) return 'Expired';
    final d = diff.inDays;
    final h = (diff.inHours % 24).toString().padLeft(2, '0');
    final m = (diff.inMinutes % 60).toString().padLeft(2, '0');
    final s = (diff.inSeconds % 60).toString().padLeft(2, '0');
    return d > 0 ? '${d}d $h:$m:$s' : '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return PageFrame(
      title: 'Offers (Ofa)',
      actions: [
        IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _load),
      ],
      fab: FloatingActionButton.extended(
        onPressed: () => _openEditor(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New Offer'),
      ),
      body: _error != null && _offers == null
          ? ErrorState(message: _error!, onRetry: _load)
          : _offers == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  color: C.accent,
                  onRefresh: _load,
                  child: Constrained(
                    maxWidth: 820,
                    child: _offers!.isEmpty
                        ? ListView(padding: const EdgeInsets.all(32), children: [
                            const SizedBox(height: 60),
                            const Icon(Icons.local_offer_outlined, size: 54, color: C.dim),
                            const SizedBox(height: 12),
                            const Center(
                              child: Text('No offers created yet', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                            ),
                            const SizedBox(height: 6),
                            const Center(
                              child: Text(
                                'Create a free or discounted limited-time offer for MixMax users.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: C.dim, fontSize: 13.5),
                              ),
                            ),
                            const SizedBox(height: 20),
                            Center(
                              child: FilledButton.icon(
                                onPressed: () => _openEditor(),
                                icon: const Icon(Icons.add_rounded),
                                label: const Text('Create First Offer'),
                              ),
                            ),
                          ])
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                            itemCount: _offers!.length,
                            itemBuilder: (_, i) => _offerCard(_offers![i]),
                          ),
                  ),
                ),
    );
  }

  Widget _offerCard(Map<String, dynamic> o) {
    final isFree = o['isFree'] == true;
    final price = (o['price'] as num?)?.toInt() ?? 0;
    final origPrice = (o['originalPrice'] as num?)?.toInt();
    final maxClaims = (o['maxClaims'] as num?)?.toInt() ?? 1;
    final claimed = (o['claimedCount'] as num?)?.toInt() ?? 0;
    final remaining = (o['remaining'] as num?)?.toInt() ?? (maxClaims - claimed).clamp(0, maxClaims);
    final isActive = o['isActive'] == true;
    final exp = DateTime.tryParse(o['expiresAt']?.toString() ?? '');
    final expired = exp == null || !exp.isAfter(DateTime.now());
    final status = !isActive
        ? ('PAUSED', C.dim)
        : expired
            ? ('EXPIRED', C.bad)
            : remaining <= 0
                ? ('SOLD OUT', C.warn)
                : ('LIVE', C.ok);
    final progress = maxClaims > 0 ? (claimed / maxClaims).clamp(0.0, 1.0) : 0.0;

    return Panel(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: (isFree ? C.ok : C.accent).withAlpha(32),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              isFree ? Icons.card_giftcard_rounded : Icons.local_fire_department_rounded,
              color: isFree ? C.ok : C.accent,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(o['name'].toString(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                Pill(status.$1, color: status.$2),
              ]),
              if ((o['description']?.toString() ?? '').isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(o['description'].toString(), style: const TextStyle(color: C.dim, fontSize: 13)),
              ],
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 6, children: [
          Pill(_durationText(o), color: C.accent),
          Pill(
            isFree
                ? 'FREE (Bure)'
                : origPrice != null && origPrice > price
                    ? 'Tsh ${Fmt.money(price)} (was ${Fmt.money(origPrice)})'
                    : 'Tsh ${Fmt.money(price)}',
            color: isFree ? C.ok : C.warn,
          ),
          Pill('Ends in ${_countdown(o['expiresAt']?.toString())}'),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Text(
            '$claimed claimed · $remaining left of $maxClaims',
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          const Spacer(),
          Text('${(progress * 100).round()}%', style: const TextStyle(color: C.dim, fontSize: 12)),
        ]),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 7,
            backgroundColor: C.surface2,
            color: remaining <= 0 ? C.warn : C.accent,
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          TextButton.icon(
            onPressed: () => _toggleActive(o),
            icon: Icon(isActive ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded, size: 18),
            label: Text(isActive ? 'Pause' : 'Resume'),
          ),
          TextButton.icon(
            onPressed: () => _openEditor(o),
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Edit'),
          ),
          const Spacer(),
          IconButton(
            onPressed: () => _delete(o),
            icon: const Icon(Icons.delete_outline_rounded, color: C.bad),
          ),
        ]),
      ]),
    );
  }
}

class _OfferEditorSheet extends StatefulWidget {
  const _OfferEditorSheet({required this.api, this.existing});
  final AdminApi api;
  final Map<String, dynamic>? existing;

  @override
  State<_OfferEditorSheet> createState() => _OfferEditorSheetState();
}

class _OfferEditorSheetState extends State<_OfferEditorSheet> {
  static const _units = [
    ('hours', 'Hours'),
    ('days', 'Days'),
    ('weeks', 'Weeks'),
    ('months', 'Months'),
  ];
  static const _durationPresets = [
    (1, 'hours', '1 Hour'),
    (6, 'hours', '6 Hours'),
    (1, 'days', '1 Day'),
    (3, 'days', '3 Days'),
    (1, 'weeks', '1 Week'),
    (1, 'months', '1 Month'),
  ];
  static const _qtyPresets = [30, 50, 100, 500, 1000];
  static const _expiryPresets = [
    (1, '1h'),
    (6, '6h'),
    (24, '24h'),
    (72, '3d'),
    (168, '7d'),
  ];

  late final TextEditingController _name;
  late final TextEditingController _desc;
  late final TextEditingController _durationVal;
  late final TextEditingController _price;
  late final TextEditingController _origPrice;
  late final TextEditingController _maxClaims;

  String _durationUnit = 'hours';
  bool _isFree = true;
  late DateTime _expiresAt;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?['name']?.toString() ?? '');
    _desc = TextEditingController(text: e?['description']?.toString() ?? '');
    _durationVal = TextEditingController(text: '${e?['durationValue'] ?? 1}');
    _durationUnit = e?['durationUnit']?.toString() ?? 'hours';
    _isFree = e == null ? true : (e['isFree'] == true);
    _price = TextEditingController(text: e != null && (e['price'] as num? ?? 0) > 0 ? '${e['price']}' : '1500');
    _origPrice = TextEditingController(text: e?['originalPrice'] != null ? '${e!['originalPrice']}' : '');
    _maxClaims = TextEditingController(text: '${e?['maxClaims'] ?? 100}');
    final parsedExp = e?['expiresAt'] != null ? DateTime.tryParse(e!['expiresAt'].toString())?.toLocal() : null;
    _expiresAt = (parsedExp != null && parsedExp.isAfter(DateTime.now()))
        ? parsedExp
        : DateTime.now().add(const Duration(hours: 24));
  }

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    _durationVal.dispose();
    _price.dispose();
    _origPrice.dispose();
    _maxClaims.dispose();
    super.dispose();
  }

  Future<void> _pickCustomExpiry() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _expiresAt,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_expiresAt),
    );
    if (time == null || !mounted) return;
    setState(() {
      _expiresAt = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final durVal = int.tryParse(_durationVal.text.trim()) ?? 0;
    final maxClaims = int.tryParse(_maxClaims.text.trim()) ?? 0;
    final price = _isFree ? 0 : (int.tryParse(_price.text.trim()) ?? 0);
    final origPrice = _isFree || _origPrice.text.trim().isEmpty ? null : int.tryParse(_origPrice.text.trim());

    if (name.isEmpty) return toast(context, 'Enter an offer name', error: true);
    if (durVal < 1) return toast(context, 'Enter a valid duration', error: true);
    if (!_isFree && price < 100) return toast(context, 'Enter an offer price (Tsh 100+)', error: true);
    if (maxClaims < 1) return toast(context, 'Enter how many users can claim', error: true);
    if (!_expiresAt.isAfter(DateTime.now())) {
      return toast(context, 'Expiry time must be in the future', error: true);
    }

    setState(() => _saving = true);
    final payload = {
      'name': name,
      'description': _desc.text.trim(),
      'duration_value': durVal,
      'duration_unit': _durationUnit,
      'is_free': _isFree,
      'price': price,
      'original_price': origPrice,
      'max_claims': maxClaims,
      'expires_at': _expiresAt.toUtc().toIso8601String(),
    };
    try {
      if (widget.existing == null) {
        await widget.api.post('/offers', payload);
      } else {
        await widget.api.patch('/offers/${widget.existing!['id']}', payload);
      }
      if (!mounted) return;
      toast(context, widget.existing == null ? 'Offer launched!' : 'Offer updated');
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
    final priceVal = int.tryParse(_price.text.trim()) ?? 0;
    final origVal = int.tryParse(_origPrice.text.trim()) ?? 0;
    final pct = (!_isFree && origVal > priceVal && priceVal > 0)
        ? (((origVal - priceVal) / origVal) * 100).round()
        : null;

    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
          child: Row(children: [
            const Icon(Icons.local_offer_rounded, color: C.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                widget.existing == null ? 'Create Flash Offer' : 'Edit Offer',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, color: C.dim)),
          ]),
        ),
        Flexible(
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 8, 20, MediaQuery.of(context).viewInsets.bottom + 20),
            children: [
              TextField(
                controller: _name,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'Offer Name',
                  hintText: 'e.g. Ofa ya Siku ya Mpira, Bure Saa 1',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _desc,
                maxLength: 240,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Short message (optional)',
                  hintText: 'e.g. Wahi kabla hazijaisha! Tazama vituo vyote live.',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 16),
              const Text('VIEWING PERIOD', style: TextStyle(color: C.dim, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.7)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (n, unit, label) in _durationPresets)
                  ChoiceChip(
                    label: Text(label),
                    selected: _durationUnit == unit && _durationVal.text.trim() == '$n',
                    onSelected: (_) => setState(() {
                      _durationUnit = unit;
                      _durationVal.text = '$n';
                    }),
                  ),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                SizedBox(
                  width: 96,
                  child: TextField(
                    controller: _durationVal,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(labelText: 'Time', isDense: true),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _durationUnit,
                    decoration: const InputDecoration(labelText: 'Unit', isDense: true),
                    items: [for (final (u, l) in _units) DropdownMenuItem(value: u, child: Text(l))],
                    onChanged: (v) => setState(() => _durationUnit = v ?? 'hours'),
                  ),
                ),
              ]),
              const SizedBox(height: 18),
              const Text('OFFER TYPE', style: TextStyle(color: C.dim, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.7)),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: C.accent,
                  selectedForegroundColor: Colors.white,
                  foregroundColor: C.dim,
                  side: const BorderSide(color: C.line),
                ),
                segments: const [
                  ButtonSegment(value: true, label: Text('Free (Bure)'), icon: Icon(Icons.card_giftcard_rounded, size: 18)),
                  ButtonSegment(value: false, label: Text('Discount Price'), icon: Icon(Icons.payments_rounded, size: 18)),
                ],
                selected: {_isFree},
                onSelectionChanged: (s) => setState(() => _isFree = s.first),
              ),
              if (!_isFree) ...[
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _price,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: 'Offer Price (Tsh)', prefixText: 'Tsh '),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _origPrice,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: 'Normal Price (opt)', prefixText: 'Tsh '),
                    ),
                  ),
                ]),
                if (pct != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('Users will see -$pct% PUNGUZO badge', style: const TextStyle(color: C.ok, fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ),
              ],
              const SizedBox(height: 18),
              const Text('QUANTITY LIMIT (HOW MANY USERS)', style: TextStyle(color: C.dim, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.7)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final q in _qtyPresets)
                  ChoiceChip(
                    label: Text('$q users'),
                    selected: _maxClaims.text.trim() == '$q',
                    onSelected: (_) => setState(() => _maxClaims.text = '$q'),
                  ),
              ]),
              const SizedBox(height: 10),
              TextField(
                controller: _maxClaims,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Exact quantity of offers', hintText: 'e.g. 30 or 1000'),
              ),
              const SizedBox(height: 18),
              const Text('OFFER EXPIRES AT', style: TextStyle(color: C.dim, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.7)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (hrs, label) in _expiryPresets)
                  ActionChip(
                    label: Text('In $label'),
                    onPressed: () => setState(() => _expiresAt = DateTime.now().add(Duration(hours: hrs))),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.calendar_today_rounded, size: 15),
                  label: const Text('Pick date/time'),
                  onPressed: _pickCustomExpiry,
                ),
              ]),
              const SizedBox(height: 8),
              Panel(
                color: C.surface2,
                padding: const EdgeInsets.all(12),
                child: Row(children: [
                  const Icon(Icons.timer_rounded, color: C.accent, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Expires: ${Fmt.dateTime(_expiresAt.toUtc().toIso8601String())}',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                icon: _saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.rocket_launch_rounded),
                label: Text(widget.existing == null ? 'Launch Offer Now' : 'Save Changes'),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}
