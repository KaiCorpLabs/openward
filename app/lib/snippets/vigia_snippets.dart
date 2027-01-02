part of 'snippets_page.dart';

class _SnippetRow extends ConsumerWidget {
  const _SnippetRow({super.key, required this.snippet});
  final SnippetView snippet;

  /// Menu entries are snapshots of the actual recipients. Reordering tabs
  /// can't redirect a command. A replaced shell, closed pane or broadcast
  /// change invalidates the choice before the standard review starts.
  Future<void> _send(
    BuildContext context,
    WidgetRef ref,
    List<TerminalSendTarget> recipients,
  ) async {
    if (!context.mounted) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final root = Navigator.of(context, rootNavigator: true).context;
    void changed() => tellNotSent((l) => l.vigiaSnippetChanged);
    final first = recipients.first;
    if (!first.current) return changed();
    resumeDestination(ref, first.controller);
    await WidgetsBinding.instance.endOfFrame;
    if (!root.mounted) return;
    final now = snippetTargets(container);
    if (now.length != recipients.length ||
        now.isEmpty ||
        !identical(now.first, first.controller) ||
        recipients.any(
          (r) =>
              !r.current ||
              !r.controller.shellReady ||
              !now.contains(r.controller),
        )) {
      return changed();
    }
    await runSnippet(
      root,
      container,
      snippet,
      targets: snippetTargetsNow(root, container, now),
    );
  }

  List<PopupMenuEntry<VoidCallback>> _targets(
    BuildContext context,
    WidgetRef ref,
  ) {
    final l = context.l10n;
    final c = context.ow.colors;
    final tabs = ref.read(tabsProvider);
    final names = terminalNames(context, tabs);
    final library = ref.read(libraryProvider);
    final options = <PopupMenuEntry<VoidCallback>>[];
    for (final (index, tab) in tabs.tabs.indexed) {
      if (tab is! SessionTab) continue;
      for (final terminal in tab.panes.controllers) {
        final id = terminal.hostId;
        final host = id == null ? null : library.host(id);
        final address = liveDestination(l, terminal, host);
        final recipients = [
          TerminalSendTarget(terminal),
          for (final mirror in tab.panes.mirrorsOf(terminal))
            TerminalSendTarget(mirror),
        ];
        final canSend = recipients.every(
          (r) => r.current && r.controller.shellReady,
        );
        options.add(
          PopupMenuItem(
            enabled: canSend,
            key: ValueKey('vigia.target.${options.length}'),
            value: () => _send(context, ref, recipients),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: OwSpace.s4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${index + 1} · ${visibleName(names[terminal] ?? terminal.displayTitle)}',
                    style: const TextStyle(fontWeight: OwWeight.strong),
                  ),
                  Text(
                    visibleName(address),
                    style: monoStyle(
                      context,
                      color: c.textMuted,
                      size: OwText.small,
                    ),
                  ),
                  if (host?.environment case final env?)
                    EnvironmentName(env, plain: true),
                  if (recipients.length > 1)
                    Text(
                      l.runSnippetBroadcast(recipients.length),
                      style: TextStyle(color: c.warn, fontSize: OwText.small),
                    ),
                  if (!canSend)
                    Text(
                      connectionStateLabel(l, terminal),
                      style: TextStyle(
                        color: c.textMuted,
                        fontSize: OwText.small,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      }
    }
    return [
      ...options,
      if (options.isNotEmpty) const PopupMenuDivider(),
      PopupMenuItem(
        key: ValueKey('snippet.runOnHosts.${snippet.spec.label}'),
        value: () => showRunOnHosts(
          context,
          ProviderScope.containerOf(context, listen: false),
          snippet,
        ),
        child: Text(l.runOnHostsMenu),
      ),
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final spec = snippet.spec;
    final lines = spec.script.split('\n');
    final vars = snippet.variables;
    final type = spec.typeOnly;
    final mark = snippet.requiresReview;
    void edit() => showSnippetEditor(context, ref, snippet: snippet);
    return Padding(
      padding: const EdgeInsets.only(bottom: OwSpace.s4),
      child: LayoutBuilder(
        builder: (context, box) {
          final tight = box.maxWidth < heightForText(context, 480);
          final use = VigiaMenu<VoidCallback>(
            key: ValueKey('snippet.run.${spec.label}'),
            icon: type ? Glyph.cornerDownLeft : Glyph.arrowUpRight,
            tooltip: l.runIn,
            label: tight
                ? null
                : type
                ? l.vigiaInsertText
                : l.vigiaSendText,
            size: OwSpace.s18,
            items: (_) => _targets(context, ref),
            onSelected: (action) => action(),
          );
          return VigiaTile(
            key: ValueKey('snippet.${spec.label}'),
            padding: const EdgeInsets.symmetric(
              horizontal: OwSpace.s8,
              vertical: OwSpace.s7,
            ),
            color: c.raised,
            border: c.border,
            radius: ow.shape.radiusLarge,
            tooltip: l.editSnippet,
            onTap: edit,
            child: Row(
              children: [
                if (!tight) ...[
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(ow.shape.radius),
                    ),
                    child: VigiaIcon(
                      Glyph.squareTerminal,
                      color: c.accentText,
                      size: OwSpace.s10,
                    ),
                  ),
                  const SizedBox(width: OwSpace.s8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: OwSpace.s6,
                        runSpacing: OwSpace.s2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            visibleName(spec.label),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: OwWeight.strong,
                              fontSize: OwText.title,
                            ),
                          ),
                          Text(
                            type ? l.typeOnly : l.withEnter,
                            style: TextStyle(
                              color: mark ? c.warn : c.textMuted,
                              fontSize: OwText.small,
                            ),
                          ),
                          if (lines.length > 1)
                            Text(
                              l.linesCount(lines.length),
                              style: TextStyle(
                                color: c.textMuted,
                                fontSize: OwText.small,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: OwSpace.s3),
                      Text.rich(
                        highlightVariables(
                          context,
                          visibleName(lines.first),
                          monoStyle(context, color: c.accentText),
                        ),
                        maxLines: tight ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (vars.asked.isNotEmpty ||
                          vars.builtins.isNotEmpty) ...[
                        const SizedBox(height: OwSpace.s3),
                        VariableChips(vars),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: OwSpace.s4),
                if (tight)
                  use
                else
                  SizedBox(width: heightForText(context, 134), child: use),
                const SizedBox(width: OwSpace.s4),
                VigiaAction(Glyph.pencil, l.editSnippet, onPressed: edit),
              ],
            ),
          );
        },
      ),
    );
  }
}
