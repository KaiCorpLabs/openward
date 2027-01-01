// A snippet on several hosts at once: a new tab with a pane per host, each
// over the connection that is up already if there is one, the snippet run
// in each as its shell comes up. Each pane shows its host's result.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../hosts/host_actions.dart' show hostAddress;
import '../l10n/l10n.dart';
import '../src/rust/api/snippets.dart';
import '../src/rust/api/vault.dart';
import '../tabs/tabs.dart';
import '../terminal/visible_text.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart' show heightForText;
import 'snippets.dart';

/// At most this many panes in one tab.
const runOnHostsMax = 16;

/// Asks on which hosts (and the snippet's values), then runs it there.
Future<void> showRunOnHosts(
  BuildContext context,
  ProviderContainer container,
  SnippetView s,
) async {
  final picked = await showDialog<List<_ApprovedHost>>(
    context: context,
    useRootNavigator: true,
    builder: (_) => _HostsDialog(snippet: s),
  );
  if (picked == null) return;
  _runApprovedHosts(container, s, picked);
}

typedef _ApprovedHost = ({HostView host, String text});

/// Only the immutable commands displayed before the user approved them.
void _runApprovedHosts(
  ProviderContainer container,
  SnippetView s,
  List<_ApprovedHost> commands,
) {
  if (commands.isEmpty) return;
  final tabs = container.read(tabsProvider.notifier);
  final panes = <Pane>[];
  for (final command in commands.take(runOnHostsMax)) {
    final c = tabs.startSession(host: command.host, reuse: true);
    c.sendWhenUp = (text: command.text, enter: !s.spec.typeOnly);
    panes.add(Pane(c));
  }
  final root = gridOf(panes);
  tabs.addTabs([SessionTab.withPanes(Panes.of(root, active: panes.first))]);
}

/// `panes` as rows of the same height, of as many columns as rows (or
/// one more), all the same width.
PaneNode gridOf(List<Pane> panes) {
  final cols = math.sqrt(panes.length).ceil();
  PaneNode line(List<PaneNode> nodes, Axis axis) => nodes.length == 1
      ? nodes.single
      : PaneSplit(
          axis,
          nodes.first,
          line(nodes.sublist(1), axis),
          1 / nodes.length,
        );
  final rows = <PaneNode>[
    for (var i = 0; i < panes.length; i += cols)
      line(panes.sublist(i, math.min(i + cols, panes.length)), Axis.horizontal),
  ];
  return line(rows, Axis.vertical);
}

class _HostsDialog extends ConsumerStatefulWidget {
  const _HostsDialog({required this.snippet});

  final SnippetView snippet;

  @override
  ConsumerState<_HostsDialog> createState() => _HostsDialogState();
}

class _HostsDialogState extends ConsumerState<_HostsDialog> {
  final _filter = TextEditingController();
  final Set<String> _chosen = {};
  late final _values = snippetFields(widget.snippet);

  /// The commands on view to be approved, made once: what is sent is what
  /// was read. Null while the hosts are being chosen.
  List<_ApprovedHost>? _reviewing;

  @override
  void dispose() {
    _filter.dispose();
    for (final c in _values.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// The hosts a snippet can go to: those reached over a network, where the
  /// shell is ready as soon as they are connected.
  List<HostView> get _hosts {
    final library = ref.watch(libraryProvider);
    String group(HostView h) =>
        h.groupId == null ? '' : library.group(h.groupId!)?.name ?? '';
    return [
      for (final h in library.hosts)
        if (h.protocol != ProtocolKind.serial && !startsAtLogin(h)) h,
    ]..sort((a, b) {
      final g = group(a).toLowerCase().compareTo(group(b).toLowerCase());
      return g != 0
          ? g
          : a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
  }

  bool _matches(HostView h) {
    final f = _filter.text.trim().toLowerCase();
    if (f.isEmpty) return true;
    final library = ref.read(libraryProvider);
    final group = h.groupId == null
        ? ''
        : library.group(h.groupId!)?.name ?? '';
    return h.label.toLowerCase().contains(f) ||
        h.address.toLowerCase().contains(f) ||
        group.toLowerCase().contains(f) ||
        h.tags.any((t) => t.toLowerCase().contains(f));
  }

  void _review(List<HostView> chosen) {
    final values = snippetValues(_values);
    setState(
      () => _reviewing = [
        for (final h in chosen)
          (
            host: h,
            text: renderSnippet(
              script: widget.snippet.spec.script,
              values: [
                for (final e in {...builtinValuesForHost(h), ...values}.entries)
                  SnippetValue(name: e.key, value: e.value),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final hosts = _hosts;
    final chosen = hosts.where((h) => _chosen.contains(h.id)).toList();
    final tooMany = chosen.length > runOnHostsMax;
    final reviewing = _reviewing;
    return AlertDialog(
      title: Text(l.runOnHostsTitle(visibleName(widget.snippet.spec.label))),
      content: SizedBox(
        width: 520,
        // The same in both steps: the buttons stay where they are.
        height: 560,
        child: reviewing == null
            ? _choose(context, hosts, tooMany: tooMany)
            : _commands(context, reviewing),
      ),
      actions: reviewing == null
          ? [
              OutlinedButton(
                key: const ValueKey('runOnHosts.cancel'),
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l.cancel),
              ),
              FilledButton(
                key: const ValueKey('runOnHosts.review'),
                onPressed: chosen.isEmpty || tooMany
                    ? null
                    : () => _review(chosen),
                child: Text(l.review),
              ),
            ]
          : [
              OutlinedButton(
                key: const ValueKey('runOnHosts.back'),
                // Not the one that runs: Enter held down on «Review» would
                // approve what nobody read.
                autofocus: true,
                onPressed: () => setState(() => _reviewing = null),
                child: Text(l.back),
              ),
              FilledButton(
                key: const ValueKey('runOnHosts.run'),
                onPressed: () => Navigator.of(context).pop(reviewing),
                child: Text(l.runOnHostsAction(reviewing.length)),
              ),
            ],
    );
  }

  /// The values, the filter and the hosts, which scroll together: many
  /// variables leave the hosts their room. The filter stays on top of them.
  Widget _choose(
    BuildContext context,
    List<HostView> hosts, {
    required bool tooMany,
  }) {
    final l = context.l10n;
    final c = context.ow.colors;
    final library = ref.watch(libraryProvider);
    final shown = hosts.where(_matches).toList();
    final note = TextStyle(fontSize: OwText.small, color: c.textMuted);
    final filter = TextField(
      key: const ValueKey('runOnHosts.filter'),
      controller: _filter,
      autofocus: _values.isEmpty,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search, size: OwIcon.large),
        hintText: l.runOnHostsFilter,
      ),
    );
    final all = TextButton(
      key: const ValueKey('runOnHosts.all'),
      onPressed: shown.isEmpty
          ? null
          : () => setState(() => _chosen.addAll(shown.map((h) => h.id))),
      child: Text(l.runOnHostsAll),
    );
    final none = TextButton(
      onPressed: _chosen.isEmpty ? null : () => setState(_chosen.clear),
      child: Text(l.runOnHostsNone),
    );
    final top = ColoredBox(
      color: c.raised,
      child: Padding(
        padding: const EdgeInsets.only(bottom: OwSpace.s2),
        child: LayoutBuilder(
          builder: (context, box) => box.maxWidth < heightForText(context, 400)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    filter,
                    Wrap(alignment: WrapAlignment.end, children: [all, none]),
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: filter),
                    const SizedBox(width: OwSpace.s3),
                    all,
                    none,
                  ],
                ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: CustomScrollView(
            key: const ValueKey('runOnHosts.choose'),
            slivers: [
              SliverList.list(
                children: [
                  for (final (i, MapEntry(key: name, value: field))
                      in _values.entries.indexed)
                    Padding(
                      // Above the first, its label would be cut.
                      padding: EdgeInsets.only(
                        top: i == 0 ? OwSpace.s3 : 0,
                        bottom: OwSpace.s4,
                      ),
                      child: TextField(
                        key: ValueKey('runOnHosts.value.$name'),
                        controller: field,
                        autofocus: i == 0,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(labelText: name),
                      ),
                    ),
                ],
              ),
              // In a low window it would leave the hosts no room.
              if (MediaQuery.sizeOf(context).height <
                  heightForText(context, 560))
                SliverToBoxAdapter(child: top)
              else
                PinnedHeaderSliver(child: top),
              SliverToBoxAdapter(child: Text(l.runOnHostsNote, style: note)),
              if (library.hosts.any(startsAtLogin))
                SliverToBoxAdapter(
                  child: Text(
                    l.runOnHostsTelnet,
                    key: const ValueKey('runOnHosts.telnet'),
                    style: note,
                  ),
                ),
              SliverList.builder(
                itemCount: shown.length,
                itemBuilder: (context, i) {
                  final h = shown[i];
                  return CheckboxListTile(
                    key: ValueKey('runOnHosts.host.${h.label}'),
                    dense: true,
                    value: _chosen.contains(h.id),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(visibleName(h.label)),
                    subtitle: Text(
                      visibleName(
                        [
                          hostAddress(h),
                          if (h.groupId != null)
                            ?library.group(h.groupId!)?.name,
                        ].join(' · '),
                      ),
                    ),
                    onChanged: (v) => setState(
                      () =>
                          v == true ? _chosen.add(h.id) : _chosen.remove(h.id),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        if (tooMany)
          Semantics(
            liveRegion: true,
            child: Text(
              l.runOnHostsMax(runOnHostsMax),
              style: TextStyle(fontSize: OwText.small, color: c.warn),
            ),
          ),
      ],
    );
  }

  /// What each host gets, to read before it is sent.
  Widget _commands(BuildContext context, List<_ApprovedHost> commands) {
    final l = context.l10n;
    return SingleChildScrollView(
      key: const ValueKey('runOnHosts.commands'),
      // The keys that scroll a page reach it from the buttons.
      primary: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l.snippetReviewHelp),
          for (final command in commands)
            snippetCommandPreview(
              context,
              SnippetCommand(
                destination:
                    '${command.host.label} · ${hostAddress(command.host)}',
                text: command.text,
              ),
            ),
          Text(
            widget.snippet.spec.typeOnly
                ? l.snippetTypeOnlyNote
                : l.snippetWithEnter,
          ),
        ],
      ),
    );
  }
}
