import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import 'form.dart';
import 'ui.dart';

typedef Row_ = Map<String, dynamic>;

class RowCtx {
  RowCtx(this.api, this.reload);
  final AdminApi api;
  final Future<void> Function() reload;
}

/// A custom add/edit screen. [row] is null when creating. Returns the data to save, or a deletion.
typedef EditorFn = Future<FormResult?> Function(BuildContext context, AdminApi api, Row_? row, Future<void> Function()? onDelete);

class FilterSpec {
  const FilterSpec(this.label, this.test);
  final String label;
  final bool Function(Row_) test;
}

/// A searchable, filterable list with add / edit / delete driven by form field definitions.
class ResourcePage extends StatefulWidget {
  const ResourcePage({
    super.key,
    required this.listPath,
    required this.crudPath,
    required this.rowBuilder,
    required this.fields,
    this.title,
    this.actions,
    this.idKey = 'id',
    this.itemName = 'item',
    this.search,
    this.filters = const [],
    this.toForm,
    this.beforeSave,
    this.createDefaults = const {},
    this.emptyIcon = Icons.inbox_rounded,
    this.emptyTitle = 'Nothing here yet',
    this.deleteMessage = 'This cannot be undone.',
    this.canAdd = true,
    this.editor,
  });

  final String? title; // null = no app bar (used inside tabs)
  final List<Widget>? actions;
  final String listPath;
  final String crudPath;
  final String idKey;
  final String itemName;
  final Widget Function(BuildContext, Row_, RowCtx) rowBuilder;
  final FutureOr<List<F>> Function(AdminApi api) fields;
  final String Function(Row_)? search;
  final List<FilterSpec> filters;
  final Row_ Function(Row_)? toForm;
  final Row_ Function(Row_ data, bool isCreate)? beforeSave;
  final Row_ createDefaults;
  final IconData emptyIcon;
  final String emptyTitle;
  final String deleteMessage;
  final bool canAdd;
  final EditorFn? editor;

  @override
  State<ResourcePage> createState() => _ResourcePageState();
}

class _ResourcePageState extends State<ResourcePage> {
  List<Row_>? _items;
  String? _error;
  bool _loading = true;
  String _q = '';
  int _filter = 0;

  AdminApi get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final items = await _api.list(widget.listPath);
      if (!mounted) return;
      setState(() {
        _items = items;
        _error = null;
        _loading = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  String get _cap => widget.itemName.isEmpty ? '' : widget.itemName[0].toUpperCase() + widget.itemName.substring(1);

  Future<void> _add() async {
    try {
      FormResult? r;
      if (widget.editor != null) {
        r = await widget.editor!(context, _api, null, null);
      } else {
        final fields = await widget.fields(_api);
        if (!mounted) return;
        r = await showForm(context, title: 'Add ${widget.itemName}', fields: fields, values: widget.createDefaults, isCreate: true, submitLabel: 'Create');
      }
      if (r?.data == null || !mounted) return;
      final data = widget.beforeSave?.call(Map.of(r!.data!), true) ?? r!.data!;
      await _api.post(widget.crudPath, data);
      if (mounted) toast(context, '$_cap created');
      await _load(silent: true);
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _edit(Row_ row) async {
    try {
      final id = row[widget.idKey];
      Future<void> onDelete() => _api.delete('${widget.crudPath}/$id');
      FormResult? r;
      if (widget.editor != null) {
        r = await widget.editor!(context, _api, row, onDelete);
      } else {
        final fields = await widget.fields(_api);
        if (!mounted) return;
        r = await showForm(
          context,
          title: 'Edit ${widget.itemName}',
          fields: fields,
          values: widget.toForm?.call(row) ?? row,
          deleteMessage: widget.deleteMessage,
          onDelete: onDelete,
        );
      }
      if (r == null || !mounted) return;
      if (r.deleted) {
        toast(context, '$_cap deleted');
        await _load(silent: true);
        return;
      }
      final data = widget.beforeSave?.call(Map.of(r.data!), false) ?? r.data!;
      await _api.patch('${widget.crudPath}/$id', data);
      if (mounted) toast(context, '$_cap saved');
      await _load(silent: true);
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  List<Row_> get _visible {
    var l = _items ?? const <Row_>[];
    if (_filter > 0) l = l.where(widget.filters[_filter - 1].test).toList();
    if (_q.isNotEmpty && widget.search != null) {
      final q = _q.toLowerCase();
      l = l.where((r) => widget.search!(r).toLowerCase().contains(q)).toList();
    }
    return l;
  }

  @override
  Widget build(BuildContext context) {
    final fab = widget.canAdd
        ? FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add_rounded), label: Text('Add ${widget.itemName}'))
        : null;
    final body = _body();
    if (widget.title == null) return Scaffold(backgroundColor: Colors.transparent, floatingActionButton: fab, body: body);
    return PageFrame(title: widget.title!, actions: widget.actions, fab: fab, body: body);
  }

  Widget _body() {
    if (_loading && _items == null) return const Center(child: CircularProgressIndicator());
    if (_error != null && _items == null) return ErrorState(message: _error!, onRetry: _load);
    final list = _visible;
    final labels = [
      'All (${_items!.length})',
      for (final f in widget.filters) '${f.label} (${_items!.where(f.test).length})',
    ];
    return Constrained(
      child: Column(children: [
        if (widget.search != null)
          Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 10), child: SearchBox(hint: 'Search ${widget.itemName}s', onChanged: (v) => setState(() => _q = v.trim()))),
        if (widget.filters.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: FilterChips(labels: labels, selected: _filter, onSelected: (i) => setState(() => _filter = i)),
          ),
        Expanded(
          child: RefreshIndicator(
            color: C.accent,
            onRefresh: () => _load(silent: true),
            child: list.isEmpty
                ? ListView(children: [
                    const SizedBox(height: 60),
                    EmptyState(icon: widget.emptyIcon, title: _q.isNotEmpty || _filter > 0 ? 'No matches found' : widget.emptyTitle, subtitle: widget.canAdd && _q.isEmpty && _filter == 0 ? 'Tap “Add ${widget.itemName}” to create one.' : null),
                  ])
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                    itemCount: list.length,
                    itemBuilder: (ctx, i) => Panel(
                      margin: const EdgeInsets.only(bottom: 10),
                      onTap: () => _edit(list[i]),
                      child: widget.rowBuilder(ctx, list[i], RowCtx(_api, () => _load(silent: true))),
                    ),
                  ),
          ),
        ),
      ]),
    );
  }
}
