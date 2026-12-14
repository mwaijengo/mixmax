import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import 'ui.dart';

class Opt {
  const Opt(this.value, this.label);
  final dynamic value;
  final String label;
}

enum FT { text, multiline, number, toggle, select, datetime }

/// One form field definition.
class F {
  const F(
    this.key,
    this.label,
    this.type, {
    this.hint,
    this.help,
    this.required = false,
    this.options = const [],
    this.initial,
    this.createOnly = false,
  });
  final String key;
  final String label;
  final FT type;
  final String? hint;
  final String? help;
  final bool required;
  final List<Opt> options;
  final dynamic initial;
  final bool createOnly; // only shown when creating (e.g. ids)
}

class FormResult {
  const FormResult({this.data, this.deleted = false});
  final Map<String, dynamic>? data;
  final bool deleted;
}

Future<FormResult?> showForm(
  BuildContext context, {
  required String title,
  required List<F> fields,
  Map<String, dynamic> values = const {},
  bool isCreate = false,
  String submitLabel = 'Save',
  Future<void> Function()? onDelete,
  String deleteMessage = 'This cannot be undone.',
}) {
  return showPanel<FormResult>(
    context,
    _FormBody(title: title, fields: fields, values: values, isCreate: isCreate, submitLabel: submitLabel, onDelete: onDelete, deleteMessage: deleteMessage),
  );
}

class _FormBody extends StatefulWidget {
  const _FormBody({
    required this.title,
    required this.fields,
    required this.values,
    required this.isCreate,
    required this.submitLabel,
    required this.deleteMessage,
    this.onDelete,
  });
  final String title;
  final List<F> fields;
  final Map<String, dynamic> values;
  final bool isCreate;
  final String submitLabel;
  final String deleteMessage;
  final Future<void> Function()? onDelete;

  @override
  State<_FormBody> createState() => _FormBodyState();
}

class _FormBodyState extends State<_FormBody> {
  final _formKey = GlobalKey<FormState>();
  late final List<F> _fields = widget.fields.where((f) => widget.isCreate || !f.createOnly).toList();
  final Map<String, TextEditingController> _ctl = {};
  final Map<String, dynamic> _val = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    for (final f in _fields) {
      final raw = widget.values.containsKey(f.key) ? widget.values[f.key] : f.initial;
      switch (f.type) {
        case FT.text:
        case FT.multiline:
        case FT.number:
          _ctl[f.key] = TextEditingController(text: raw == null ? '' : raw.toString());
        case FT.toggle:
          _val[f.key] = raw == true || raw == 1 || raw == '1';
        case FT.select:
          _val[f.key] = raw;
        case FT.datetime:
          _val[f.key] = raw?.toString();
      }
    }
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate(F f) async {
    final cur = Fmt.parse(_val[f.key]) ?? DateTime.now();
    final d = await showDatePicker(context: context, initialDate: cur, firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(cur));
    if (t == null) return;
    setState(() => _val[f.key] = DateTime(d.year, d.month, d.day, t.hour, t.minute).toUtc().toIso8601String());
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final out = <String, dynamic>{};
    for (final f in _fields) {
      switch (f.type) {
        case FT.text:
        case FT.multiline:
          final t = _ctl[f.key]!.text.trim();
          if (t.isNotEmpty) {
            out[f.key] = t;
          } else if (!widget.isCreate) {
            out[f.key] = null;
          }
        case FT.number:
          final t = _ctl[f.key]!.text.trim();
          if (t.isNotEmpty) {
            final n = num.parse(t);
            out[f.key] = n % 1 == 0 ? n.toInt() : n;
          }
        case FT.toggle:
          out[f.key] = _val[f.key] == true;
        case FT.select:
          if (_val[f.key] != null || !widget.isCreate) out[f.key] = _val[f.key];
        case FT.datetime:
          if (f.required && _val[f.key] == null) {
            toast(context, '${f.label} is required', error: true);
            return;
          }
          if (_val[f.key] != null || !widget.isCreate) out[f.key] = _val[f.key];
      }
    }
    Navigator.pop(context, FormResult(data: out));
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(context, title: 'Delete this item?', message: widget.deleteMessage);
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.onDelete!();
      if (mounted) Navigator.pop(context, const FormResult(deleted: true));
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, e.toString(), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 8, 8),
        child: Row(children: [
          Expanded(child: Text(widget.title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700))),
          IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, color: C.dim)),
        ]),
      ),
      Flexible(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Form(
            key: _formKey,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final f in _fields) ...[_field(f), const SizedBox(height: 14)],
            ]),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
        child: Row(children: [
          if (widget.onDelete != null && !widget.isCreate) ...[
            OutlinedButton.icon(
              onPressed: _busy ? null : _delete,
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              label: const Text('Delete'),
              style: OutlinedButton.styleFrom(foregroundColor: C.bad, side: BorderSide(color: C.bad.withAlpha(90))),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(child: FilledButton(onPressed: _busy ? null : _save, child: Text(widget.submitLabel))),
        ]),
      ),
    ]);
  }

  Widget _field(F f) {
    switch (f.type) {
      case FT.text:
      case FT.multiline:
      case FT.number:
        return TextFormField(
          controller: _ctl[f.key],
          minLines: f.type == FT.multiline ? 3 : 1,
          maxLines: f.type == FT.multiline ? 6 : 1,
          keyboardType: f.type == FT.number ? const TextInputType.numberWithOptions(decimal: true) : (f.type == FT.multiline ? TextInputType.multiline : TextInputType.text),
          decoration: InputDecoration(labelText: f.required ? '${f.label} *' : f.label, hintText: f.hint, helperText: f.help, helperMaxLines: 3),
          validator: (v) {
            final t = (v ?? '').trim();
            if (f.required && t.isEmpty) return 'Required';
            if (f.type == FT.number && t.isNotEmpty && num.tryParse(t) == null) return 'Enter a number';
            return null;
          },
        );
      case FT.toggle:
        return Container(
          decoration: BoxDecoration(color: C.surface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
          child: SwitchListTile(
            value: _val[f.key] == true,
            onChanged: (v) => setState(() => _val[f.key] = v),
            title: Text(f.label, style: const TextStyle(fontSize: 15)),
            subtitle: f.help == null ? null : Text(f.help!, style: const TextStyle(color: C.dim, fontSize: 12)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          ),
        );
      case FT.select:
        final cur = f.options.any((o) => o.value == _val[f.key]) ? _val[f.key] : null;
        final nullLabel = f.options.where((o) => o.value == null).map((o) => o.label).firstOrNull ?? 'Select';
        return DropdownButtonFormField<dynamic>(
          key: ValueKey('${f.key}-$cur'),
          initialValue: cur,
          isExpanded: true,
          dropdownColor: C.surface2,
          hint: Text(nullLabel, style: const TextStyle(color: C.dim)),
          decoration: InputDecoration(labelText: f.required ? '${f.label} *' : f.label, helperText: f.help),
          items: [for (final o in f.options) DropdownMenuItem<dynamic>(value: o.value, child: Text(o.label, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => _val[f.key] = v),
          validator: f.required ? (v) => v == null ? 'Required' : null : null,
        );
      case FT.datetime:
        final v = _val[f.key];
        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _pickDate(f),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: f.required ? '${f.label} *' : f.label,
              helperText: f.help,
              suffixIcon: v != null && !f.required
                  ? IconButton(icon: const Icon(Icons.close_rounded, size: 20), onPressed: () => setState(() => _val[f.key] = null))
                  : const Icon(Icons.event_rounded, color: C.dim),
            ),
            child: Text(v == null ? 'Not set' : '${Fmt.date(v)}  ${Fmt.time(Fmt.parse(v)!)}', style: TextStyle(color: v == null ? C.dim : C.text)),
          ),
        );
    }
  }
}
