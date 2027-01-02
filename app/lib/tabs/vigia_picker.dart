part of 'pane_header.dart';

extension on _PanePickerState {
  /// Enter on an empty search repeats the source of the split. Moving an
  /// existing tab is a different operation, grouped and named separately.
  List<_Choice> _desktopChoices(
    String query,
    TerminalController? from,
    HostView? source,
    List<SessionTab> open,
    HostMatcher matches,
    Library library,
  ) {
    final tabs = ref.read(tabsProvider.notifier);
    final l = context.l10n;
    final same = query.isEmpty && from != null;
    final local = same && from.isLocal;
    final repeat = same && !local;
    final removed = repeat && from.hostId != null && source == null;
    // A stale choice must not fall through to an unrelated host or the
    // local shell, even between removing a host and rebuilding this list.
    void openSaved(HostView host) {
      if (!mounted) return;
      final live = ref.read(libraryProvider).host(host.id);
      if (live == null || destinationOf(live) != destinationOf(host)) return;
      tabs.fillPane(widget.tab, widget.pane, host: live);
    }

    Widget symbol(Glyph g) => SizedBox.square(
      dimension: OwSpace.s16,
      child: Center(child: VigiaIcon(g, color: context.ow.colors.accentText)),
    );
    return [
      if (local && Device.localTerminal)
        _Choice(
          section: l.vigiaRepeatSession,
          title: l.vigiaAnotherLocal,
          detail: l.vigiaLocalHost,
          lead: symbol(Glyph.squareTerminal),
          open: () => tabs.fillPane(widget.tab, widget.pane),
        ),
      if (repeat)
        _Choice(
          section: l.vigiaRepeatSession,
          title: visibleName(source?.label ?? from.label),
          detail: removed
              ? l.deletedHost
              : visibleName(
                  source == null ? from.target!.label : destinationOf(source),
                ),
          env: source?.environment,
          lead: source == null
              ? symbol(Glyph.server)
              : HostPortrait(source, size: OwSpace.s16),
          open: removed
              ? null
              : source != null
              ? () => openSaved(source)
              : () =>
                    tabs.fillPane(widget.tab, widget.pane, target: from.target),
        ),
      for (final tab in open)
        _Choice(
          section: l.vigiaMoveHere,
          title: visibleName(tabTitle(context, tab)),
          lead: symbol(Glyph.panelsTopLeft),
          detail: tab.controller == null
              ? null
              : visibleName(
                  liveDestination(
                    l,
                    tab.controller!,
                    tab.controller?.hostId == null
                        ? null
                        : library.host(tab.controller!.hostId!),
                  ),
                ),
          env: tab.controller?.hostId == null
              ? null
              : library.host(tab.controller!.hostId!)?.environment,
          open: () => tabs.bringTab(tab, widget.tab, widget.pane),
        ),
      if (!local &&
          Device.localTerminal &&
          matchScore(l.localTerminal, query) != null)
        _Choice(
          section: l.thisComputer,
          title: l.localTerminal,
          lead: symbol(Glyph.squareTerminal),
          open: () => tabs.fillPane(widget.tab, widget.pane),
        ),
      for (final h
          in (query.isEmpty ? library.hosts : matches.filter(library.hosts))
              .take(50))
        if (!repeat || h.id != source?.id)
          _Choice(
            section: l.vigiaNewConnection,
            title: visibleName(h.label),
            detail: visibleName(destinationOf(h)),
            lead: HostPortrait(h, size: OwSpace.s16),
            env: h.environment,
            open: () => openSaved(h),
          ),
    ];
  }

  Widget _desktopPicker(
    List<_Choice> choices,
    int at,
    Map<ShortcutActivator, VoidCallback> bindings,
  ) {
    final l = context.l10n;
    final c = context.ow.colors;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return ColoredBox(
      color: c.surface,
      child: CallbackShortcuts(
        bindings: bindings,
        child: LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxWidth / scale < 330;
            final short = box.maxHeight / scale < 190;
            final inset = short || compact ? OwSpace.s3 : OwSpace.s8;
            final tiny = box.maxHeight / scale < 86;
            final cap = (box.maxHeight - inset * 2).clamp(0.0, 492 * scale);
            final field = TextField(
              key: const ValueKey('pane.search'),
              controller: _query,
              focusNode: _search,
              autofocus: true,
              style: fieldTextStyle(context),
              decoration: InputDecoration(
                hintText: l.paneSearch,
                prefixIcon: compact
                    ? null
                    : Center(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: VigiaIcon(Glyph.search, color: c.textMuted),
                      ),
              ),
              onChanged: (_) => _highlight(0),
            );
            Widget row(int i) {
              final choice = choices[i];
              final selected = at == i;
              final title = Text(
                choice.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: OwWeight.strong,
                  color: choice.open == null ? c.textMuted : c.text,
                ),
              );
              final detail = choice.detail;
              final env = choice.env;
              final mark = env == null
                  ? null
                  : EnvironmentName(
                      env,
                      plain: compact,
                      background: selected ? c.selected : c.raised,
                    );
              return Focus(
                key: _rows[i],
                canRequestFocus: false,
                onFocusChange: (focused) {
                  if (focused) _highlight(i);
                },
                child: VigiaTile(
                  key: ValueKey('pane.choice.${choice.title}'),
                  onTap: choice.open,
                  selected: selected,
                  color: selected ? c.selected : null,
                  border: selected ? c.control : null,
                  tooltip: [
                    choice.section,
                    choice.title,
                    ?env?.name,
                    ?detail,
                  ].join(' · '),
                  padding: EdgeInsets.all(compact ? OwSpace.s3 : OwSpace.s5),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: OwSpace.s14),
                    child: Row(
                      children: [
                        if (!compact) ...[
                          choice.lead,
                          const SizedBox(width: OwSpace.s5),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (compact) ...[
                                title,
                                ?mark,
                              ] else
                                Row(
                                  children: [
                                    Flexible(child: title),
                                    if (mark != null) ...[
                                      const SizedBox(width: OwSpace.s4),
                                      Flexible(child: mark),
                                    ],
                                  ],
                                ),
                              if (detail != null) ...[
                                const SizedBox(height: OwSpace.s1),
                                VigiaDestination(
                                  detail,
                                  style: monoStyle(context),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (selected && choice.open != null && !compact) ...[
                          const SizedBox(width: OwSpace.s4),
                          const KeyCap('↩'),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            }

            // A fixed viewport keeps typing and arrow navigation stationary.
            final list = SingleChildScrollView(
              primary: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (tiny) field,
                  if (choices.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: OwSpace.s6),
                      child: Text(
                        l.noResults,
                        style: TextStyle(color: c.textMuted),
                      ),
                    ),
                  for (var i = 0; i < choices.length; i++) ...[
                    if (i == 0 || choices[i - 1].section != choices[i].section)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          OwSpace.s3,
                          OwSpace.s6,
                          OwSpace.s3,
                          OwSpace.s3,
                        ),
                        child: Text(
                          choices[i].section,
                          style: TextStyle(
                            fontSize: OwText.small,
                            color: c.textMuted,
                            fontWeight: OwWeight.medium,
                          ),
                        ),
                      ),
                    row(i),
                  ],
                ],
              ),
            );
            return Center(
              child: Padding(
                padding: EdgeInsets.all(inset),
                child: Container(
                  height: cap,
                  constraints: BoxConstraints(maxWidth: 456 * scale),
                  padding: EdgeInsets.all(inset),
                  decoration: BoxDecoration(
                    color: c.raised,
                    border: Border.all(color: c.border),
                    borderRadius: BorderRadius.circular(
                      context.ow.shape.radiusLarge,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!short) ...[
                        Text(
                          l.vigiaSplitTitle,
                          style: TextStyle(
                            fontSize: OwText.heading,
                            color: c.text,
                            fontWeight: OwWeight.strong,
                          ),
                        ),
                        const SizedBox(height: OwSpace.s6),
                      ],
                      if (!tiny) field,
                      Expanded(child: list),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
