part of 'hosts_page.dart';

enum _HostOrder { library, name, reverseName, recent, environment }

extension _DesktopHosts on _HostsPageState {
  int _compareHosts(HostView a, HostView b) {
    final name = a.label.toLowerCase().compareTo(b.label.toLowerCase());
    final by = switch (_order) {
      _HostOrder.library => 0,
      _HostOrder.name => name,
      _HostOrder.reverseName => -name,
      _HostOrder.recent => (_lastSeen[b.id] ?? 0).compareTo(
        _lastSeen[a.id] ?? 0,
      ),
      _HostOrder.environment => (a.environment?.name ?? '').compareTo(
        b.environment?.name ?? '',
      ),
    };
    if (by != 0) return by;
    return name == 0 ? a.id.compareTo(b.id) : name;
  }

  Widget _desktopHosts(
    BuildContext context,
    Library library,
    List<TerminalController> sessions,
    HostActions actions,
  ) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final empty = library.hosts.isEmpty && library.groups.isEmpty;
    final sections = _sections(library);
    final results = sections.expand((s) => s.hosts);
    final selected =
        results.where((h) => h.id == _selected).firstOrNull ??
        results.firstOrNull;
    final scale = MediaQuery.textScalerOf(context).scale(1);

    return Material(
      color: c.surface,
      child: LayoutBuilder(
        builder: (context, box) {
          final pad = vigiaPagePadding(box.maxWidth);
          final width = box.maxWidth - pad.horizontal;
          final narrow = width / scale < 620;
          final canDock = width >= 804 && width / scale >= 680;
          final docked = canDock && _inspect && selected != null;
          final panel = (width * .326).clamp(285.0, 372.0);
          final short = (box.maxHeight - pad.vertical) / scale < 390;

          Widget top() {
            final controls = Wrap(
              spacing: OwSpace.s5,
              runSpacing: OwSpace.s3,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                VigiaMenu<VoidCallback>(
                  icon: Glyph.ellipsis,
                  tooltip: l.moreActions,
                  outlined: false,
                  size: OwSpace.s16,
                  items: (_) => [
                    actions.item(l.newGroup, () => actions.editGroup()),
                    actions.item(
                      l.localTerminal,
                      ref.read(tabsProvider.notifier).openLocal,
                    ),
                    if (_filters.active)
                      actions.item(
                        l.clearFilter,
                        () => _change(_filters.clear),
                      ),
                  ],
                  onSelected: (run) => run(),
                ),
                if (narrow)
                  VigiaAction(
                    Glyph.fileUp,
                    l.importEllipsis,
                    key: const ValueKey('hosts.import'),
                    outlined: true,
                    size: 40,
                    onPressed: actions.import,
                  )
                else
                  VigiaButton(
                    l.vigiaImport,
                    key: const ValueKey('hosts.import'),
                    icon: Glyph.fileUp,
                    onPressed: actions.import,
                  ),
                VigiaButton(
                  l.newHost,
                  key: const ValueKey('hosts.new'),
                  icon: Glyph.plus,
                  tone: VigiaTone.primary,
                  tooltip: withKeys(l.newHost, AppShortcut.newHost.label(l)),
                  onPressed: () => actions.editHost(),
                ),
              ],
            );
            if (!short) return VigiaHeading(l.hosts, action: controls);
            return Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: OwSpace.s7,
              runSpacing: OwSpace.s4,
              children: [VigiaHeading(l.hosts, section: true), controls],
            );
          }

          Widget content() => LayoutBuilder(
            builder: (context, area) {
              final columns = HostColumns(
                area.maxWidth,
                hasEnvironment: library.hosts.any((h) => h.environment != null),
                hasSystem: library.hosts.any(
                  (h) => systemKnown(h.system?.code),
                ),
              );
              final filters = [
                _toolbar(
                  context,
                  library,
                  area.maxWidth,
                  canDock: canDock,
                  selected: selected,
                ),
                const SizedBox(height: OwSpace.s7),
                _scope(context, library, area.maxWidth),
                const SizedBox(height: OwSpace.s4),
              ];
              final scrollTop =
                  short ||
                  area.maxHeight / scale < 206 ||
                  _filters.tags.length + _filters.systems.length > 2;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!scrollTop) ...filters,
                  Expanded(
                    key: const ValueKey('hosts.list'),
                    child: RowsFocus(
                      child: _list(
                        context,
                        sections,
                        columns,
                        sessions,
                        _lastSeen,
                        actions,
                        showLoose: sections.any((s) => s.group != null),
                        top: scrollTop ? filters : const [],
                        inspectedId: selected?.id,
                        docked: docked,
                      ),
                    ),
                  ),
                ],
              );
            },
          );

          // Jump to the actions of the selected host without traversing
          // the rest of a potentially very large library and changing it.
          void switchPane() {
            if (selected == null) return;
            if (!docked) {
              unawaited(showHostInspector(context, selected.id));
              return;
            }
            if (_panel.hasFocus) {
              final target = _nodes[selected.id];
              if (target?.context?.mounted ?? false) {
                target!.requestFocus();
                revealRow(target.context!);
              } else {
                _toList();
              }
            } else {
              _firstDetail.requestFocus();
            }
          }

          return CallbackShortcuts(
            bindings: {
              if (selected != null) ...{
                const SingleActivator(
                  LogicalKeyboardKey.f6,
                  includeRepeats: false,
                ): switchPane,
                const SingleActivator(
                  LogicalKeyboardKey.f6,
                  shift: true,
                  includeRepeats: false,
                ): switchPane,
              },
            },
            child: Padding(
              padding: pad,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  top(),
                  SizedBox(height: short ? OwSpace.s4 : OwSpace.s12),
                  Expanded(
                    child: empty
                        ? Center(
                            child: SingleChildScrollView(
                              child: _emptyDesktop(context, actions),
                            ),
                          )
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: FocusTraversalGroup(child: content()),
                              ),
                              if (docked) ...[
                                const SizedBox(width: OwSpace.s12),
                                SizedBox(
                                  width: panel,
                                  child: Align(
                                    alignment: Alignment.topCenter,
                                    child: FocusTraversalGroup(
                                      child: Focus(
                                        focusNode: _panel,
                                        canRequestFocus: false,
                                        skipTraversal: true,
                                        includeSemantics: false,
                                        child: HostInspector(
                                          id: selected.id,
                                          firstDetail: _firstDetail,
                                          onHide: () =>
                                              _change(() => _inspect = false),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _emptyDesktop(BuildContext context, HostActions actions) {
    final l = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Wolf(WolfPose.calm),
        const SizedBox(height: OwSpace.s10),
        Text(
          l.noHostsTitle,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: OwText.display,
            fontWeight: OwWeight.strong,
          ),
        ),
        const SizedBox(height: OwSpace.s4),
        Text(
          l.noHostsBody,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.ow.colors.textMuted),
        ),
        const SizedBox(height: OwSpace.s10),
        Wrap(
          spacing: OwSpace.s4,
          runSpacing: OwSpace.s4,
          children: [
            VigiaButton(
              l.newHost,
              tone: VigiaTone.primary,
              icon: Glyph.plus,
              onPressed: () => actions.editHost(),
            ),
            VigiaButton(
              l.newGroup,
              icon: Glyph.folderPlus,
              onPressed: () => actions.editGroup(),
            ),
            VigiaButton(
              l.vigiaImport,
              icon: Glyph.fileUp,
              onPressed: actions.import,
            ),
          ],
        ),
      ],
    );
  }

  Widget _toolbar(
    BuildContext context,
    Library library,
    double width, {
    required bool canDock,
    HostView? selected,
  }) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final environments = <String, EnvironmentView>{};
    final tags = <String, int>{};
    final systems = <String>{};
    for (final h in library.hosts) {
      if (h.environment case final e?) environments[e.name] = e;
      for (final tag in h.tags) {
        tags[tag] = (tags[tag] ?? 0) + 1;
      }
      systems.add(hostSystemKey(h));
    }
    final filtering =
        _filters.env != null ||
        _filters.systems.isNotEmpty ||
        _filters.tags.isNotEmpty;
    final showDetails = selected != null && !_inspect && canDock;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    // Only the search text scales. The four compact toolbar icons take
    // the same space at 100% and 200%, leaving room for the first result.
    final narrow = width < 270 + 104 * scale;
    final full = (width - (showDetails ? 48 : 0)) / scale >= 570;
    Widget search() => Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: _onSearchKey,
      child: TextField(
        key: const ValueKey('hosts.search'),
        controller: _filters.query,
        autofocus: true,
        onChanged: (_) => _change(() => _selected = null),
        textInputAction: TextInputAction.go,
        onSubmitted: (_) => _connectFound(),
        onEditingComplete: () {},
        style: TextStyle(fontSize: OwText.lead, color: c.text),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: c.sunken,
          hintText: full ? l.vigiaHostsSearch : l.search,
          hintMaxLines: 1,
          hintStyle: TextStyle(fontSize: OwText.body, color: c.textSubtle),
          enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: c.control),
            borderRadius: BorderRadius.circular(ow.shape.control),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: c.accent),
            borderRadius: BorderRadius.circular(ow.shape.control),
          ),
          prefixIcon: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: VigiaIcon(Glyph.search, color: c.textMuted),
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 40,
            minHeight: 42,
          ),
          suffixIconConstraints: const BoxConstraints(minWidth: 36),
          suffixIcon: _filters.query.text.isEmpty
              ? null
              : VigiaAction(
                  Glyph.x,
                  l.clear,
                  onPressed: () => _change(_filters.query.clear),
                ),
          contentPadding: const EdgeInsets.symmetric(vertical: OwSpace.s5),
        ),
      ),
    );
    String name(_HostOrder order) => switch (order) {
      _HostOrder.library => l.vigiaLibraryOrder,
      _HostOrder.recent => l.hostsColLast,
      _HostOrder.environment => l.vigiaByEnvironment,
      _HostOrder.name => l.vigiaNameAsc,
      _HostOrder.reverseName => l.vigiaNameDesc,
    };
    final current = environments[_filters.env];
    final filterLabel = current == null
        ? l.environment
        : shownEnv(l, current).name;
    final controls = [
      ConstrainedBox(
        constraints: BoxConstraints(maxWidth: full ? 160 : 42),
        child: VigiaMenu<VoidCallback>(
          key: const ValueKey('vigia.filters'),
          icon: Glyph.listFilter,
          tooltip: l.vigiaShowFilters,
          selected: filtering,
          size: 42,
          label: full ? filterLabel : null,
          items: (_) => [
            CheckedPopupMenuItem(
              value: () => _change(() {
                _filters.env = null;
                _filters.systems.clear();
                _filters.tags.clear();
              }),
              checked: !filtering,
              child: Text(l.vigiaAllEnvs),
            ),
            for (final e in environments.values)
              CheckedPopupMenuItem(
                key: ValueKey('hosts.filter.env.${e.name}'),
                checked: _filters.env == e.name,
                value: () => _change(
                  () => _filters.env = _filters.env == e.name ? null : e.name,
                ),
                child: EnvironmentName(e),
              ),
            if (tags.isNotEmpty || systems.any(systemKnown))
              const PopupMenuDivider(),
            if (tags.isNotEmpty)
              CheckedPopupMenuItem(
                value: () => _pickTags(
                  tags.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
                ),
                checked: _filters.tags.isNotEmpty,
                child: Text(l.hostsPickTags),
              ),
            if (systems.any(systemKnown))
              for (final system in systems)
                CheckedPopupMenuItem(
                  key: ValueKey('hosts.filter.system.$system'),
                  checked: _filters.systems.contains(system),
                  value: () => _change(() {
                    if (!_filters.systems.remove(system)) {
                      _filters.systems.add(system);
                    }
                  }),
                  child: Text(systemName(l, system)),
                ),
          ],
          onSelected: (run) => run(),
        ),
      ),
      VigiaMenu<_HostOrder>(
        key: const ValueKey('vigia.hostOrder'),
        size: 42,
        icon: Glyph.arrowDownUp,
        tooltip: '${l.vigiaHostSort} · ${name(_order)}',
        selected: _order != _HostOrder.library,
        items: (_) => [
          for (final order in _HostOrder.values)
            CheckedPopupMenuItem(
              key: ValueKey('vigia.order.${order.name}'),
              value: order,
              checked: _order == order,
              child: Text(name(order)),
            ),
        ],
        onSelected: (by) => _change(() => _order = by),
      ),
      VigiaSegments(
        children: [
          for (final cards in [false, true])
            VigiaAction(
              cards ? Glyph.layoutGrid : Glyph.list,
              cards ? l.hostsViewCards : l.hostsViewList,
              key: ValueKey('hosts.view.${cards ? "cards" : "list"}'),
              size: OwSpace.s18,
              selected: _HostsPageState._cards == cards,
              onPressed: () => _change(() => _HostsPageState._cards = cards),
            ),
        ],
      ),
      if (showDetails)
        VigiaAction(
          Glyph.panelRightOpen,
          withKeys(l.vigiaDetails, 'F6'),
          key: const ValueKey('vigia.showInspector'),
          size: 42,
          outlined: true,
          onPressed: () => _change(() => _inspect = true),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (narrow) ...[
          search(),
          const SizedBox(height: OwSpace.s4),
          Wrap(spacing: OwSpace.s4, runSpacing: OwSpace.s2, children: controls),
        ] else
          Row(
            spacing: OwSpace.s4,
            children: [
              Expanded(child: search()),
              ...controls,
            ],
          ),
        if (filtering)
          Padding(
            padding: const EdgeInsets.only(top: OwSpace.s3),
            child: Wrap(
              spacing: OwSpace.s3,
              runSpacing: OwSpace.s3,
              children: [
                if (current != null)
                  FilterPill(
                    count: null,
                    text: filterLabel,
                    on: true,
                    onTap: () => _change(() => _filters.env = null),
                  ),
                for (final tag in _filters.tags)
                  FilterPill(
                    count: null,
                    key: ValueKey('hosts.filter.tag.$tag'),
                    text: tag,
                    on: true,
                    onTap: () => _change(() => _filters.tags.remove(tag)),
                  ),
                for (final system in _filters.systems)
                  FilterPill(
                    count: null,
                    text: systemName(l, system),
                    on: true,
                    onTap: () => _change(() => _filters.systems.remove(system)),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _scope(BuildContext context, Library library, double width) {
    final c = context.ow.colors;
    final l = context.l10n;
    final total = library.hosts.length;
    final favorites = library.favorites.length;
    final active = library.hosts.where((h) => _activeIds.contains(h.id)).length;
    final tight = width / MediaQuery.textScalerOf(context).scale(1) < 415;
    Widget tab(int i, String key, String title, int n, bool chosen) =>
        VigiaTile(
          key: ValueKey(key),
          selected: chosen,
          color: c.surface,
          radius: 0,
          onTap: () => _change(() {
            _filters.favorites = i == 1;
            _filters.inSession = i == 2;
            _selected = null;
          }),
          tooltip: '$title · $n',
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: OwSpace.s6),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: chosen ? c.accent : c.border,
                  width: chosen ? 2 : 1,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: chosen ? c.text : c.textMuted,
                    fontWeight: OwWeight.medium,
                    fontSize: OwText.lead,
                  ),
                ),
                if (!tight) ...[
                  const SizedBox(width: OwSpace.s4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: OwSpace.s3,
                      vertical: OwSpace.s1,
                    ),
                    decoration: BoxDecoration(
                      color: chosen ? c.accentSoft : c.raised,
                      borderRadius: BorderRadius.circular(
                        context.ow.shape.radiusSmall,
                      ),
                    ),
                    child: Text(
                      '$n',
                      style: TextStyle(
                        color: chosen ? c.accentText : c.textMuted,
                        fontSize: OwText.small,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          spacing: tight ? OwSpace.s6 : OwSpace.s10,
          children: [
            tab(
              0,
              'hosts.filter.all',
              l.hostsAll,
              total,
              !_filters.favorites && !_filters.inSession,
            ),
            tab(
              1,
              'hosts.filter.favorites',
              l.favorites,
              favorites,
              _filters.favorites,
            ),
            tab(
              2,
              'vigia.filter.sessions',
              l.vigiaInSession,
              active,
              _filters.inSession,
            ),
          ],
        ),
      ),
    );
  }
}
