import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'common.dart';

/// Opens the animated Offer popup modal. Returns `true` if the user claimed the offer.
Future<bool> showOfferPopup(BuildContext context, Offer offer) async {
  final res = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Ofa Maalum',
    barrierColor: Colors.black.withAlpha(200),
    transitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (ctx, _, _) => OfferPopupDialog(initialOffer: offer),
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack, reverseCurve: Curves.easeIn);
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.88, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
  return res == true;
}

enum _PopupStage { preview, paymentForm, paymentWaiting, claimed }

class OfferPopupDialog extends StatefulWidget {
  const OfferPopupDialog({super.key, required this.initialOffer});
  final Offer initialOffer;

  @override
  State<OfferPopupDialog> createState() => _OfferPopupDialogState();
}

class _OfferPopupDialogState extends State<OfferPopupDialog> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat(reverse: true);

  Timer? _tickTimer;
  Timer? _syncTimer;
  Timer? _payPollTimer;

  _PopupStage _stage = _PopupStage.preview;
  bool _submitting = false;
  String? _errorMsg;

  // Paid offer fields
  String? _network;
  bool _manualNetworkPick = false;
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  Payment? _pendingPayment;
  int _payElapsed = 0;

  // Claimed success details
  String _successMsg = '';
  DateTime? _newExpiresAt;

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>();
    _nameCtrl.text = s.user?.name ?? '';
    _phoneCtrl.text = s.user?.localPhone ?? '';
    _network = s.config.payments.networkFor(_phoneCtrl.text) ?? s.config.payments.networks.firstOrNull?.id;
    // Fetch latest payment networks/prefixes immediately so admin updates apply right away.
    s.refreshConfig().then((_) {
      if (!mounted) return;
      final ps = context.read<AppState>().config.payments;
      final guessed = ps.networkFor(_phoneCtrl.text);
      final currentValid = _network != null && ps.networks.any((n) => n.id == _network);
      final next = (!currentValid || !_manualNetworkPick)
          ? (guessed ?? (currentValid ? _network : ps.networks.firstOrNull?.id))
          : _network;
      if (next != _network) setState(() => _network = next);
    });

    // 1-second live countdown tick
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    // Refresh live remaining count from server every 15 seconds while open
    _syncTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && _stage != _PopupStage.claimed) {
        context.read<AppState>().loadOffers();
      }
    });
  }

  @override
  void dispose() {
    _pulse.dispose();
    _tickTimer?.cancel();
    _syncTimer?.cancel();
    _payPollTimer?.cancel();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Offer _liveOffer(AppState s) {
    for (final o in s.activeOffers) {
      if (o.id == widget.initialOffer.id) return o;
    }
    return widget.initialOffer;
  }

  void _dismissToBadge() {
    if (_stage == _PopupStage.paymentWaiting) {
      _payPollTimer?.cancel();
    }
    if (_stage != _PopupStage.claimed) {
      context.read<AppState>().dismissOfferPopup(widget.initialOffer.id);
    }
    Navigator.of(context).pop(_stage == _PopupStage.claimed);
  }

  Future<void> _claimFree(Offer offer) async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _errorMsg = null;
    });
    try {
      final s = context.read<AppState>();
      final result = await s.claimFreeOffer(offer.id);
      if (!mounted) return;
      setState(() {
        _stage = _PopupStage.claimed;
        _successMsg = result.message;
        _newExpiresAt = result.subscription?.expiresAt ?? s.subscription?.expiresAt;
        _submitting = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = e.message;
        _submitting = false;
      });
      if (e.code == 'already_claimed' || e.code == 'offer_sold_out' || e.code == 'offer_expired') {
        context.read<AppState>().loadOffers();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'Imeshindwa kuchukua ofa. Jaribu tena.';
        _submitting = false;
      });
    }
  }

  Future<void> _submitPaidOffer(Offer offer) async {
    FocusScope.of(context).unfocus();
    final s = context.read<AppState>();

    if (_nameCtrl.text.trim().length < 2) {
      setState(() => _errorMsg = 'Andika jina lako');
      return;
    }

    setState(() {
      _submitting = true;
      _errorMsg = null;
    });

    await s.refreshConfig();
    if (!mounted) return;
    final ps = s.config.payments;
    if (!ps.enabled) {
      setState(() {
        _submitting = false;
        _errorMsg = ps.disabledMessage;
      });
      return;
    }

    final guessed = ps.networkFor(_phoneCtrl.text);
    final currentValid = _network != null && ps.networks.any((n) => n.id == _network);
    if (!currentValid || (!_manualNetworkPick && guessed != null)) {
      _network = guessed ?? (currentValid ? _network : null);
    }
    if (_network == null || !ps.networks.any((n) => n.id == _network)) {
      setState(() {
        _submitting = false;
        _errorMsg = 'Chagua mtandao wa malipo';
      });
      return;
    }
    if (!ps.isValidPhone(_phoneCtrl.text)) {
      setState(() {
        _submitting = false;
        _errorMsg = 'Namba ya simu si sahihi (mfano 0754123456)';
      });
      return;
    }

    try {
      final payment = await s.startOfferPayment(
        offer.id,
        network: _network!,
        phone: ps.normalizeLocalPhone(_phoneCtrl.text),
        name: _nameCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _pendingPayment = payment;
        _payElapsed = 0;
        _stage = _PopupStage.paymentWaiting;
        _submitting = false;
      });
      _startPaymentPolling(offer, payment);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = e.message;
        _submitting = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'Imeshindwa kuanzisha malipo. Jaribu tena.';
        _submitting = false;
      });
    }
  }

  void _startPaymentPolling(Offer offer, Payment initial) {
    _payPollTimer?.cancel();
    final ps = context.read<AppState>().config.payments;
    _payPollTimer = Timer.periodic(Duration(seconds: ps.pollSeconds), (_) async {
      if (!mounted || _stage != _PopupStage.paymentWaiting) {
        _payPollTimer?.cancel();
        return;
      }
      _payElapsed += ps.pollSeconds;
      try {
        final s = context.read<AppState>();
        final latest = await s.paymentStatus(initial.reference);
        if (!mounted || _stage != _PopupStage.paymentWaiting) return;
        setState(() => _pendingPayment = latest);
        if (latest.isSuccess) {
          _payPollTimer?.cancel();
          await s.markOfferClaimed(offer.id);
          if (!mounted) return;
          setState(() {
            _stage = _PopupStage.claimed;
            _successMsg = 'Hongera! Ofa ya "${offer.name}" (${offer.durationLabel}) imewashwa kwenye akaunti yako.';
            _newExpiresAt = s.subscription?.expiresAt;
          });
          return;
        } else if (!latest.isPending) {
          _payPollTimer?.cancel();
          setState(() {
            _stage = _PopupStage.paymentForm;
            _errorMsg = latest.message ?? 'Malipo hayajakamilika. Jaribu tena.';
          });
          return;
        }
      } catch (_) {
        // Transient network hiccup: keep polling.
      }
      if (_payElapsed >= ps.waitSeconds && mounted) {
        _payPollTimer?.cancel();
        setState(() {
          _stage = _PopupStage.paymentForm;
          _errorMsg = ps.pendingMessage;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final offer = _liveOffer(s);
    final timeLeft = offer.timeLeft;
    final expired = timeLeft <= Duration.zero;
    final soldOut = offer.remaining <= 0;
    final canClaim = !expired && !soldOut;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _dismissToBadge();
      },
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 392),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
            child: Material(
              color: Colors.transparent,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: offer.isFree
                        ? const [Color(0xFF2FE684), MX.orange, Color(0xFFFFC928)]
                        : const [MX.gold, MX.orange, Color(0xFFFF3D54)],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: (offer.isFree ? MX.free : MX.orange).withAlpha(110),
                      blurRadius: 34,
                      spreadRadius: 2,
                      offset: const Offset(0, 14),
                    ),
                    BoxShadow(
                      color: Colors.black.withAlpha(180),
                      blurRadius: 24,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(1.8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(26.5),
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Color(0xFF131217),
                    ),
                    child: Stack(
                      children: [
                        // Subtle radial spotlight glow at top
                        Positioned(
                          top: -80,
                          left: -40,
                          right: -40,
                          height: 220,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: RadialGradient(
                                  center: const Alignment(0, -0.1),
                                  radius: 0.9,
                                  colors: [
                                    (offer.isFree ? MX.free : MX.orange).withAlpha(90),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                          child: switch (_stage) {
                            _PopupStage.preview => _buildPreview(s, offer, timeLeft, canClaim, expired, soldOut),
                            _PopupStage.paymentForm => _buildPaymentForm(s, offer, timeLeft, canClaim),
                            _PopupStage.paymentWaiting => _buildPaymentWaiting(s, offer),
                            _PopupStage.claimed => _buildClaimedView(offer),
                          },
                        ),
                        if (_stage != _PopupStage.claimed)
                          Positioned(
                            top: 10,
                            right: 10,
                            child: InkWell(
                              onTap: _dismissToBadge,
                              borderRadius: BorderRadius.circular(20),
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: Colors.white.withAlpha(22),
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white.withAlpha(30)),
                                ),
                                child: const Icon(Icons.close_rounded, color: Colors.white70, size: 18),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPreview(AppState s, Offer offer, Duration timeLeft, bool canClaim, bool expired, bool soldOut) {
    final pct = offer.discountPercent;
    final urgent = offer.remaining <= 10 || offer.remainingFraction <= 0.2;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top pills row
        Padding(
          padding: const EdgeInsets.only(right: 36),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [MX.orange, MX.orangeDeep]),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.bolt_rounded, size: 14, color: Colors.white),
                      SizedBox(width: 3),
                      Text('OFA MAALUM', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: Colors.white)),
                    ],
                  ),
                ),
                if (offer.isFree)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: MX.free.withAlpha(42),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: MX.free.withAlpha(160)),
                    ),
                    child: const Text('BURE 100%', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF4ADE80))),
                  )
                else if (pct != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: MX.live.withAlpha(42),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: MX.live.withAlpha(160)),
                    ),
                    child: Text('-$pct% PUNGUZO', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFFFF6B6B))),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // Animated pulsing emblem
        AnimatedBuilder(
          animation: _pulse,
          builder: (_, child) {
            final scale = 0.96 + (_pulse.value * 0.08);
            return Transform.scale(scale: scale, child: child);
          },
          child: Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: offer.isFree
                    ? const [Color(0xFF2CE382), Color(0xFF138646)]
                    : const [MX.gold, MX.orange, MX.orangeDeep],
              ),
              boxShadow: [
                BoxShadow(
                  color: (offer.isFree ? MX.free : MX.orange).withAlpha(140),
                  blurRadius: 22,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: Icon(
              offer.isFree ? Icons.card_giftcard_rounded : Icons.local_fire_department_rounded,
              size: 36,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Offer Name & Description
        Text(
          offer.name,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, height: 1.15, letterSpacing: -0.3),
        ),
        if (offer.description.trim().isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            offer.description.trim(),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: MX.textDim, height: 1.35),
          ),
        ],
        const SizedBox(height: 12),

        // Duration + Price highlight card
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF1D1B24),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withAlpha(20)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('MUDA WA KUTAZAMA', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: MX.textDim, letterSpacing: 0.6)),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        const Icon(Icons.workspace_premium_rounded, color: MX.gold, size: 18),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            '+ ${offer.durationLabel}',
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Container(width: 1, height: 34, color: Colors.white.withAlpha(22)),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text('BEI YA OFA', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: MX.textDim, letterSpacing: 0.6)),
                  const SizedBox(height: 2),
                  if (offer.isFree)
                    const Text('BURE', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFF4ADE80), letterSpacing: 0.4))
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Tsh ${Fmt.money(offer.price)}',
                          style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w900, color: MX.orange),
                        ),
                        if (offer.originalPrice != null && offer.originalPrice! > offer.price)
                          Text(
                            'Tsh ${Fmt.money(offer.originalPrice!)}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: MX.textDim,
                              decoration: TextDecoration.lineThrough,
                              decorationColor: MX.textDim,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Live ticking countdown
        _CountdownStrip(timeLeft: timeLeft),
        const SizedBox(height: 12),

        // Live remaining claims bar
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1820),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: (urgent ? MX.live : MX.orange).withAlpha(65)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.people_alt_rounded,
                    size: 15,
                    color: urgent ? const Color(0xFFFF6B6B) : MX.gold,
                  ),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'Ofa zilizobaki',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: MX.textDim),
                    ),
                  ),
                  const SizedBox(width: 8),
                  RichText(
                    text: TextSpan(
                      children: [
                        TextSpan(
                          text: Fmt.money(offer.remaining),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: urgent ? const Color(0xFFFF6B6B) : Colors.white,
                          ),
                        ),
                        TextSpan(
                          text: ' / ${Fmt.money(offer.maxClaims)}',
                          style: const TextStyle(fontSize: 12, color: MX.textDim, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  height: 7,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const ColoredBox(color: Color(0xFF2B2834)),
                      FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: offer.remainingFraction.clamp(0.03, 1.0),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: urgent
                                  ? const [Color(0xFFFF5252), MX.orange]
                                  : offer.isFree
                                      ? const [Color(0xFF2FE684), MX.gold]
                                      : const [MX.gold, MX.orange],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                offer.claimedCount > 0
                    ? 'Wahi! Watu ${Fmt.money(offer.claimedCount)} tayari wamechukua ofa hii.'
                    : 'Kuwa miongoni mwa wa kwanza kupata ofa hii!',
                style: const TextStyle(fontSize: 11.2, color: MX.textDim),
              ),
            ],
          ),
        ),

        // Stacking note when user already has an active subscription
        if (s.isSubscribed) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              color: MX.free.withAlpha(24),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: MX.free.withAlpha(90)),
            ),
            child: Row(
              children: [
                const Icon(Icons.add_circle_rounded, color: Color(0xFF4ADE80), size: 17),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Una kifurushi hai — ${offer.durationLabel} itaongezwa juu ya kifurushi chako cha sasa!',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFFD5F5E3), height: 1.3),
                  ),
                ),
              ],
            ),
          ),
        ],

        if (_errorMsg != null) ...[
          const SizedBox(height: 10),
          Text(_errorMsg!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFF6B6B), fontSize: 12.5, fontWeight: FontWeight.w500)),
        ],

        const SizedBox(height: 16),

        // Main CTA Button
        SizedBox(
          width: double.infinity,
          height: 50,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: canClaim
                  ? LinearGradient(
                      colors: offer.isFree
                          ? const [Color(0xFF22C55E), Color(0xFF15803D)]
                          : const [Color(0xFFFF981A), MX.orangeDeep],
                    )
                  : const LinearGradient(colors: [Color(0xFF3A3A40), Color(0xFF2B2B30)]),
              boxShadow: canClaim
                  ? [
                      BoxShadow(
                        color: (offer.isFree ? MX.free : MX.orange).withAlpha(110),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : null,
            ),
            child: ElevatedButton(
              onPressed: !canClaim || _submitting
                  ? null
                  : () {
                      if (offer.isFree) {
                        _claimFree(offer);
                      } else {
                        setState(() {
                          _errorMsg = null;
                          _stage = _PopupStage.paymentForm;
                        });
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.transparent,
                disabledBackgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              child: _submitting
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.6, color: Colors.white))
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            !canClaim
                                ? Icons.block_rounded
                                : offer.isFree
                                    ? Icons.redeem_rounded
                                    : Icons.flash_on_rounded,
                            size: 20,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            expired
                                ? 'Ofa Imeisha Muda'
                                : soldOut
                                    ? 'Ofa Zote Zimekwisha'
                                    : offer.isFree
                                        ? 'Pata Ofa Bure Sasa'
                                        : 'Pata Ofa • Tsh ${Fmt.money(offer.price)}',
                            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: _dismissToBadge,
          style: TextButton.styleFrom(
            foregroundColor: MX.textDim,
            minimumSize: const Size(0, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('Baadaye (weka kwenye kona)', style: TextStyle(fontSize: 12.5)),
        ),
      ],
    );
  }

  Widget _buildPaymentForm(AppState s, Offer offer, Duration timeLeft, bool canClaim) {
    final ps = s.config.payments;
    final networks = ps.networks;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            InkWell(
              onTap: () => setState(() {
                _errorMsg = null;
                _stage = _PopupStage.preview;
              }),
              borderRadius: BorderRadius.circular(16),
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(Icons.arrow_back_ios_new_rounded, size: 17, color: Colors.white70),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(offer.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  Text('${offer.durationLabel} • Tsh ${Fmt.money(offer.price)}', style: const TextStyle(fontSize: 12.5, color: MX.orange, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            const SizedBox(width: 34),
          ],
        ),
        const SizedBox(height: 12),
        _CountdownStrip(timeLeft: timeLeft, compact: true),
        const SizedBox(height: 14),
        const Text('Chagua Mtandao', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: MX.textDim)),
        const SizedBox(height: 8),
        NetworkSelector(
          networks: networks,
          selectedId: _network,
          spacing: 6,
          onSelect: (id) => setState(() {
            _network = id;
            _manualNetworkPick = true;
          }),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _nameCtrl,
          keyboardType: TextInputType.name,
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.person_outline, color: MX.orange, size: 19),
            labelText: 'Jina Lako',
            hintText: 'Andika jina lako',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: MX.border)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: MX.orange, width: 1.5)),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _phoneCtrl,
          keyboardType: TextInputType.phone,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')), LengthLimitingTextInputFormatter(16)],
          onChanged: (v) {
            final guessed = ps.networkFor(v);
            if (guessed != null && guessed != _network) {
              setState(() {
                _network = guessed;
                _manualNetworkPick = false;
              });
            }
          },
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.phone_outlined, color: MX.orange, size: 19),
            labelText: 'Namba ya Malipo',
            hintText: 'Mfano 0754123456',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: MX.border)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: MX.orange, width: 1.5)),
          ),
        ),
        if (s.isSubscribed) ...[
          const SizedBox(height: 8),
          Text(
            'Muda wa ${offer.durationLabel} utaongezwa juu ya kifurushi chako cha sasa.',
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF4ADE80)),
          ),
        ],
        if (_errorMsg != null) ...[
          const SizedBox(height: 8),
          Text(_errorMsg!, style: const TextStyle(color: Color(0xFFFF6B6B), fontSize: 12.5, fontWeight: FontWeight.w500)),
        ],
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton.icon(
            onPressed: !canClaim || _submitting ? null : () => _submitPaidOffer(offer),
            icon: _submitting
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                : const Icon(Icons.payment_rounded, size: 19),
            label: Text(
              _submitting ? 'Inatuma ombi...' : 'Lipa Tsh ${Fmt.money(offer.price)} Sasa',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPaymentWaiting(AppState s, Offer offer) {
    final p = _pendingPayment;
    final ps = s.config.payments;
    final net = p == null ? '' : ps.nameOf(p.network);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 14),
        const SizedBox(width: 52, height: 52, child: CircularProgressIndicator(color: MX.orange, strokeWidth: 4)),
        const SizedBox(height: 18),
        const Text('Thibitisha Malipo ya Ofa', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text(
          p == null
              ? 'Tunasubiri uthibitisho wa malipo...'
              : ps.waitMessage
                  .replaceAll('{amount}', Fmt.money(p.amount))
                  .replaceAll('{network}', net)
                  .replaceAll('{phone}', p.phone),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13.5, color: MX.textDim, height: 1.4),
        ),
        if (p != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: Colors.white.withAlpha(14), borderRadius: BorderRadius.circular(10)),
            child: Text('Kumbukumbu: ${p.reference}', style: const TextStyle(fontSize: 11.5, color: MX.textDim)),
          ),
        ],
        const SizedBox(height: 18),
        TextButton(
          onPressed: _dismissToBadge,
          child: const Text('Funga (malipo yataendelea)', style: TextStyle(color: MX.textDim)),
        ),
      ],
    );
  }

  Widget _buildClaimedView(Offer offer) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 10),
        Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(colors: [Color(0xFF2FE684), Color(0xFF15803D)]),
            boxShadow: [BoxShadow(color: MX.free.withAlpha(140), blurRadius: 24, spreadRadius: 2)],
          ),
          child: const Icon(Icons.check_rounded, size: 46, color: Colors.white),
        ),
        const SizedBox(height: 16),
        const Text('Hongera! Ofa Imewashwa', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text(
          _successMsg.isNotEmpty ? _successMsg : 'Umepata ${offer.durationLabel} ya kutazama vituo vyote vya MixMax!',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13.5, color: MX.textDim, height: 1.4),
        ),
        if (_newExpiresAt != null) ...[
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: MX.free.withAlpha(24),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: MX.free.withAlpha(110)),
            ),
            child: Column(
              children: [
                const Text('KIFURUSHI CHAKO KINAISHA', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF86EFAC), letterSpacing: 0.7)),
                const SizedBox(height: 3),
                Text(
                  '${Fmt.date(_newExpiresAt!)} • ${Fmt.time(_newExpiresAt!)}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Anza Kutazama Sasa', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    );
  }
}

class _CountdownStrip extends StatelessWidget {
  const _CountdownStrip({required this.timeLeft, this.compact = false});
  final Duration timeLeft;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final days = timeLeft.inDays;
    final hours = timeLeft.inHours.remainder(24);
    final mins = timeLeft.inMinutes.remainder(60);
    final secs = timeLeft.inSeconds.remainder(60);

    if (compact) {
      final text = days > 0
          ? '${days}d ${Fmt.two(hours)}:${Fmt.two(mins)}:${Fmt.two(secs)}'
          : '${Fmt.two(hours)}:${Fmt.two(mins)}:${Fmt.two(secs)}';
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: MX.live.withAlpha(26),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: MX.live.withAlpha(80)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.timer_rounded, size: 15, color: Color(0xFFFF6B6B)),
            const SizedBox(width: 6),
            Text('Inaisha baada ya: $text', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white, fontFeatures: [FontFeature.tabularFigures()])),
          ],
        ),
      );
    }

    return Column(
      children: [
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.schedule_rounded, size: 13, color: Color(0xFFFF6B6B)),
            SizedBox(width: 5),
            Text(
              'OFA INAISHA BAADA YA',
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: MX.textDim, letterSpacing: 0.8),
            ),
          ],
        ),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (days > 0) ...[
                _TimeTile(value: Fmt.two(days), label: 'SIKU'),
                _colon(),
              ],
              _TimeTile(value: Fmt.two(hours), label: 'MASAA'),
              _colon(),
              _TimeTile(value: Fmt.two(mins), label: 'DAK'),
              _colon(),
              _TimeTile(value: Fmt.two(secs), label: 'SEK', accent: true),
            ],
          ),
        ),
      ],
    );
  }

  Widget _colon() => const Padding(
        padding: EdgeInsets.only(bottom: 12, left: 4, right: 4),
        child: Text(':', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: MX.orange)),
      );
}

class _TimeTile extends StatelessWidget {
  const _TimeTile({required this.value, required this.label, this.accent = false});
  final String value;
  final String label;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 54,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: accent
                  ? const [Color(0xFF3A1A0E), Color(0xFF25120A)]
                  : const [Color(0xFF24222D), Color(0xFF191820)],
            ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accent ? MX.orange.withAlpha(150) : Colors.white.withAlpha(24)),
          ),
          child: Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: accent ? MX.orange : Colors.white,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(height: 3),
        Text(label, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: MX.textDim, letterSpacing: 0.5)),
      ],
    );
  }
}

/// Sleek hanging/floating promo badge shown on the Home screen after the user closes the offer popup.
/// Disappears automatically once claimed, expired, or sold out.
class HangingOfferBadge extends StatefulWidget {
  const HangingOfferBadge({super.key, required this.offer, required this.onTap});
  final Offer offer;
  final VoidCallback onTap;

  @override
  State<HangingOfferBadge> createState() => _HangingOfferBadgeState();
}

class _HangingOfferBadgeState extends State<HangingOfferBadge> with SingleTickerProviderStateMixin {
  late final AnimationController _floatCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat();

  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (!widget.offer.isAvailable) {
        context.read<AppState>().loadOffers();
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _floatCtrl.dispose();
    _tick?.cancel();
    super.dispose();
  }

  String _shortClock(Duration d) {
    final days = d.inDays;
    final h = d.inHours.remainder(24);
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    if (days > 0) return '${days}d ${Fmt.two(h)}h ${Fmt.two(m)}m';
    return '${Fmt.two(h)}:${Fmt.two(m)}:${Fmt.two(s)}';
  }

  @override
  Widget build(BuildContext context) {
    final offer = widget.offer;
    if (!offer.isAvailable) return const SizedBox.shrink();

    final pct = offer.discountPercent;
    final tag = offer.isFree
        ? 'OFA BURE'
        : pct != null
            ? 'OFA -$pct%'
            : 'OFA MAALUM';

    return AnimatedBuilder(
      animation: _floatCtrl,
      builder: (_, child) {
        final dy = math.sin(_floatCtrl.value * 2 * math.pi) * 3.0;
        return Transform.translate(offset: Offset(0, dy), child: child);
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.all(1.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: offer.isFree
                  ? const [Color(0xFF4ADE80), MX.gold, MX.orange]
                  : const [MX.gold, MX.orange, Color(0xFFFF3D54)],
            ),
            boxShadow: [
              BoxShadow(
                color: (offer.isFree ? MX.free : MX.orange).withAlpha(135),
                blurRadius: 18,
                spreadRadius: 1,
                offset: const Offset(0, 6),
              ),
              BoxShadow(
                color: Colors.black.withAlpha(150),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(9, 7, 12, 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22.5),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF231814), Color(0xFF141218)],
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: offer.isFree
                              ? const [Color(0xFF2FE684), Color(0xFF15803D)]
                              : const [MX.gold, MX.orangeDeep],
                        ),
                      ),
                      child: Icon(
                        offer.isFree ? Icons.card_giftcard_rounded : Icons.local_fire_department_rounded,
                        size: 19,
                        color: Colors.white,
                      ),
                    ),
                    Positioned(
                      right: -1,
                      top: -1,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: MX.live,
                          shape: BoxShape.circle,
                          border: Border.all(color: const Color(0xFF141218), width: 1.5),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 9),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tag,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.4,
                            color: offer.isFree ? const Color(0xFF4ADE80) : MX.gold,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: Colors.white.withAlpha(18),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${offer.remaining} zimebaki',
                            style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.timer_outlined, size: 11.5, color: MX.orange),
                        const SizedBox(width: 3),
                        Text(
                          _shortClock(offer.timeLeft),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '• ${offer.durationLabel}',
                          style: const TextStyle(fontSize: 10.5, color: MX.textDim, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
