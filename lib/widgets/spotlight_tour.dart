import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';

/// One step of a guided tour. With [target] the screen is blurred around that widget and it is
/// framed with a glowing border; without one the step is a centred card (welcome / done).
class TourStep {
  const TourStep({this.target, required this.icon, required this.title, required this.text});
  final GlobalKey? target;
  final IconData icon;
  final String title;
  final String text;
}

/// Runs the tour over the current screen. Returns true when the user finished it,
/// false when they skipped (Skip button or Android Back).
Future<bool> showSpotlightTour(BuildContext context, List<TourStep> steps, {String finishLabel = 'Anza Sasa'}) async {
  FocusScope.of(context).unfocus();
  final done = await Navigator.of(context, rootNavigator: true).push<bool>(PageRouteBuilder(
    opaque: false,
    barrierDismissible: false,
    transitionDuration: const Duration(milliseconds: 350),
    reverseTransitionDuration: const Duration(milliseconds: 250),
    pageBuilder: (_, _, _) => _Tour(steps: steps, finishLabel: finishLabel),
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: CurvedAnimation(parent: a, curve: Curves.easeOut), child: child),
  ));
  return done ?? false;
}

class _Tour extends StatefulWidget {
  const _Tour({required this.steps, required this.finishLabel});
  final List<TourStep> steps;
  final String finishLabel;
  @override
  State<_Tour> createState() => _TourState();
}

class _TourState extends State<_Tour> with TickerProviderStateMixin {
  int _i = 0;
  Rect? _from, _to; // spotlight hole, animated between steps
  bool _typed = false;
  bool _busy = false;
  var _typer = GlobalKey<_TypeWriterState>(); // new key per step: old and new cards overlap while fading

  late final AnimationController _move = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat(reverse: true);

  int get _targetCount => widget.steps.where((s) => s.target != null).length;
  int get _targetIndex => widget.steps.take(_i + 1).where((s) => s.target != null).length;
  TourStep get _step => widget.steps[_i];
  bool get _last => _i == widget.steps.length - 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _go(0));
  }

  @override
  void dispose() {
    _move.dispose();
    _pulse.dispose();
    super.dispose();
  }

  Rect? get _hole {
    if (_to == null) return null;
    final t = Curves.easeInOutCubic.transform(_move.value);
    return Rect.lerp(_from ?? _to, _to, t);
  }

  /// Scrolls the target into view, measures it and moves the spotlight there.
  Future<void> _go(int i) async {
    if (_busy) return;
    _busy = true;
    final step = widget.steps[i];
    Rect? rect;
    final ctx = step.target?.currentContext;
    if (ctx != null && ctx.mounted) {
      await Scrollable.ensureVisible(ctx, alignment: 0.35, duration: const Duration(milliseconds: 380), curve: Curves.easeInOutCubic);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      if (!mounted) return;
      final box = step.target?.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize && box.attached) {
        rect = (box.localToGlobal(Offset.zero) & box.size).inflate(8);
      }
    }
    if (!mounted) return;
    setState(() {
      _from = _hole ?? rect;
      _to = rect;
      _i = i;
      _typed = false;
      _typer = GlobalKey<_TypeWriterState>();
    });
    _move.forward(from: 0);
    HapticFeedback.selectionClick();
    _busy = false;
  }

  void _next() {
    if (!_typed) {
      _typer.currentState?.finish();
      return;
    }
    if (_last) {
      Navigator.of(context).pop(true);
    } else {
      _go(_i + 1);
    }
  }

  void _back() {
    if (_i > 0) _go(_i - 1);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    return PopScope(
      canPop: true, // Back = skip
      child: Material(
        type: MaterialType.transparency,
        child: AnimatedBuilder(
          animation: Listenable.merge([_move, _pulse]),
          builder: (context, _) {
            final hole = _hole;
            final rrect = hole == null ? null : RRect.fromRectAndRadius(hole, const Radius.circular(16));
            final p = Curves.easeInOut.transform(_pulse.value);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _next,
              child: Stack(children: [
                // Blur + dim everywhere except the spotlight.
                Positioned.fill(
                  child: ClipPath(
                    clipper: _HoleClipper(rrect),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
                      child: const ColoredBox(color: Color(0xB3000000)),
                    ),
                  ),
                ),
                // Glowing, breathing border around the target.
                if (hole != null)
                  Positioned.fromRect(
                    rect: hole.inflate(2 + p * 3),
                    child: IgnorePointer(
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18 + p * 2),
                          border: Border.all(color: MX.orange, width: 2.5),
                          boxShadow: [BoxShadow(color: MX.orange.withAlpha((90 + p * 90).round()), blurRadius: 14 + p * 12, spreadRadius: 1 + p * 2)],
                        ),
                      ),
                    ),
                  ),
                // Tapping hand at the target's corner.
                if (hole != null)
                  Positioned(
                    left: (hole.right - 34).clamp(8.0, size.width - 48),
                    top: hole.bottom - 22 + p * 6,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: const BoxDecoration(color: MX.orange, shape: BoxShape.circle, boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 8)]),
                        child: const Icon(Icons.touch_app_rounded, size: 22, color: Colors.white),
                      ),
                    ),
                  ),
                _card(size, pad, hole),
              ]),
            );
          },
        ),
      ),
    );
  }

  Widget _card(Size size, EdgeInsets pad, Rect? hole) {
    final idx = _i;
    final card = AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      transitionBuilder: (c, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(a), child: c),
      ),
      child: _CardBody(
        key: ValueKey(_i),
        step: _step,
        stepLabel: _step.target == null ? null : 'Hatua $_targetIndex ya $_targetCount',
        typerKey: _typer,
        progress: (_i + 1) / widget.steps.length,
        showBack: _i > 0,
        last: _last,
        typed: _typed,
        finishLabel: widget.finishLabel,
        onTyped: () {
          // Ignore the old card finishing its text while it fades out.
          if (mounted && idx == _i) setState(() => _typed = true);
        },
        onNext: _next,
        onBack: _back,
        onSkip: () => Navigator.of(context).pop(false),
      ),
    );
    const margin = 16.0;
    final w = (size.width - margin * 2).clamp(0.0, 440.0);
    final left = (size.width - w) / 2;
    if (hole == null) {
      return Positioned(left: left, width: w, top: 0, bottom: 0, child: Center(child: card));
    }
    // Below the target when it sits in the top half, above it otherwise.
    final below = hole.center.dy < size.height * 0.5;
    return below
        ? Positioned(left: left, width: w, top: (hole.bottom + 26).clamp(pad.top + 8, size.height - 200), child: card)
        : Positioned(left: left, width: w, bottom: (size.height - hole.top + 18).clamp(pad.bottom + 8, size.height - 200), child: card);
  }
}

class _CardBody extends StatelessWidget {
  const _CardBody({
    super.key,
    required this.step,
    required this.stepLabel,
    required this.typerKey,
    required this.progress,
    required this.showBack,
    required this.last,
    required this.typed,
    required this.finishLabel,
    required this.onTyped,
    required this.onNext,
    required this.onBack,
    required this.onSkip,
  });
  final TourStep step;
  final String? stepLabel;
  final GlobalKey<_TypeWriterState> typerKey;
  final double progress;
  final bool showBack, last, typed;
  final String finishLabel;
  final VoidCallback onTyped, onNext, onBack, onSkip;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onNext, // tap the card: finish typing / next
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: const Color(0xFF1B1B20),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: MX.orange.withAlpha(110)),
          boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 24, offset: Offset(0, 10))],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [MX.orange, MX.orangeDeep])),
              child: Icon(step.icon, size: 21, color: Colors.white),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (stepLabel != null)
                  Text(stepLabel!.toUpperCase(), style: const TextStyle(fontSize: 10.5, color: MX.orange, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                Text(step.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ]),
            ),
            if (!last)
              TextButton(
                onPressed: onSkip,
                style: TextButton.styleFrom(foregroundColor: MX.textDim, minimumSize: Size.zero, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6)),
                child: const Text('Ruka'),
              ),
          ]),
          const SizedBox(height: 10),
          _TypeWriter(key: typerKey, text: step.text, onDone: onTyped),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: progress),
              duration: const Duration(milliseconds: 400),
              builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 4, backgroundColor: const Color(0x22FFFFFF), color: MX.orange),
            ),
          ),
          const SizedBox(height: 12),
          Row(children: [
            if (showBack)
              TextButton.icon(
                onPressed: onBack,
                style: TextButton.styleFrom(foregroundColor: MX.textDim),
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
                label: const Text('Rudi'),
              ),
            const Spacer(),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: typed ? 1 : 0.55,
              child: ElevatedButton.icon(
                onPressed: onNext,
                style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11), shape: const StadiumBorder()),
                icon: Icon(last ? Icons.rocket_launch_rounded : Icons.arrow_forward_rounded, size: 18),
                label: Text(last ? finishLabel : 'Endelea', style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// Types the text out letter by letter with a blinking cursor. finish() shows it all at once.
class _TypeWriter extends StatefulWidget {
  const _TypeWriter({super.key, required this.text, required this.onDone});
  final String text;
  final VoidCallback onDone;
  @override
  State<_TypeWriter> createState() => _TypeWriterState();
}

class _TypeWriterState extends State<_TypeWriter> {
  int _n = 0;
  Timer? _t;
  bool _cursor = true;
  Timer? _blink;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 24), (_) {
      if (!mounted) return;
      if (_n >= widget.text.length) {
        finish();
        return;
      }
      setState(() => _n++);
    });
    _blink = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() => _cursor = !_cursor);
    });
  }

  void finish() {
    if (_t == null || !mounted) return;
    _t?.cancel();
    _t = null;
    setState(() => _n = widget.text.length);
    widget.onDone();
  }

  @override
  void dispose() {
    _t?.cancel();
    _blink?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: 14.5, height: 1.45, color: Color(0xFFE6E6EC));
    // The full text is laid out invisibly so the card doesn't grow while typing.
    return Stack(children: [
      Opacity(opacity: 0, child: Text('${widget.text}▌', style: style)),
      Text.rich(TextSpan(children: [
        TextSpan(text: widget.text.substring(0, _n)),
        TextSpan(text: '▌', style: TextStyle(color: _cursor ? MX.orange : Colors.transparent)),
      ]), style: style),
    ]);
  }
}

class _HoleClipper extends CustomClipper<Path> {
  _HoleClipper(this.hole);
  final RRect? hole;

  @override
  Path getClip(Size size) {
    final p = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    if (hole != null) p.addRRect(hole!);
    return p;
  }

  @override
  bool shouldReclip(_HoleClipper old) => old.hole != hole;
}
