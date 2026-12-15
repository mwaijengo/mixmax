import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import 'common.dart';

/// Settings top card: who the user is (name, phone), their device ID with a copy button,
/// and the subscription with a live countdown (days / hours / minutes / seconds).
class AccountCard extends StatefulWidget {
  const AccountCard({
    super.key,
    required this.user,
    required this.subscription,
    required this.deviceId,
    required this.onPay,
    required this.onDetails,
    required this.onEditName,
    required this.onEditPhone,
  });

  final AppUser? user;
  final Subscription? subscription;
  final String deviceId;
  final VoidCallback onPay;
  final VoidCallback onDetails;
  final VoidCallback onEditName;
  final VoidCallback onEditPhone;

  @override
  State<AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends State<AccountCard> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.subscription != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Subscription? get _sub => widget.subscription;
  bool get _active => _sub?.isActive ?? false;

  @override
  Widget build(BuildContext context) {
    final accent = _active ? MX.gold : MX.orange;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accent.withAlpha(200), MX.orange.withAlpha(60), accent.withAlpha(120)],
        ),
        boxShadow: [BoxShadow(color: accent.withAlpha(40), blurRadius: 18, offset: const Offset(0, 6))],
      ),
      padding: const EdgeInsets.all(1.5), // gradient border
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16.5),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1E1B17), MX.surface],
          ),
        ),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _profileRow(),
          const SizedBox(height: 12),
          _deviceIdRow(),
          const SizedBox(height: 14),
          if (_active) ..._activeSection() else _noPlanSection(),
        ]),
      ),
    );
  }

  // ---------- Who ----------

  Widget _profileRow() {
    final u = widget.user;
    final name = (u?.name ?? '').trim();
    final phone = (u?.phone ?? '').trim();
    final initial = name.isNotEmpty ? name.characters.first.toUpperCase() : null;
    return Row(children: [
      Container(
        width: 50,
        height: 50,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(colors: [MX.orange, MX.orangeDeep]),
        ),
        alignment: Alignment.center,
        child: initial != null
            ? Text(initial, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700))
            : const Icon(Icons.person_rounded, size: 28),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          InkWell(
            onTap: widget.onEditName,
            borderRadius: BorderRadius.circular(6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: Text(
                  name.isNotEmpty ? name : 'Weka jina lako',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: name.isNotEmpty ? Colors.white : MX.textDim,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.edit_rounded, size: 14, color: MX.textDim),
            ]),
          ),
          const SizedBox(height: 3),
          InkWell(
            onTap: widget.onEditPhone,
            borderRadius: BorderRadius.circular(6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.phone_iphone_rounded, size: 14, color: MX.textDim),
              const SizedBox(width: 4),
              Text(
                phone.isNotEmpty ? _prettyPhone(u!.localPhone) : 'Weka namba ya simu',
                style: TextStyle(fontSize: 13, color: phone.isNotEmpty ? const Color(0xFFDADAE0) : MX.textDim),
              ),
            ]),
          ),
        ]),
      ),
      _statusChip(),
    ]);
  }

  /// 0754123456 -> 0754 123 456
  static String _prettyPhone(String p) =>
      p.length == 10 ? '${p.substring(0, 4)} ${p.substring(4, 7)} ${p.substring(7)}' : p;

  Widget _statusChip() {
    final (label, color) = _active
        ? ('HAI', const Color(0xFF2ECC71))
        : (_sub != null ? ('IMEISHA', MX.live) : ('HAKUNA', MX.textDim));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withAlpha(30),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withAlpha(140)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color, letterSpacing: 0.6)),
      ]),
    );
  }

  // ---------- Device ID ----------

  Widget _deviceIdRow() {
    final id = shortDeviceId(widget.deviceId);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: const Color(0x14FFFFFF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MX.border),
      ),
      child: Row(children: [
        const Icon(Icons.fingerprint_rounded, size: 20, color: MX.orange),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Device ID', style: TextStyle(fontSize: 10.5, color: MX.textDim, fontWeight: FontWeight.w500)),
            Text(
              id.isEmpty ? '—' : id,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, fontFamily: 'monospace', letterSpacing: 1.2),
            ),
          ]),
        ),
        TextButton.icon(
          onPressed: id.isEmpty
              ? null
              : () {
                  Clipboard.setData(ClipboardData(text: id));
                  HapticFeedback.selectionClick();
                  showSnack(context, 'Device ID imenakiliwa: $id');
                },
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: const Text('Nakili', style: TextStyle(fontWeight: FontWeight.w600)),
          style: TextButton.styleFrom(
            foregroundColor: MX.orange,
            backgroundColor: MX.orange.withAlpha(28),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            minimumSize: Size.zero,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ]),
    );
  }

  // ---------- Subscription ----------

  List<Widget> _activeSection() {
    final sub = _sub!;
    final now = DateTime.now();
    var left = sub.expiresAt.difference(now);
    if (left.isNegative) left = Duration.zero;
    final total = sub.expiresAt.difference(sub.startsAt);
    final usedFrac = total.inSeconds <= 0 ? 1.0 : (1 - left.inSeconds / total.inSeconds).clamp(0.0, 1.0);
    final low = left < const Duration(days: 2);
    final barColor = low ? MX.live : MX.gold;
    return [
      Row(children: [
        const Icon(Icons.workspace_premium_rounded, color: MX.gold, size: 22),
        const SizedBox(width: 6),
        Expanded(
          child: Text(sub.planName,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: MX.gold)),
        ),
        Text('Tsh ${Fmt.money(sub.price)}', style: const TextStyle(fontSize: 12, color: MX.textDim)),
      ]),
      const SizedBox(height: 10),
      Text(low ? 'Muda unakaribia kuisha!' : 'Muda uliobaki', style: TextStyle(fontSize: 12, color: low ? MX.live : MX.textDim, fontWeight: FontWeight.w500)),
      const SizedBox(height: 6),
      Row(children: [
        _timeBox(left.inDays, 'Siku', highlight: low),
        _timeBox(left.inHours % 24, 'Saa', highlight: low),
        _timeBox(left.inMinutes % 60, 'Dakika', highlight: low),
        _timeBox(left.inSeconds % 60, 'Sekunde', highlight: low, last: true),
      ]),
      const SizedBox(height: 12),
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(
          value: 1 - usedFrac,
          minHeight: 6,
          backgroundColor: const Color(0x22FFFFFF),
          valueColor: AlwaysStoppedAnimation(barColor),
        ),
      ),
      const SizedBox(height: 6),
      Row(children: [
        Text('Kilianza ${Fmt.date(sub.startsAt)}', style: const TextStyle(fontSize: 11, color: MX.textDim)),
        const Spacer(),
        Text('Kinaisha ${Fmt.date(sub.expiresAt)}', style: const TextStyle(fontSize: 11, color: MX.textDim)),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          flex: 3,
          child: ElevatedButton.icon(
            onPressed: widget.onPay,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            label: const Text('Ongeza Muda', style: TextStyle(fontWeight: FontWeight.w700)),
            style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: OutlinedButton.icon(
            onPressed: widget.onDetails,
            icon: const Icon(Icons.receipt_long_rounded, size: 17),
            label: const Text('Maelezo'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: MX.border),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
      ]),
    ];
  }

  Widget _timeBox(int value, String label, {bool highlight = false, bool last = false}) => Expanded(
        child: Container(
          margin: EdgeInsets.only(right: last ? 0 : 8),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0x0FFFFFFF),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: highlight ? MX.live.withAlpha(120) : MX.border),
          ),
          child: Column(children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              transitionBuilder: (c, a) => FadeTransition(opacity: a, child: c),
              child: Text(
                label == 'Siku' ? '$value' : Fmt.two(value),
                key: ValueKey(value),
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: highlight ? MX.live : Colors.white,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(fontSize: 10.5, color: MX.textDim)),
          ]),
        ),
      );

  Widget _noPlanSection() {
    final expired = _sub != null;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: MX.orange.withAlpha(18),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: MX.orange.withAlpha(70)),
      ),
      child: Row(children: [
        Icon(expired ? Icons.timer_off_rounded : Icons.lock_clock_rounded, color: MX.orange, size: 30),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(expired ? 'Kifurushi kimeisha' : 'Hakuna kifurushi',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: MX.gold)),
            const SizedBox(height: 2),
            Text(
              expired ? 'Kiliisha ${Fmt.date(_sub!.expiresAt)}. Lipia uendelee kutazama.' : 'Lipia upate vituo vyote',
              style: const TextStyle(fontSize: 12, color: MX.textDim),
            ),
          ]),
        ),
        const SizedBox(width: 8),
        ElevatedButton.icon(
          onPressed: widget.onPay,
          icon: const Icon(Icons.bolt_rounded, size: 17),
          label: const Text('Lipia Sasa', style: TextStyle(fontWeight: FontWeight.w700)),
          style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11), minimumSize: Size.zero),
        ),
      ]),
    );
  }
}

/// The ID shown to users (and searchable in the admin): first 12 characters of the device ID,
/// upper case, in groups of four, e.g. 3F9A-0C21-B7E4.
String shortDeviceId(String deviceId) {
  final clean = deviceId.replaceAll(RegExp(r'[^0-9a-zA-Z]'), '').toUpperCase();
  if (clean.isEmpty) return '';
  final s = clean.length > 12 ? clean.substring(0, 12) : clean;
  return [for (var i = 0; i < s.length; i += 4) s.substring(i, i + 4 > s.length ? s.length : i + 4)].join('-');
}
