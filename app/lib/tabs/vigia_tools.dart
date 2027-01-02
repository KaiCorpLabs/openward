part of 'vigia_terminal.dart';

class _TerminalTools extends ConsumerStatefulWidget {
  const _TerminalTools({
    super.key,
    required this.controller,
    this.detached = false,
  });
  final TerminalController controller;
  final bool detached;

  @override
  ConsumerState<_TerminalTools> createState() => _TerminalToolsState();
}

/// This surface always requests a paste. Snippets and history retain the
/// existing origin checks, shell generation, multi-pane review, and errors.
class _TerminalToolsState extends ConsumerState<_TerminalTools> {
  bool _history = false;
  bool _inserting = false;

  Future<void> _insert({SnippetView? snippet, HistoryEntry? entry}) async {
    final c = widget.controller;
    final container = ProviderScope.containerOf(context, listen: false);
    if (_inserting ||
        !_canInsert(c) ||
        !identical(container.read(tabsProvider).currentSession, c)) {
      return;
    }
    _inserting = true;
    try {
      if (snippet != null) {
        await runSnippet(context, container, snippet, typeOnly: true);
      } else if (entry != null) {
        await replayHistory(context, container, entry, typeOnly: true);
      }
    } finally {
      _inserting = false;
    }
    if (mounted &&
        widget.detached &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final colors = ow.colors;
    final l = context.l10n;
    final c = widget.controller;
    final id = c.hostId;
    final host = id == null
        ? null
        : ref.watch(libraryProvider.select((s) => s.host(id)));
    final front = ref.watch(tabsProvider.select((s) => s.currentSession));
    final snippets = ref.watch(snippetsProvider);
    final keep = ref.watch(settingsProvider.select((s) => s.commandHistory));
    final where = historyPlace(c);
    final binding = historyBinding(c);
    final recent = _history && keep
        ? ref
              .watch(historyProvider)
              .where(
                (entry) =>
                    entry.where == where &&
                    (entry.binding == null || entry.binding == binding),
              )
              .toList()
        : const <HistoryEntry>[];

    void manage() {
      ref.read(tabsProvider.notifier).openPage(PageKind.snippets);
      if (widget.detached) Navigator.pop(context);
    }

    void settings() {
      openSettings(ref, SettingsSection.terminal);
      if (widget.detached) Navigator.pop(context);
    }

    Widget choice(bool history, String label) => Expanded(
      child: VigiaTile(
        key: ValueKey('vigia.tools.${history ? "history" : "snippets"}'),
        onTap: () => setState(() => _history = history),
        selected: _history == history,
        color: _history == history ? colors.raised : colors.sunken,
        padding: const EdgeInsets.symmetric(
          horizontal: OwSpace.s2,
          vertical: OwSpace.s4,
        ),
        child: Center(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: OwText.body,
              color: _history == history ? colors.text : colors.textMuted,
              fontWeight: _history == history
                  ? OwWeight.strong
                  : OwWeight.medium,
            ),
          ),
        ),
      ),
    );

    return Material(
      color: colors.window,
      child: Container(
        key: const ValueKey('vigia.tools'),
        decoration: BoxDecoration(
          border: widget.detached
              ? null
              : Border(left: BorderSide(color: colors.border)),
        ),
        child: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final ready = identical(front, c) && _canInsert(c);
            final empty = _history ? recent.isEmpty : snippets.isEmpty;
            final hint = !ready
                ? l.vigiaToolsWait
                : _history
                ? (keep ? l.vigiaHistoryEmpty : l.vigiaHistoryOff)
                : l.vigiaNoSnippetBody;
            Widget row(int i) {
              final command = _history
                  ? recent[i].command
                  : snippets[i].spec.script;
              final review = _history
                  ? !historyIsOwnHere(recent[i], where, binding) ||
                        hasHidden(command, lines: false)
                  : snippets[i].requiresReview ||
                        snippets[i].variables.asked.isNotEmpty ||
                        snippets[i].variables.builtins.isNotEmpty ||
                        hasHidden(command, lines: false);
              final title = _history
                  ? null
                  : visibleName(snippets[i].spec.label);
              final shown = visibleName(command);
              final action = review ? l.vigiaReview : l.vigiaInsert;
              return Container(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: colors.border)),
                ),
                child: VigiaTile(
                  key: ValueKey('vigia.${_history ? "history" : "snippet"}.$i'),
                  onTap: () => _history
                      ? _insert(entry: recent[i])
                      : _insert(snippet: snippets[i]),
                  tooltip: action,
                  padding: const EdgeInsets.symmetric(
                    horizontal: OwSpace.s4,
                    vertical: OwSpace.s7,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (title != null) ...[
                              Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: OwText.lead,
                                  color: colors.text,
                                  fontWeight: OwWeight.medium,
                                ),
                              ),
                              const SizedBox(height: OwSpace.s2),
                            ],
                            Text(
                              shown,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: monoStyle(
                                context,
                                size: OwText.small,
                                color: colors.accentText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_history)
                        VigiaAction(
                          Glyph.x,
                          l.paletteForget,
                          iconSize: OwIcon.small,
                          onPressed: () => ref
                              .read(historyProvider.notifier)
                              .remove(recent[i]),
                        ),
                      const SizedBox(width: OwSpace.s3),
                      Semantics(
                        label: action,
                        child: VigiaIcon(
                          review ? Glyph.shieldCheck : Glyph.cornerDownLeft,
                          size: OwIcon.normal,
                          color: review ? colors.warn : colors.textSubtle,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }

            return LayoutBuilder(
              builder: (context, box) {
                final roomy =
                    box.maxHeight / MediaQuery.textScalerOf(context).scale(1) >=
                    425;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.detached)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: OwSpace.s6,
                          vertical: OwSpace.s3,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                l.vigiaToolsTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: OwText.title,
                                  color: colors.text,
                                  fontWeight: OwWeight.strong,
                                ),
                              ),
                            ),
                            VigiaAction(
                              Glyph.x,
                              l.close,
                              onPressed: () => Navigator.pop(context),
                            ),
                          ],
                        ),
                      ),
                    if (roomy)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          OwSpace.s8,
                          OwSpace.s8,
                          OwSpace.s8,
                          0,
                        ),
                        child: _ToolCover(controller: c, host: host),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        OwSpace.s8,
                        OwSpace.s9,
                        OwSpace.s8,
                        OwSpace.s2,
                      ),
                      child: VigiaSegments(
                        children: [
                          choice(false, l.snippets),
                          choice(true, l.vigiaShortHistory),
                        ],
                      ),
                    ),
                    Expanded(
                      child: !ready || empty
                          ? SingleChildScrollView(
                              padding: const EdgeInsets.symmetric(
                                horizontal: OwSpace.s10,
                                vertical: OwSpace.s12,
                              ),
                              child: Column(
                                children: [
                                  VigiaIcon(
                                    _history
                                        ? Glyph.history
                                        : Glyph.squareTerminal,
                                    color: colors.textSubtle,
                                    size: OwSpace.s12,
                                  ),
                                  const SizedBox(height: OwSpace.s6),
                                  if (ready) ...[
                                    Text(
                                      _history
                                          ? l.vigiaNoHistory
                                          : l.noSnippets,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: colors.text,
                                        fontWeight: OwWeight.strong,
                                      ),
                                    ),
                                    const SizedBox(height: OwSpace.s4),
                                  ],
                                  Text(
                                    hint,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: colors.textMuted,
                                      height: 1.45,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : ListView.builder(
                              key: ValueKey(_history),
                              padding: const EdgeInsets.symmetric(
                                horizontal: OwSpace.s8,
                              ),
                              itemCount:
                                  (_history ? recent.length : snippets.length) +
                                  1,
                              itemBuilder: (context, i) {
                                if (i <
                                    (_history
                                        ? recent.length
                                        : snippets.length)) {
                                  return row(i);
                                }
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: OwSpace.s4,
                                    vertical: OwSpace.s8,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      VigiaIcon(
                                        Glyph.terminal,
                                        color: colors.textSubtle,
                                        size: OwIcon.normal,
                                      ),
                                      const SizedBox(width: OwSpace.s3),
                                      Expanded(
                                        child: Text(
                                          l.vigiaInsertOnly,
                                          style: TextStyle(
                                            fontSize: OwText.small,
                                            color: colors.textSubtle,
                                            height: 1.4,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                    Divider(height: 1, color: colors.border),
                    Padding(
                      padding: const EdgeInsets.all(OwSpace.s6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: VigiaButton(
                                _history
                                    ? l.vigiaSettingsTerminal
                                    : l.vigiaManage,
                                key: const ValueKey('vigia.tools.manage'),
                                icon: _history
                                    ? Glyph.settings2
                                    : Glyph.squareTerminal,
                                small: true,
                                tone: VigiaTone.link,
                                onPressed: _history ? settings : manage,
                              ),
                            ),
                          ),
                          if (!_history)
                            VigiaAction(
                              Glyph.plus,
                              l.newSnippet,
                              outlined: true,
                              key: const ValueKey('vigia.tools.new'),
                              onPressed: () => showSnippetEditor(context, ref),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _ToolCover extends StatelessWidget {
  const _ToolCover({required this.controller, required this.host});
  final TerminalController controller;
  final HostView? host;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = controller;
    final l = context.l10n;
    final protocol = c.isLocal
        ? l.localShell
        : switch (c.connected?.protocol ??
              host?.protocol ??
              c.target?.protocol) {
            ProtocolKind.ssh => c.connected?.mosh == true ? 'Mosh' : 'SSH',
            ProtocolKind.serial => l.protocolSerial,
            ProtocolKind.telnet => 'Telnet',
            null => '',
          };
    final status = '$protocol · ${connectionStateLabel(l, c)}';
    final hostId = host?.id;
    return ClipRRect(
      borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      child: AspectRatio(
        aspectRatio: 2.06,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (host != null)
              HostLandscape(host!)
            else
              const LandscapeImage(Landscape.ice),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [.32, 1],
                  colors: [
                    VigiaArt.night.withValues(alpha: .02),
                    VigiaArt.night,
                  ],
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomLeft,
              child: ColoredBox(
                color: VigiaArt.night.withValues(alpha: .84),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    OwSpace.s7,
                    OwSpace.s2,
                    OwSpace.s3,
                    OwSpace.s2,
                  ),
                  child: Row(
                    children: [
                      StatusDot(desktopStatus(c)),
                      const SizedBox(width: OwSpace.s4),
                      Expanded(
                        child: Text(
                          status,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: VigiaArt.snow,
                            fontSize: OwText.body,
                            fontWeight: OwWeight.medium,
                          ),
                        ),
                      ),
                      if (c.connected != null || hostId != null)
                        VigiaAction(
                          Glyph.info,
                          l.vigiaConnectionInfo,
                          color: VigiaArt.snow,
                          onPressed: () => c.connected != null
                              ? showConnectionInfo(context, c)
                              : showHostInspector(context, hostId!),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
