import 'package:flutter/material.dart';

import '../core/theme.dart';

bool isWide(BuildContext c) => MediaQuery.sizeOf(c).width >= 800;

/// Centers content and caps its width so lists stay readable on big screens.
class Constrained extends StatelessWidget {
  const Constrained({super.key, required this.child, this.maxWidth = 960});
  final Widget child;
  final double maxWidth;
  @override
  Widget build(BuildContext context) =>
      Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child));
}

/// Flat rounded surface with a thin border.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(14), this.onTap, this.margin = EdgeInsets.zero, this.color});
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final VoidCallback? onTap;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: Material(
        color: color ?? C.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: C.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
      ),
    );
  }
}

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color = C.dim});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withAlpha(32), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600)),
      );
}

class Avatar extends StatelessWidget {
  const Avatar(this.label, {super.key, this.size = 42, this.icon});
  final String label;
  final double size;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: C.accent.withAlpha(34), borderRadius: BorderRadius.circular(size * 0.32)),
        child: icon != null
            ? Icon(icon, color: C.accent, size: size * 0.5)
            : Text(label.isEmpty ? '?' : label.characters.first.toUpperCase(),
                style: TextStyle(color: C.accent, fontWeight: FontWeight.w700, fontSize: size * 0.42)),
      );
}

/// Network image with a letter fallback (works for logos / banners / badges).
class NetThumb extends StatelessWidget {
  const NetThumb({super.key, required this.url, required this.fallback, this.size = 44, this.fit = BoxFit.contain, this.width});
  final String? url;
  final String fallback;
  final double size;
  final double? width;
  final BoxFit fit;
  @override
  Widget build(BuildContext context) {
    final w = width ?? size;
    final fb = Avatar(fallback, size: size);
    if (url == null || url!.isEmpty) return SizedBox(width: w, height: size, child: Center(child: fb));
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: w,
        height: size,
        color: C.surface2,
        child: Image.network(url!, fit: fit, errorBuilder: (_, __, ___) => Center(child: fb), loadingBuilder: (c, child, p) => p == null ? child : const SizedBox()),
      ),
    );
  }
}

class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.icon, required this.label, required this.value, this.hint, this.color = C.accent, this.onTap});
  final IconData icon;
  final String label;
  final String value;
  final String? hint;
  final Color color;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    return Panel(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: color.withAlpha(32), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: color, size: 20),
          ),
          const Spacer(),
          if (hint != null) Text(hint!, style: const TextStyle(color: C.dim, fontSize: 12)),
        ]),
        const SizedBox(height: 14),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(color: C.dim, fontSize: 13)),
      ]),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 20, 2, 10),
        child: Row(children: [
          Expanded(child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
          if (trailing != null) trailing!,
        ]),
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.subtitle, this.action});
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 44, color: C.dim),
            const SizedBox(height: 12),
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(subtitle!, style: const TextStyle(color: C.dim), textAlign: TextAlign.center),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ]),
        ),
      );
}

class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => EmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'Something went wrong',
        subtitle: message,
        action: FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: const Text('Try again')),
      );
}

class SearchBox extends StatelessWidget {
  const SearchBox({super.key, required this.onChanged, this.hint = 'Search'});
  final ValueChanged<String> onChanged;
  final String hint;
  @override
  Widget build(BuildContext context) => TextField(
        onChanged: onChanged,
        decoration: InputDecoration(hintText: hint, prefixIcon: const Icon(Icons.search_rounded, color: C.dim), isDense: true),
      );
}

class FilterChips extends StatelessWidget {
  const FilterChips({super.key, required this.labels, required this.selected, required this.onSelected});
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 38,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: labels.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) {
            final on = i == selected;
            return GestureDetector(
              onTap: () => onSelected(i),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: on ? C.accent : C.surface2,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: on ? C.accent : C.line),
                ),
                child: Text(labels[i], style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: on ? Colors.white : C.dim)),
              ),
            );
          },
        ),
      );
}

/// Page frame used by every section.
class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.title, required this.body, this.actions, this.fab, this.bottom});
  final String title;
  final Widget body;
  final List<Widget>? actions;
  final Widget? fab;
  final PreferredSizeWidget? bottom;
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.bg,
        appBar: AppBar(title: Text(title), actions: [...?actions, const SizedBox(width: 4)], bottom: bottom),
        floatingActionButton: fab,
        body: body,
      );
}

void toast(BuildContext context, String message, {bool error = false}) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(
    content: Row(children: [
      Icon(error ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded, color: error ? C.bad : C.ok, size: 20),
      const SizedBox(width: 10),
      Expanded(child: Text(message)),
    ]),
  ));
}

Future<bool> confirmDialog(BuildContext context, {required String title, required String message, String confirmLabel = 'Delete', bool danger = true}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: C.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      content: Text(message, style: const TextStyle(color: C.dim)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel', style: TextStyle(color: C.dim))),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(backgroundColor: danger ? C.bad : C.accent, minimumSize: const Size(0, 42)),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Makes the admin type a word (e.g. DELETE) before a destructive bulk action.
Future<bool> confirmTyped(BuildContext context, {required String title, required String message, String word = 'DELETE'}) async {
  final r = await showDialog<bool>(context: context, builder: (_) => _TypedConfirm(title: title, message: message, word: word));
  return r ?? false;
}

/// Owns its text controller so it's disposed only after the dialog has fully closed
/// (disposing it right after showDialog returns crashed Cancel).
class _TypedConfirm extends StatefulWidget {
  const _TypedConfirm({required this.title, required this.message, required this.word});
  final String title, message, word;
  @override
  State<_TypedConfirm> createState() => _TypedConfirmState();
}

class _TypedConfirmState extends State<_TypedConfirm> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ok = _c.text.trim() == widget.word;
    return AlertDialog(
      backgroundColor: C.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(widget.message, style: const TextStyle(color: C.dim)),
        const SizedBox(height: 14),
        TextField(
          controller: _c,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (ok) Navigator.pop(context, true);
          },
          decoration: InputDecoration(hintText: 'Type ${widget.word} to confirm'),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel', style: TextStyle(color: C.dim))),
        FilledButton(
          onPressed: ok ? () => Navigator.pop(context, true) : null,
          style: FilledButton.styleFrom(backgroundColor: C.bad, minimumSize: const Size(0, 42)),
          child: const Text('Delete'),
        ),
      ],
    );
  }
}

/// Dialog on wide screens, bottom sheet on phones.
Future<T?> showPanel<T>(BuildContext context, Widget child) {
  if (isWide(context)) {
    return showDialog<T>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: C.surface,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560, maxHeight: 760), child: child),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.92), child: child),
    ),
  );
}
