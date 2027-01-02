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
import '../widgets/spotlight_tour.dart';

class MalipoScreen extends StatefulWidget {
  const MalipoScreen({super.key});
  @override
  State<MalipoScreen> createState() => _MalipoScreenState();
}

class _MalipoScreenState extends State<MalipoScreen> {
  String? _planId;
  String? _network;
  bool _manualNetworkPick = false;
  final _name = TextEditingController();
  final _phone = TextEditingController();
  bool _submitting = false;

  // Targets for the first-time payment guide.
  final _kPlans = GlobalKey();
  final _kNetworks = GlobalKey();
  final _kName = GlobalKey();
  final _kPhone = GlobalKey();
  final _kPay = GlobalKey();
  bool _guideRunning = false;
  late final AppState _app = context.read<AppState>();

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>();
    _app.payGuideRequest.addListener(_onGuideRequest);
    _name.text = s.user?.name ?? '';
    _phone.text = s.user?.localPhone ?? '';
    _network = _guessNetwork(_phone.text);
    // Payment settings can change on the server at any time (networks, prefixes, messages, on/off).
    s.refreshConfig().then((_) {
      if (!mounted) return;
      final ps = context.read<AppState>().config.payments;
      final guessed = ps.networkFor(_phone.text);
      final currentValid = _network != null && ps.networks.any((n) => n.id == _network);
      final next = (!currentValid || !_manualNetworkPick) ? (guessed ?? (currentValid ? _network : null)) : _network;
      if (next != _network) setState(() => _network = next);
    });
  }

  PaymentSettings get _ps => context.read<AppState>().config.payments;

  void _onGuideRequest() {
    // Wait for the tab switch and layout, then run it.
    Future.delayed(const Duration(milliseconds: 450), () {
      if (mounted) runGuide();
    });
  }

  /// Step-by-step payment guide (first locked channel for new users, or "Jinsi ya Kulipia").
  Future<void> runGuide() async {
    if (_guideRunning) return;
    final s = context.read<AppState>();
    final ps = s.config.payments;
    _guideRunning = true;
    final nets = ps.networks.map((n) => n.name).toList();
    final netText = nets.isEmpty ? 'mtandao wako' : (nets.length == 1 ? nets.first : '${nets.take(nets.length - 1).join(', ')} au ${nets.last}');
    await showSpotlightTour(context, [
      const TourStep(
        icon: Icons.waving_hand_rounded,
        title: 'Karibu MixMax!',
        text: 'Kituo ulichochagua ni cha Premium. Nitakuonyesha jinsi ya kufungua vituo vyote kwa hatua 5 rahisi. Inachukua chini ya dakika moja.',
      ),
      TourStep(
        target: _kPlans,
        icon: Icons.workspace_premium_rounded,
        title: 'Chagua kifurushi',
        text: 'Gusa kifurushi unachotaka: wiki, mwezi au zaidi. Kifurushi kikubwa kinakupa muda zaidi kwa bei nafuu.',
      ),
      TourStep(
        target: _kNetworks,
        icon: Icons.account_balance_wallet_rounded,
        title: 'Chagua mtandao wa malipo',
        text: 'Chagua mtandao utakaolipia: $netText.',
      ),
      TourStep(
        target: _kName,
        icon: Icons.person_rounded,
        title: 'Andika jina lako',
        text: 'Weka jina lako ili tukutambue kwa urahisi ukihitaji msaada.',
      ),
      TourStep(
        target: _kPhone,
        icon: Icons.phone_iphone_rounded,
        title: 'Namba ya simu yenye pesa',
        text: 'Andika namba itakayolipa, mfano 0754 123 456. Mtandao utachaguliwa wenyewe kulingana na namba.',
      ),
      TourStep(
        target: _kPay,
        icon: Icons.payment_rounded,
        title: 'Bonyeza Lipa Sasa',
        text: 'Utapokea ujumbe wa malipo kwenye simu yako. Weka PIN yako kuthibitisha, kisha subiri sekunde chache.',
      ),
      const TourStep(
        icon: Icons.celebration_rounded,
        title: 'Ndiyo hivyo!',
        text: 'Malipo yakikamilika, vituo vyote vinafunguka papo hapo. Furahia mpira live, tamthilia na burudani bila kikomo!',
      ),
    ]);
    _guideRunning = false;
    await s.markPayGuideDone(); // shown once, whether finished or skipped
  }

  @override
  void dispose() {
    _app.payGuideRequest.removeListener(_onGuideRequest);
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  /// Suggests the network from the number prefix, using the prefixes set in the admin.
  String? _guessNetwork(String phone) => _ps.networkFor(phone) ?? _network;

  String? _validate() {
    if (_planId == null) return 'Chagua kifurushi';
    if (_network == null || !_ps.networks.any((n) => n.id == _network)) return 'Chagua mtandao wa malipo';
    if (_name.text.trim().length < 2) return 'Andika jina lako';
    if (!_ps.isValidPhone(_phone.text)) return 'Namba ya simu si sahihi (mfano 0754123456)';
    return null;
  }

  Future<void> _pay() async {
    FocusScope.of(context).unfocus();
    final s = context.read<AppState>();
    setState(() => _submitting = true);
    await s.refreshConfig();
    if (!mounted) return;
    final ps = _ps;
    if (!ps.enabled) {
      setState(() => _submitting = false);
      return showSnack(context, ps.disabledMessage);
    }
    // Re-match network against latest server prefixes if current selection is missing or no longer enabled.
    final guessed = ps.networkFor(_phone.text);
    final currentValid = _network != null && ps.networks.any((n) => n.id == _network);
    if (!currentValid || (!_manualNetworkPick && guessed != null)) {
      _network = guessed ?? (currentValid ? _network : null);
    }
    final err = _validate();
    if (err != null) {
      setState(() => _submitting = false);
      return showSnack(context, err);
    }
    final normalizedPhone = ps.normalizeLocalPhone(_phone.text);
    try {
      final payment = await s.startPayment(planId: _planId!, network: _network!, phone: normalizedPhone, name: _name.text.trim());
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
        await _showResult(true, '${_ps.successMessage}\nInaisha: ${s.subscription == null ? '-' : Fmt.date(s.subscription!.expiresAt)}');
        s.goToTab(0);
      } else if (!result.isPending) {
        await _showResult(false, result.message ?? 'Malipo hayajakamilika. Jaribu tena.');
      } else {
        showSnack(context, _ps.pendingMessage);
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
          icon: Icon(ok ? Icons.check_circle_rounded : Icons.cancel_rounded, color: ok ? Colors.green : MX.live, size: 46),
          title: Text(ok ? 'Malipo Yamekamilika' : 'Malipo Yameshindikana', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          content: Text(msg, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.5, color: MX.textDim)),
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
    final ps = s.config.payments;
    final networks = ps.networks;
    if (_network != null && !networks.any((n) => n.id == _network)) {
      _network = ps.networkFor(_phone.text);
    } else if (_network == null && _phone.text.isNotEmpty) {
      _network = ps.networkFor(_phone.text);
    }
    return SafeArea(
      bottom: false,
      child: ListView(padding: const EdgeInsets.only(bottom: 20), children: [
        _hero(s),
        if (!ps.enabled || ps.notice.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: MX.orange.withAlpha(30), borderRadius: BorderRadius.circular(12), border: Border.all(color: MX.orange.withAlpha(90))),
              child: Row(children: [
                const Icon(Icons.info_outline_rounded, color: MX.orange, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text(!ps.enabled ? ps.disabledMessage : ps.notice.trim(), style: const TextStyle(fontSize: 13))),
              ]),
            ),
          ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: GridView.count(
            key: _kPlans,
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.42,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [for (final p in s.plans) _planCard(p)],
          ),
        ),
        _sectionTitle('Mitandao Inayokubaliwa'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: KeyedSubtree(
            key: _kNetworks,
            child: NetworkSelector(
              networks: networks,
              selectedId: _network,
              onSelect: (id) => setState(() {
                _network = id;
                _manualNetworkPick = true;
              }),
            ),
          ),
        ),
        _sectionTitle('Taarifa za Malipo'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(children: [
            KeyedSubtree(key: _kName, child: _field(_name, Icons.person_outline, 'Jina la Mtumiaji', 'Andika jina lako', TextInputType.name)),
            const SizedBox(height: 10),
            KeyedSubtree(
              key: _kPhone,
              child: _field(_phone, Icons.phone_outlined, 'Namba ya Malipo', 'Andika namba yenye fedha', TextInputType.phone,
                  onChanged: (v) {
                    final guessed = _ps.networkFor(v);
                    setState(() {
                      if (guessed != null) {
                        _network = guessed;
                        _manualNetworkPick = false;
                      }
                    });
                  }),
            ),
            const SizedBox(height: 14),
            SizedBox(
              key: _kPay,
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: _submitting || !ps.enabled ? null : _pay,
                icon: _submitting
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                    : const Icon(Icons.payment_rounded, size: 20),
                label: Text(_submitting ? 'Inatuma...' : 'Lipa Sasa', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
              ),
            ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: runGuide,
              style: TextButton.styleFrom(foregroundColor: MX.orange),
              icon: const Icon(Icons.help_outline_rounded, size: 18),
              label: const Text('Jinsi ya Kulipia (hatua kwa hatua)', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.lock, color: MX.gold, size: 14),
              const SizedBox(width: 5),
              Flexible(child: Text(ps.secureNote, style: const TextStyle(color: MX.textDim, fontSize: 12))),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _hero(AppState s) {
    return SizedBox(
      height: 172,
      child: Stack(children: [
        // Soft orange glow behind the icons.
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.85, -0.85),
                radius: 0.95,
                colors: [MX.orange.withAlpha(70), MX.orange.withAlpha(0)],
              ),
            ),
          ),
        ),
        Positioned(
          right: 14,
          top: 14,
          child: SizedBox(
            width: 104,
            height: 78,
            child: Stack(children: [
              Positioned(left: 0, top: 32, child: _iconTile(Icons.sports_soccer, 38, const [Color(0xFF3A3A40), Color(0xFF1E1E22)], MX.orange)),
              Positioned(left: 26, top: 0, child: _iconTile(Icons.live_tv_rounded, 50, const [Color(0xFFFF9A2E), MX.orangeDeep], MX.orange)),
              Positioned(right: 0, top: 34, child: _iconTile(Icons.local_movies_rounded, 38, const [Color(0xFFFF5A4D), Color(0xFFC62828)], const Color(0xFFFF3B30))),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const MixMaxLogo(size: 26),
            const SizedBox(height: 2),
            const Text('Burudani Isiyoisha', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: MX.textDim)),
            const SizedBox(height: 18),
            const Text('Chagua Kifurushi', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600, height: 1.15)),
            const Text('Uanze Kutazama', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600, color: MX.orange, height: 1.15)),
            const SizedBox(height: 4),
            Text(
              s.isSubscribed ? 'Kifurushi chako kinaisha ${Fmt.date(s.subscription!.expiresAt)}' : 'Live TV, Mpira, Movies na zaidi...',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w400, color: MX.textDim),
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
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: sel ? MX.orange : MX.border, width: sel ? 2 : 1),
          boxShadow: sel ? [BoxShadow(color: MX.orange.withAlpha(70), blurRadius: 12)] : null,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Row(children: [
                const Icon(Icons.calendar_month_rounded, color: MX.orange, size: 22),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, height: 1.1)),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: RichText(
                        text: TextSpan(children: [
                          const TextSpan(text: 'Tsh ', style: TextStyle(color: MX.orange, fontSize: 12, fontWeight: FontWeight.w500)),
                          TextSpan(text: Fmt.money(p.price), style: const TextStyle(color: MX.orange, fontSize: 17, fontWeight: FontWeight.w700)),
                        ]),
                      ),
                    ),
                  ]),
                ),
              ]),
              SizedBox(
                width: double.infinity,
                height: 32,
                child: sel
                    ? ElevatedButton(
                        onPressed: () => setState(() => _planId = p.id),
                        style: ElevatedButton.styleFrom(padding: EdgeInsets.zero, shape: const StadiumBorder()),
                        child: const Text('Imechaguliwa', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      )
                    : OutlinedButton(
                        onPressed: () => setState(() => _planId = p.id),
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          side: const BorderSide(color: MX.orange, width: 1.2),
                          shape: const StadiumBorder(),
                          foregroundColor: Colors.white,
                        ),
                        child: const Text('Chagua Kifurushi', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                      ),
              ),
            ]),
          ),
          if (p.isPopular)
            Positioned(
              top: 10,
              right: -28,
              child: Transform.rotate(
                angle: 0.785,
                child: Container(
                  width: 96,
                  color: MX.gold,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  alignment: Alignment.center,
                  child: const Text('Popular', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w600, fontSize: 9.5)),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _sectionTitle(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 8),
        child: Row(children: [
          Container(width: 3, height: 16, decoration: BoxDecoration(color: MX.orange, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 8),
          Text(t, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _field(TextEditingController c, IconData icon, String label, String hint, TextInputType type, {ValueChanged<String>? onChanged}) {
    return TextField(
      controller: c,
      keyboardType: type,
      onChanged: onChanged,
      inputFormatters: type == TextInputType.phone ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')), LengthLimitingTextInputFormatter(16)] : null,
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(
        prefixIcon: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Icon(icon, color: MX.orange, size: 20)),
        labelText: label,
        hintText: hint,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        labelStyle: const TextStyle(fontSize: 13.5, color: MX.textDim),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: MX.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: MX.orange, width: 1.5)),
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
  late final PaymentSettings _ps = context.read<AppState>().config.payments;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(Duration(seconds: _ps.pollSeconds), (_) => _check());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  bool _closed = false;

  /// Closes once: a status check still in flight when the user taps Funga (or Back) must not
  /// close a second time, which would also close the payment screen behind the dialog.
  void _close(Payment p) {
    if (_closed || !mounted) return;
    _closed = true;
    _poll?.cancel();
    Navigator.of(context).pop(p);
  }

  Future<void> _check() async {
    if (_closed) return;
    _elapsed += _ps.pollSeconds;
    try {
      final p = await context.read<AppState>().paymentStatus(_p.reference);
      if (!mounted || _closed) return;
      setState(() => _p = p);
      if (!p.isPending) {
        _close(p);
        return;
      }
    } catch (_) {/* transient network error: keep polling */}
    if (_elapsed >= _ps.waitSeconds) _close(_p);
  }

  @override
  Widget build(BuildContext context) {
    final net = _ps.nameOf(_p.network);
    return PopScope(
      canPop: false,
      // Android Back = Funga (payment keeps going; the app tells the user it's still pending).
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close(_p);
      },
      child: AlertDialog(
        backgroundColor: MX.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 6),
          const SizedBox(width: 46, height: 46, child: CircularProgressIndicator(color: MX.orange, strokeWidth: 4)),
          const SizedBox(height: 14),
          const Text('Thibitisha Malipo', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text(
            _ps.waitMessage.replaceAll('{amount}', Fmt.money(_p.amount)).replaceAll('{network}', net).replaceAll('{phone}', _p.phone),
            textAlign: TextAlign.center,
            style: const TextStyle(color: MX.textDim, fontSize: 13, height: 1.35),
          ),
          const SizedBox(height: 10),
          Text('Kumbukumbu: ${_p.reference}', style: const TextStyle(fontSize: 11, color: MX.textDim)),
        ]),
        actions: [
          TextButton(
            onPressed: () => _close(_p),
            child: const Text('Funga', style: TextStyle(color: MX.textDim)),
          ),
        ],
      ),
    );
  }
}
