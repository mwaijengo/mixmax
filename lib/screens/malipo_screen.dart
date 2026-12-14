import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';

class MalipoScreen extends StatefulWidget {
  const MalipoScreen({super.key});
  @override
  State<MalipoScreen> createState() => _MalipoScreenState();
}

class _MalipoScreenState extends State<MalipoScreen> {
  static const networks = ['mpesa', 'airtel', 'tigo', 'halopesa'];

  String? _planId;
  String? _network;
  final _name = TextEditingController();
  final _phone = TextEditingController();
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>();
    _name.text = s.user?.name ?? '';
    _phone.text = s.user?.localPhone ?? '';
    _network = _guessNetwork(_phone.text);
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  /// Suggests the network from the TZ number prefix (user can still change it).
  String? _guessNetwork(String phone) {
    final p = phone.replaceAll(RegExp(r'\D'), '');
    final local = p.startsWith('255') ? '0${p.substring(3)}' : p;
    if (local.length < 3) return _network;
    final pre = local.substring(0, 3);
    if (['074', '075', '076', '079'].contains(pre)) return 'mpesa';
    if (['068', '069', '078'].contains(pre)) return 'airtel';
    if (['065', '067', '071', '077'].contains(pre)) return 'tigo';
    if (['062', '061'].contains(pre)) return 'halopesa';
    return _network;
  }

  String? _validate() {
    if (_planId == null) return 'Chagua kifurushi';
    if (_network == null) return 'Chagua mtandao wa malipo';
    if (_name.text.trim().length < 2) return 'Andika jina lako';
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    final ok = RegExp(r'^(0[67]\d{8}|255[67]\d{8}|[67]\d{8})$').hasMatch(digits);
    if (!ok) return 'Namba ya simu si sahihi (mfano 0754123456)';
    return null;
  }

  Future<void> _pay() async {
    FocusScope.of(context).unfocus();
    final err = _validate();
    if (err != null) return showSnack(context, err);
    final s = context.read<AppState>();
    setState(() => _submitting = true);
    try {
      final payment = await s.startPayment(planId: _planId!, network: _network!, phone: _phone.text, name: _name.text.trim());
      if (!mounted) return;
      final result = await showDialog<Payment>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _PaymentWaitDialog(initial: payment),
      );
      if (!mounted || result == null) return;
      if (result.isSuccess) {
        await s.loadMe();
        if (!mounted) return;
        await _showResult(true, 'Hongera! Kifurushi chako kimewashwa.\nInaisha: ${s.subscription == null ? '-' : Fmt.date(s.subscription!.expiresAt)}');
        s.goToTab(0);
      } else if (!result.isPending) {
        await _showResult(false, result.message ?? 'Malipo hayajakamilika. Jaribu tena.');
      } else {
        showSnack(context, 'Bado tunasubiri uthibitisho. Kifurushi kitawashwa malipo yakikamilika.');
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _showResult(bool ok, String msg) => showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: MX.surface,
          icon: Icon(ok ? Icons.check_circle_rounded : Icons.cancel_rounded, color: ok ? Colors.green : MX.live, size: 64),
          title: Text(ok ? 'Malipo Yamekamilika' : 'Malipo Yameshindikana'),
          content: Text(msg, textAlign: TextAlign.center),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Sawa', style: TextStyle(color: MX.orange)))],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    // A plan pre-selected from elsewhere (e.g. paywall) wins; otherwise default to the popular plan.
    if (s.pendingPlanId != null) {
      _planId = s.pendingPlanId;
      s.pendingPlanId = null;
    }
    _planId ??= s.plans.where((p) => p.isPopular).map((p) => p.id).firstOrNull ?? s.plans.firstOrNull?.id;
    if (_name.text.isEmpty && (s.user?.name ?? '').isNotEmpty) _name.text = s.user!.name!;
    if (_phone.text.isEmpty && (s.user?.phone ?? '').isNotEmpty) _phone.text = s.user!.localPhone;
    return SafeArea(
      bottom: false,
      child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        _hero(s),
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GridView.count(
            crossAxisCount: 2,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: 1.3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [for (final p in s.plans) _planCard(p)],
          ),
        ),
        _sectionTitle('Mitandao Inayokubaliwa'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            for (var i = 0; i < networks.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: NetworkTile(id: networks[i], selected: _network == networks[i], onTap: () => setState(() => _network = networks[i]))),
            ],
          ]),
        ),
        _sectionTitle('Taarifa za Malipo'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(children: [
            _field(_name, Icons.person_outline, 'Jina la Mtumiaji', 'Andika jina lako', TextInputType.name),
            const SizedBox(height: 12),
            _field(_phone, Icons.phone_outlined, 'Namba ya Malipo', 'Andika namba yenye fedha', TextInputType.phone,
                onChanged: (v) => setState(() => _network = _guessNetwork(v))),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 62,
              child: ElevatedButton.icon(
                onPressed: _submitting ? null : _pay,
                icon: _submitting
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                    : const Icon(Icons.payment_rounded, size: 30),
                label: Text(_submitting ? 'Inatuma...' : 'Lipa Sasa', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w500)),
              ),
            ),
            const SizedBox(height: 12),
            const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.lock, color: MX.gold, size: 18),
              SizedBox(width: 6),
              Text('Malipo yako ni salama na ya uhakika', style: TextStyle(color: MX.textDim, fontSize: 15)),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _hero(AppState s) {
    return SizedBox(
      height: 250,
      child: Stack(children: [
        // Soft orange glow behind the icons.
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.85, -0.85),
                radius: 0.95,
                colors: [MX.orange.withAlpha(80), MX.orange.withAlpha(0)],
              ),
            ),
          ),
        ),
        Positioned(
          right: 16,
          top: 16,
          child: SizedBox(
            width: 140,
            height: 104,
            child: Stack(children: [
              Positioned(left: 0, top: 42, child: _iconTile(Icons.sports_soccer, 52, const [Color(0xFF3A3A40), Color(0xFF1E1E22)], MX.orange)),
              Positioned(left: 36, top: 0, child: _iconTile(Icons.live_tv_rounded, 68, const [Color(0xFFFF9A2E), MX.orangeDeep], MX.orange)),
              Positioned(right: 0, top: 46, child: _iconTile(Icons.local_movies_rounded, 52, const [Color(0xFFFF5A4D), Color(0xFFC62828)], const Color(0xFFFF3B30))),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const MixMaxLogo(size: 40),
            const Text('Burudani Isiyoisha', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
            const SizedBox(height: 26),
            const Text('Chagua Kifurushi', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w500, height: 1.1)),
            const Text('Uanze Kutazama', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w500, color: MX.orange, height: 1.1)),
            const SizedBox(height: 6),
            Text(
              s.isSubscribed ? 'Kifurushi chako kinaisha ${Fmt.date(s.subscription!.expiresAt)}' : 'Live TV, Mpira, Movies na zaidi...',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w400),
            ),
          ]),
        ),
      ]),
    );
  }

  /// Rounded gradient tile with a coloured glow shadow and a softly shadowed icon.
  Widget _iconTile(IconData icon, double size, List<Color> gradient, Color glow) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.3),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: gradient),
        border: Border.all(color: Colors.white.withAlpha(35)),
        boxShadow: [
          BoxShadow(color: glow.withAlpha(130), blurRadius: 20, spreadRadius: 1, offset: const Offset(0, 8)),
          BoxShadow(color: Colors.black.withAlpha(120), blurRadius: 6, offset: const Offset(0, 3)),
        ],
      ),
      child: Icon(
        icon,
        size: size * 0.55,
        color: Colors.white,
        shadows: [Shadow(color: Colors.black.withAlpha(110), blurRadius: 8, offset: const Offset(0, 3))],
      ),
    );
  }

  Widget _planCard(Plan p) {
    final sel = _planId == p.id;
    return GestureDetector(
      onTap: () => setState(() => _planId = p.id),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          color: sel ? const Color(0xFF2A1606) : MX.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: sel ? MX.orange : MX.border, width: sel ? 3 : 1),
          boxShadow: sel ? [BoxShadow(color: MX.orange.withAlpha(90), blurRadius: 16)] : null,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Row(children: [
                const Icon(Icons.calendar_month_rounded, color: MX.orange, size: 34),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w500, height: 1.1)),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: RichText(
                        text: TextSpan(children: [
                          const TextSpan(text: 'Tsh ', style: TextStyle(color: MX.orange, fontSize: 18, fontWeight: FontWeight.w500)),
                          TextSpan(text: Fmt.money(p.price), style: const TextStyle(color: MX.orange, fontSize: 26, fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                  ]),
                ),
              ]),
              SizedBox(
                width: double.infinity,
                height: 40,
                child: sel
                    ? ElevatedButton(
                        onPressed: () => setState(() => _planId = p.id),
                        style: ElevatedButton.styleFrom(padding: EdgeInsets.zero, shape: const StadiumBorder()),
                        child: const Text('Imechaguliwa', style: TextStyle(fontSize: 15)),
                      )
                    : OutlinedButton(
                        onPressed: () => setState(() => _planId = p.id),
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          side: const BorderSide(color: MX.orange, width: 1.5),
                          shape: const StadiumBorder(),
                          foregroundColor: Colors.white,
                        ),
                        child: const Text('Chagua Kifurushi', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                      ),
              ),
            ]),
          ),
          if (p.isPopular)
            Positioned(
              top: 14,
              right: -30,
              child: Transform.rotate(
                angle: 0.785,
                child: Container(
                  width: 120,
                  color: MX.gold,
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  alignment: Alignment.center,
                  child: const Text('Popular', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w500, fontSize: 12)),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _sectionTitle(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
        child: Row(children: [
          Container(width: 4, height: 30, color: MX.orange),
          const SizedBox(width: 10),
          Text(t, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w500)),
        ]),
      );

  Widget _field(TextEditingController c, IconData icon, String label, String hint, TextInputType type, {ValueChanged<String>? onChanged}) {
    return TextField(
      controller: c,
      keyboardType: type,
      onChanged: onChanged,
      inputFormatters: type == TextInputType.phone ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')), LengthLimitingTextInputFormatter(16)] : null,
      style: const TextStyle(fontSize: 17),
      decoration: InputDecoration(
        prefixIcon: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Icon(icon, color: MX.orange, size: 30)),
        labelText: label,
        hintText: hint,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        labelStyle: const TextStyle(fontSize: 18, color: Colors.white),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: const BorderSide(color: MX.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: const BorderSide(color: MX.orange, width: 1.5)),
      ),
    );
  }
}

/// Shown while the customer approves the USSD push on their phone. Polls the backend.
class _PaymentWaitDialog extends StatefulWidget {
  const _PaymentWaitDialog({required this.initial});
  final Payment initial;
  @override
  State<_PaymentWaitDialog> createState() => _PaymentWaitDialogState();
}

class _PaymentWaitDialogState extends State<_PaymentWaitDialog> {
  late Payment _p = widget.initial;
  Timer? _poll;
  int _elapsed = 0;
  static const _timeout = 180;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _check());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    _elapsed += 3;
    try {
      final p = await context.read<AppState>().paymentStatus(_p.reference);
      if (!mounted) return;
      setState(() => _p = p);
      if (!p.isPending) {
        _poll?.cancel();
        Navigator.of(context).pop(p);
        return;
      }
    } catch (_) {/* transient network error: keep polling */}
    if (_elapsed >= _timeout && mounted) {
      _poll?.cancel();
      Navigator.of(context).pop(_p);
    }
  }

  @override
  Widget build(BuildContext context) {
    final net = NetworkTile.names[_p.network] ?? _p.network;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: MX.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          const SizedBox(width: 64, height: 64, child: CircularProgressIndicator(color: MX.orange, strokeWidth: 5)),
          const SizedBox(height: 20),
          const Text('Thibitisha Malipo', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w500)),
          const SizedBox(height: 10),
          Text(
            'Tumetuma ombi la Tsh ${Fmt.money(_p.amount)} kwenda $net (${_p.phone}).\n\nWeka PIN yako kwenye simu kukamilisha malipo.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: MX.textDim, fontSize: 15, height: 1.35),
          ),
          const SizedBox(height: 12),
          Text('Kumbukumbu: ${_p.reference}', style: const TextStyle(fontSize: 12, color: MX.textDim)),
        ]),
        actions: [
          TextButton(
            onPressed: () {
              _poll?.cancel();
              Navigator.of(context).pop(_p);
            },
            child: const Text('Funga', style: TextStyle(color: MX.textDim)),
          ),
        ],
      ),
    );
  }
}
