part of 'command_palette.dart';

/// The desktop palette distinguishes a running destination from an action
/// to create a new one. Keep distinct panes, IDs, explicit addresses and
/// transports. A saved host that has since changed is its own choice.
List<_Entry> _distinctDestinations(List<_Entry> shown) {
  final active = <String>{};
  final literals = <String>{};
  final recent = <String>{};
  final direct = <String>{};
  for (final e in shown) {
    if (e.again?.host case final h?) active.add(h.id);
    if (e.again?.literal case final label?) literals.add(label);
    if (e.kind == _Kind.recent && e.on != null) recent.add(e.on!.id);
    if (e.kind == _Kind.action && e.literal != null) direct.add(e.literal!);
  }
  return [
    for (final e in shown)
      if (switch (e.kind) {
        _Kind.host =>
          !active.contains(e.host!.id) && !recent.contains(e.host!.id),
        _Kind.recent =>
          !active.contains(e.on?.id) &&
              !literals.contains(e.literal) &&
              !direct.contains(e.literal),
        _Kind.action => !literals.contains(e.literal),
        _ => true,
      })
        e,
  ];
}

extension on _PaletteState {
  Map<OpenTab, List<_Entry>> _desktopSessions(
    TabsState state,
    Map<String, HostView> hosts,
  ) {
    final l = context.l10n;
    final home = widget.home;
    final tabs = ref.read(tabsProvider.notifier);
    final names = terminalNames(widget.window, state);
    final groups = <OpenTab, List<_Entry>>{};
    final numbers = {for (final (i, t) in state.tabs.indexed) t: i + 1};
    for (final (:tab, :pane, :connection) in openDestinations(state)) {
      final host = hosts[connection.hostId];
      final address = liveDestination(l, connection, host);
      final target = connection.target;
      final files = tab is SftpTab;
      final current =
          identical(state.current, tab) &&
          (tab is! SessionTab || identical(tab.panes.active, pane));
      final canRepeat =
          !files &&
          (host != null ? destinationOf(host) == address : target != null);
      final title = visibleName(
        names[connection] ?? tabTitle(widget.window, tab),
      );
      final row = _Entry(
        kind: _Kind.tab,
        title: title,
        sessionKind: files ? _SessionKind.files : _SessionKind.terminal,
        subtitle: address,
        words: host?.label ?? target?.label,
        icon: files ? Icons.folder_outlined : Icons.terminal,
        on: host,
        pill: current ? l.paletteHere : l.vigiaTabAt(numbers[tab]!),
        run: (alt) async {
          if (alt && canRepeat && host != null && overSsh(host)) {
            tabs.openSftp(hostId: host.id, label: host.label);
          } else {
            resumeDestination(home, connection);
          }
        },
        again: !canRepeat
            ? null
            : _Entry(
                kind: host != null ? _Kind.host : _Kind.action,
                title: l.vigiaNewTo(title),
                host: host,
                literal: target?.label,
                icon: Icons.add,
                run: (_) async {
                  if (host == null) {
                    tabs.openAddress(target!);
                    return;
                  }
                  final fresh = home.read(libraryProvider).host(host.id);
                  if (fresh != null && destinationOf(fresh) == address) {
                    tabs.openHost(fresh);
                  }
                },
              ),
      );
      final group = groups[tab] ??= [];
      if (current) {
        group.insert(0, row);
      } else {
        group.add(row);
      }
    }
    return groups;
  }

  String _intent(_Entry e) {
    final l = context.l10n;
    return switch (e.kind) {
      _Kind.tab when !e.session => l.vigiaOpenTab,
      _Kind.tab when e.sessionKind == _SessionKind.files => l.vigiaResumeFiles,
      _Kind.tab => l.vigiaResumeSession,
      _Kind.snippet ||
      _Kind.history => e.typeOnly ? l.vigiaInsertText : l.vigiaPaletteRun,
      _Kind.workspace => l.review,
      _Kind.action when e.literal == null => l.paletteDo,
      _ => l.connect,
    };
  }

  Widget _desktopPalette(List<_Entry> shown, int selected) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final current = selected < 0 ? null : shown[selected];
    final rows = <Widget>[];
    _Kind? previous;
    for (final (i, e) in shown.indexed) {
      if (e.kind != previous) {
        previous = e.kind;
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(
              OwSpace.s6,
              OwSpace.s6,
              OwSpace.s6,
              OwSpace.s3,
            ),
            child: SectionLabel(_heading(l, e.kind)),
          ),
        );
      }
      rows.add(
        KeyedSubtree(
          key: GlobalObjectKey(e),
          child: _paletteRow(e, i == selected),
        ),
      );
    }
    final field = Focus(
      onKeyEvent: (_, event) => _key(event, shown),
      child: TextField(
        key: const ValueKey('palette.query'),
        controller: _query,
        autofocus: true,
        style: TextStyle(fontSize: OwText.title, color: c.text),
        onChanged: _queryChanged,
        decoration: InputDecoration(
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          hintText: l.vigiaPalettePrompt,
          prefixIcon: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: VigiaIcon(Glyph.search, color: c.accentText),
          ),
        ),
      ),
    );
    final empty = Padding(
      padding: const EdgeInsets.all(OwSpace.s10),
      child: Column(
        children: [
          VigiaIcon(Glyph.search, color: c.textMuted, size: OwSpace.s14),
          const SizedBox(height: OwSpace.s5),
          Text(
            l.paletteNothing,
            style: TextStyle(
              fontSize: OwText.title,
              fontWeight: OwWeight.strong,
              color: c.text,
            ),
          ),
          const SizedBox(height: OwSpace.s2),
          Text(
            l.vigiaPaletteNoMatch,
            textAlign: TextAlign.center,
            style: TextStyle(color: c.textMuted),
          ),
        ],
      ),
    );
    return VigiaPaletteFrame(
      field: field,
      footer: (room) => _paletteHints(current, room),
      body: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(
          OwSpace.s4,
          0,
          OwSpace.s4,
          OwSpace.s4,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: 130 * scale),
          child: rows.isEmpty
              ? empty
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: rows,
                ),
        ),
      ),
    );
  }

  Widget _paletteHints(_Entry? current, double room) {
    final l = context.l10n;
    final c = context.ow.colors;
    final alt = isApple ? '⌥↩' : 'Alt+↩';
    Widget hint(String key, String label) => Padding(
      padding: const EdgeInsets.only(right: OwSpace.s8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KeyCap(key),
          const SizedBox(width: OwSpace.s3),
          Text(
            label,
            style: TextStyle(color: c.textMuted, fontSize: OwText.small),
          ),
        ],
      ),
    );
    final host =
        current?.again?.host ??
        current?.host ??
        (current?.kind == _Kind.recent ? current?.on : null);
    return SingleChildScrollView(
      primary: false,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(
        vertical: OwSpace.s5,
        horizontal: OwSpace.s8,
      ),
      child: Row(
        children: [
          if (current != null) ...[
            hint('↩', _intent(current)),
            if (current.again != null) hint('⇧↩', l.vigiaNewConnection),
            if (host != null && overSsh(host)) hint(alt, l.openSftp),
            if (current.kind == _Kind.history ||
                current.kind == _Kind.snippet && !current.typeOnly)
              hint(alt, l.paletteTypeOnly),
            if (current.kind == _Kind.history)
              hint(
                keysFor('⌘⌫', '${l.ctrlShiftPrefix}${l.keyBackspace}'),
                l.paletteForget,
              ),
          ],
          if (room >= 540 && !_query.text.trimLeft().startsWith('>'))
            hint('>', l.paletteOnlyActions),
          if (room >= 460 || current == null) hint('Esc', l.paletteClose),
        ],
      ),
    );
  }

  Widget _paletteRow(_Entry e, bool selected) {
    final c = context.ow.colors;
    final l = context.l10n;
    final host = e.host ?? e.on;
    final command = e.kind == _Kind.history || e.kind == _Kind.snippet;
    final label = visibleName(e.title);
    final detail = host != null && e.kind != _Kind.tab
        ? destinationOf(host)
        : e.subtitle;
    final env = host?.environment;
    final glyph = switch (e.kind) {
      _Kind.tab when e.session =>
        e.sessionKind == _SessionKind.files
            ? Glyph.folder
            : Glyph.squareTerminal,
      _Kind.tab => Glyph.panelsTopLeft,
      _Kind.history || _Kind.recent => Glyph.history,
      _Kind.workspace => Glyph.layoutGrid,
      _Kind.snippet => Glyph.terminal,
      _ => null,
    };
    final background = selected ? c.selected : c.raised;
    final extra = e.again;
    final badge = command || e.session ? _intent(e) : null;
    final info = e.kind == _Kind.host && host?.favorite != null
        ? null
        : e.pill ?? e.keys;
    final description = [
      ?badge,
      label,
      if (detail != null) visibleName(detail),
      ?env?.name,
      ?info,
    ].join(' · ');
    void take(_Entry chosen) => Navigator.pop(context, (chosen, false));
    return VigiaTile(
      key: ValueKey('palette.${e.kind.name}.${e.title}'),
      onTap: () => take(e),
      tooltip: description,
      selected: selected,
      color: background,
      padding: const EdgeInsets.symmetric(
        horizontal: OwSpace.s5,
        vertical: OwSpace.s4,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final space =
              box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
          final compact = space < 460;
          final secondary = TextStyle(
            color: c.textMuted,
            fontSize: OwText.small,
          );
          final caption = badge == null
              ? null
              : Text(
                  badge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.accentText,
                    fontSize: OwText.small,
                    fontWeight: OwWeight.strong,
                  ),
                );
          final tag = env == null
              ? null
              : EnvironmentName(env, plain: compact, background: background);
          final name = Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: e.kind == _Kind.history
                ? monoStyle(context, color: c.text)
                : TextStyle(
                    color: c.text,
                    fontWeight: detail == null
                        ? OwWeight.medium
                        : OwWeight.strong,
                  ),
          );
          final note = info == null
              ? null
              : Text(
                  visibleName(info),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: secondary,
                );
          return Row(
            children: [
              if (host != null && !e.session)
                HostPortrait(host, size: 34)
              else
                SizedBox(
                  width: OwSpace.s16,
                  child: Center(
                    child: glyph != null
                        ? VigiaIcon(
                            glyph,
                            color: selected ? c.accentText : c.textMuted,
                          )
                        : Icon(e.icon, color: c.textMuted, size: OwIcon.large),
                  ),
                ),
              const SizedBox(width: OwSpace.s5),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (compact) ...[
                      name,
                      ?tag,
                      ?caption,
                    ] else
                      Row(
                        children: [
                          Flexible(child: name),
                          if (tag != null) ...[
                            const SizedBox(width: OwSpace.s4),
                            Flexible(child: tag),
                          ],
                          if (note != null &&
                              (host != null || command || e.session)) ...[
                            const SizedBox(width: OwSpace.s4),
                            Flexible(child: note),
                          ],
                        ],
                      ),
                    if (detail != null) ...[
                      const SizedBox(height: OwSpace.s1),
                      VigiaDestination(
                        visibleName(detail),
                        style: monoStyle(
                          context,
                          size: OwText.small,
                          color: c.textMuted,
                        ),
                      ),
                    ],
                    if (compact && e.session && note != null) note,
                  ],
                ),
              ),
              if (!compact && caption != null) ...[
                const SizedBox(width: OwSpace.s4),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * .35),
                  child: caption,
                ),
              ],
              if (e.keys case final keys? when !compact && keys.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: OwSpace.s5),
                  child: KeyCap(keys),
                ),
              if (extra != null) ...[
                const SizedBox(width: OwSpace.s5),
                VigiaAction(
                  Glyph.plus,
                  extra.title,
                  key: ValueKey('vigia.another.${e.title}'),
                  onPressed: () => take(extra),
                  outlined: true,
                ),
              ] else if (host?.favorite != null && !e.session) ...[
                const SizedBox(width: OwSpace.s4),
                VigiaIcon(
                  Glyph.star,
                  color: c.warn,
                  filled: true,
                  size: OwIcon.small,
                  semanticLabel: l.favorite,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
