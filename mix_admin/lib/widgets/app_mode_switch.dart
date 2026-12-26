import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import 'ui.dart';

/// Instant remote switch between the regular Channels UI and the Wallpapers Magazine UI.
class AppModeSwitchCard extends StatefulWidget {
  const AppModeSwitchCard({
    super.key,
    this.initialValue,
    this.onChanged,
  });

  /// When provided (e.g. from /stats), avoids an extra loading flash on first paint.
  final bool? initialValue;
  final ValueChanged<bool>? onChanged;

  @override
  State<AppModeSwitchCard> createState() => _AppModeSwitchCardState();
}

class _AppModeSwitchCardState extends State<AppModeSwitchCard> {
  bool? _magazineMode;
  bool _saving = false;

  AdminApi get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _magazineMode = widget.initialValue;
    if (_magazineMode == null) _fetch();
  }

  @override
  void didUpdateWidget(covariant AppModeSwitchCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValue != null && widget.initialValue != oldWidget.initialValue && !_saving) {
      _magazineMode = widget.initialValue;
    }
  }

  Future<void> _fetch() async {
    try {
      final res = await _api.get('/settings/ui');
      final values = (res is Map ? res['values'] : null) as Map?;
      final mode = values?['magazineMode'] == true;
      if (mounted) setState(() => _magazineMode = mode);
    } catch (_) {
      if (mounted && _magazineMode == null) setState(() => _magazineMode = false);
    }
  }

  Future<void> _toggle(bool next) async {
    if (_saving) return;
    final prev = _magazineMode ?? false;
    setState(() {
      _magazineMode = next;
      _saving = true;
    });
    try {
      final res = await _api.put('/settings/ui', {'magazineMode': next});
      final saved = ((res is Map ? res['values'] : null) as Map?)?['magazineMode'] == true;
      if (!mounted) return;
      setState(() => _magazineMode = saved);
      widget.onChanged?.call(saved);
      toast(
        context,
        saved
            ? 'Wallpapers Magazine ON — users now see only the Wallpapers Magazine.'
            : 'Wallpapers Magazine OFF — users are back on Channels UI.',
      );
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _magazineMode = prev);
      toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loading = _magazineMode == null;
    final on = _magazineMode == true;
    final accent = on ? const Color(0xFF9C6BFF) : C.ok;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: C.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: on ? accent.withAlpha(160) : C.line,
          width: on ? 1.5 : 1,
        ),
        gradient: on
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [accent.withAlpha(32), C.surface],
              )
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: loading || _saving ? null : () => _toggle(!on),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: accent.withAlpha(36),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(
                    on ? Icons.auto_awesome_mosaic_rounded : Icons.live_tv_rounded,
                    color: accent,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'Wallpapers Magazine',
                            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                          ),
                          if (!loading)
                            Pill(
                              on ? 'MAGAZINE ON' : 'CHANNELS UI',
                              color: accent,
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        loading
                            ? 'Checking current app UI mode…'
                            : on
                                ? 'Active: users only see unlimited wallpapers & categories.'
                                : 'Off: users see the regular Channels, Radio & Ratiba UI.',
                        style: const TextStyle(color: C.dim, fontSize: 12.5, height: 1.3),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (loading || _saving)
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: C.accent),
                  )
                else
                  Switch(
                    value: on,
                    activeThumbColor: Colors.white,
                    activeTrackColor: accent,
                    onChanged: _toggle,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
