part of 'start_page.dart';

extension on StartPageState {
  Widget _desktopQuick() {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    return LayoutBuilder(
      builder: (context, field) {
        final available =
            field.maxWidth / MediaQuery.textScalerOf(context).scale(1);
        final showLabel = available > 670;
        final tiny = available < 345;
        return RawAutocomplete<_Suggestion>(
          key: _autocomplete,
          textEditingController: _address,
          focusNode: _focus,
          displayStringForOption: (_) => _address.text,
          optionsBuilder: (value) => _suggest(value.text),
          optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
          onSelected: _run,
          fieldViewBuilder: (context, controller, focus, _) =>
              ListenableBuilder(
                listenable: Listenable.merge([
                  focus,
                  controller,
                  _saveHighlighted,
                ]),
                builder: (context, _) {
                  final hasText = controller.text.isNotEmpty;
                  final saving =
                      focus.hasFocus && hasText && _saveHighlighted.value;
                  final actionIcon = saving ? Glyph.plus : Glyph.arrowRight;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AnimatedContainer(
                        key: const ValueKey('vigia.quick.frame'),
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : OwMotion.fast,
                        constraints: const BoxConstraints(minHeight: 54),
                        padding: EdgeInsets.only(
                          left: tiny ? OwSpace.s4 : OwSpace.s8,
                          right: OwSpace.s4,
                          top: OwSpace.s3,
                          bottom: OwSpace.s3,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(
                            ow.shape.radiusLarge,
                          ),
                          color: Color.alphaBlend(
                            c.raised.withValues(alpha: .7),
                            c.surface,
                          ),
                          border: Border.all(
                            color: _error != null
                                ? c.danger
                                : focus.hasFocus
                                ? c.accent
                                : c.control,
                          ),
                        ),
                        child: Row(
                          children: [
                            if (!tiny) ...[
                              VigiaIcon(
                                Glyph.squareTerminal,
                                color: c.accentText,
                                size: OwSpace.s10,
                              ),
                              const SizedBox(width: OwSpace.s6),
                            ],
                            if (showLabel) ...[
                              Text(
                                l.vigiaQuickAction,
                                style: TextStyle(
                                  color: c.text,
                                  fontWeight: OwWeight.medium,
                                  fontSize: OwText.lead,
                                ),
                              ),
                              const SizedBox(width: OwSpace.s8),
                              Container(
                                width: 1,
                                height: OwSpace.s12,
                                color: c.outline,
                              ),
                              const SizedBox(width: OwSpace.s8),
                            ],
                            Expanded(
                              child: CallbackShortcuts(
                                bindings: {
                                  const SingleActivator(
                                    LogicalKeyboardKey.enter,
                                    alt: true,
                                  ): _connectTyped,
                                },
                                child: TextField(
                                  key: const ValueKey('quick.address'),
                                  controller: controller,
                                  focusNode: focus,
                                  style: monoStyle(
                                    context,
                                    size: OwText.body,
                                    color: c.text,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: tiny
                                        ? l.vigiaQuickAction
                                        : l.vigiaQuickHint,
                                    hintStyle: monoStyle(
                                      context,
                                      size: OwText.body,
                                      color: c.textSubtle,
                                    ),
                                    hintMaxLines: 1,
                                    border: InputBorder.none,
                                    disabledBorder: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    isCollapsed: true,
                                    filled: false,
                                    contentPadding: const EdgeInsets.symmetric(
                                      vertical: OwSpace.s4,
                                    ),
                                  ),
                                  onChanged: _resetQuick,
                                  onSubmitted: (_) => _submitQuick(),
                                ),
                              ),
                            ),
                            if (available > 510) ...[
                              VigiaTile(
                                key: const ValueKey('vigia.quick.focus'),
                                onTap: focus.requestFocus,
                                tooltip: withKeys(l.vigiaQuickAction, '/'),
                                child: Semantics(
                                  label: l.vigiaQuickAction,
                                  excludeSemantics: true,
                                  child: const SizedBox.square(
                                    dimension: OwSpace.s16,
                                    child: Center(child: KeyCap('/')),
                                  ),
                                ),
                              ),
                              const SizedBox(width: OwSpace.s6),
                            ],
                            const SizedBox(width: OwSpace.s2),
                            TextFieldTapRegion(
                              child: tiny
                                  ? VigiaAction(
                                      actionIcon,
                                      saving ? l.saveAsHost : l.connect,
                                      key: const ValueKey('quick.connect'),
                                      selected: true,
                                      onPressed: _submitQuick,
                                    )
                                  : VigiaButton(
                                      saving ? l.save : l.connect,
                                      key: const ValueKey('quick.connect'),
                                      after: actionIcon,
                                      onPressed: _submitQuick,
                                      tone: hasText
                                          ? VigiaTone.primary
                                          : VigiaTone.soft,
                                    ),
                            ),
                          ],
                        ),
                      ),
                      if (_error != null)
                        Semantics(
                          liveRegion: true,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(
                              OwSpace.s4,
                              OwSpace.s3,
                              0,
                              0,
                            ),
                            child: Text(
                              _error!,
                              style: TextStyle(color: c.danger),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
          optionsViewBuilder: (context, select, options) {
            // Anchor to the input edge even when the overlay opens up.
            final box =
                _autocomplete.currentContext?.findRenderObject() as RenderBox?;
            final above = box?.localToGlobal(Offset.zero).dy ?? 0;
            final below =
                MediaQuery.sizeOf(context).height -
                above -
                (box?.size.height ?? 0);
            return Align(
              alignment: above > below
                  ? Alignment.bottomLeft
                  : Alignment.topLeft,
              child: _Suggestions(
                width: field.maxWidth,
                options: options.toList(),
                onSelect: select,
                hostAddress: destinationOf,
                onSaveHighlighted: _updateAction,
              ),
            );
          },
        );
      },
    );
  }
}

class _VigiaStart extends ConsumerStatefulWidget {
  const _VigiaStart({
    required this.quick,
    required this.library,
    required this.recent,
    required this.favorites,
    required this.clicks,
    required this.selected,
    required this.onSelect,
  });
  final Widget quick;
  final Library library;
  final List<RecentConnection> recent;
  final Widget favorites;
  final DoubleClicks clicks;
  final String? selected;
  final ValueChanged<String> onSelect;

  @override
  ConsumerState<_VigiaStart> createState() => _VigiaStartState();
}

class _VigiaStartState extends ConsumerState<_VigiaStart> {
  bool? _showRecent;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final tabs = ref.read(tabsProvider.notifier);
    final actions = HostActions(context, ref);
    final recent = widget.recent.where((r) {
      if (r.hostId case final id?) return widget.library.host(id) != null;
      return r.address != null && QuickTarget.parseStored(r.address!) != null;
    }).toList();
    final isRecent =
        _showRecent ?? (widget.library.favorites.isEmpty && recent.isNotEmpty);
    final empty = widget.library.hosts.isEmpty && recent.isEmpty;

    return ColoredBox(
      color: c.surface,
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow =
              box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 680;
          final padding = vigiaPagePadding(box.maxWidth);
          final side = ((box.maxWidth - 1420) / 2).clamp(
            padding.left,
            double.infinity,
          );
          // Keep quick connect mounted for / even when the user has
          // scrolled through thousands of pinned hosts. Rows are lazy.
          return CustomScrollView(
            key: const ValueKey('start.scroll'),
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(side, padding.top, side, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      VigiaHeading(
                        l.startTitle,
                        action: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: OwSpace.s5,
                          runSpacing: OwSpace.s4,
                          children: [
                            if (narrow)
                              VigiaAction(
                                Glyph.squareTerminal,
                                l.localTerminal,
                                key: const ValueKey('start.local'),
                                onPressed: tabs.openLocal,
                              )
                            else
                              VigiaButton(
                                l.localTerminal,
                                key: const ValueKey('start.local'),
                                tooltip: withKeys(
                                  l.openLocal,
                                  AppShortcut.openLocal.label(l),
                                ),
                                icon: Glyph.squareTerminal,
                                tone: VigiaTone.quiet,
                                onPressed: tabs.openLocal,
                              ),
                            VigiaButton(
                              l.newHost,
                              key: const ValueKey('start.newHost'),
                              tooltip: withKeys(
                                l.newHost,
                                AppShortcut.newHost.label(l),
                              ),
                              icon: Glyph.plus,
                              tone: empty ? VigiaTone.primary : VigiaTone.soft,
                              onPressed: () => actions.editHost(),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: narrow ? OwSpace.s8 : OwSpace.s12),
                      _Cover(recent: recent, library: widget.library),
                      const SizedBox(height: OwSpace.s8),
                      widget.quick,
                      const SizedBox(height: OwSpace.s12),
                      if (!empty) ...[
                        _HomeSwitch(
                          recent: isRecent,
                          onChanged: (recent) =>
                              setState(() => _showRecent = recent),
                        ),
                        const SizedBox(height: OwSpace.s6),
                      ],
                    ],
                  ),
                ),
              ),
              if (!empty)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  sliver: isRecent
                      ? SliverToBoxAdapter(
                          child: _VigiaRecent(
                            recent: recent,
                            library: widget.library,
                            clicks: widget.clicks,
                            selected: widget.selected,
                            onSelect: widget.onSelect,
                          ),
                        )
                      : widget.favorites,
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  side,
                  empty
                      ? 0
                      : !isRecent && widget.library.favorites.isNotEmpty
                      ? OwSpace.s4
                      : OwSpace.s12,
                  side,
                  padding.bottom,
                ),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _HomeWorkspaces(),
                      const _OpenTunnels(),
                      Padding(
                        padding: const EdgeInsets.only(top: OwSpace.s12),
                        child: Wrap(
                          runSpacing: OwSpace.s3,
                          spacing: OwSpace.s5,
                          children: [
                            VigiaButton(
                              l.vigiaImport,
                              key: const ValueKey('start.import'),
                              icon: Glyph.fileUp,
                              tone: VigiaTone.quiet,
                              small: true,
                              onPressed: actions.import,
                            ),
                            VigiaButton(
                              l.protocolSerial,
                              key: const ValueKey('start.serial'),
                              icon: Glyph.cable,
                              tone: VigiaTone.quiet,
                              small: true,
                              onPressed: () => showSerialOpen(context, ref),
                            ),
                            VigiaButton(
                              l.shortcutsTitle,
                              icon: Glyph.keyboard,
                              small: true,
                              tone: VigiaTone.quiet,
                              onPressed: () => showShortcuts(context),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _HomeSwitch extends ConsumerWidget {
  const _HomeSwitch({required this.recent, required this.onChanged});
  final bool recent;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    Widget choice(String label, bool value) {
      final selected = value == recent;
      return VigiaTile(
        key: ValueKey(value ? 'vigia.recents' : 'vigia.favorites'),
        selected: selected,
        color: c.surface,
        padding: const EdgeInsets.symmetric(vertical: OwSpace.s2),
        onTap: () => onChanged(value),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? c.text : c.textSubtle,
            fontSize: OwText.page,
            fontWeight: OwWeight.strong,
            letterSpacing: -.45,
          ),
        ),
      );
    }

    void hosts() => ref.read(tabsProvider.notifier).openPage(PageKind.hosts);
    return LayoutBuilder(
      builder: (context, box) {
        final compact =
            box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 450;
        return Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(child: choice(l.favorites, false)),
                  const SizedBox(width: OwSpace.s10),
                  Flexible(child: choice(l.vigiaRecent, true)),
                ],
              ),
            ),
            if (compact)
              VigiaAction(
                Glyph.arrowRight,
                l.vigiaViewHosts,
                color: c.accentText,
                onPressed: hosts,
              )
            else
              VigiaButton(
                l.vigiaViewHosts,
                after: Glyph.arrowRight,
                tone: VigiaTone.link,
                onPressed: hosts,
              ),
          ],
        );
      },
    );
  }
}

/// No invented state: a session the user can return to, a known destination,
/// or the shortcuts to make their first connection.
class _Cover extends ConsumerWidget {
  const _Cover({required this.library, required this.recent});
  final Library library;
  final List<RecentConnection> recent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = openDestinations(ref.watch(tabsProvider)).toList();
    final last = ref.watch(lastDestinationProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([for (final d in all) d.connection]),
      builder: (context, _) {
        final live = all.where((d) => d.connection.phase != Phase.closed);
        final item =
            live.where((d) => identical(d.connection, last)).firstOrNull ??
            live.toList().lastOrNull;
        return _content(context, ref, item);
      },
    );
  }

  Widget _content(BuildContext context, WidgetRef ref, OpenDestination? item) {
    final ow = context.ow;
    final l = context.l10n;
    final tabs = ref.read(tabsProvider.notifier);
    final c = item?.connection;
    final recentItem = recent.firstOrNull;
    final address = recentItem?.address;
    final typed = c == null && address != null
        ? QuickTarget.parseStored(address)
        : null;
    final id = c != null ? c.hostId : recentItem?.hostId;
    final host = id == null
        ? (c == null && typed == null
              ? (library.favorites.firstOrNull ?? library.hosts.firstOrNull)
              : null)
        : library.host(id);
    final initial = c == null && host == null && typed == null;
    final isBrowser = item?.tab is SftpTab;
    final active =
        c != null &&
        (c.phase == Phase.connected || c.phase == Phase.running) &&
        c.stalledSince == null;
    final files =
        !isBrowser &&
        (host != null
            ? overSsh(host)
            : typed?.protocol == ProtocolKind.ssh ||
                  c?.target?.protocol == ProtocolKind.ssh);
    final label = c != null
        ? (active
              ? (isBrowser ? l.vigiaFiles : l.vigiaActive)
              : connectionStateLabel(l, c))
        : recentItem != null
        ? l.vigiaLastHost
        : (host?.favorite != null ? l.vigiaFavoriteHost : l.vigiaSuggested);
    final name = visibleName(
      c is TerminalController
          ? c.displayTitle
          : c?.label ?? host?.label ?? typed?.address ?? l.vigiaWelcomeTitle,
    );
    final destination = c != null
        ? liveDestination(l, c, host)
        : host != null
        ? destinationOf(host)
        : typed?.label ?? l.vigiaFirstSteps;
    final actions = HostActions(context, ref);

    void go() {
      if (c != null) {
        resumeDestination(ref, c);
      } else if (host != null) {
        tabs.openHost(host);
      } else if (typed != null) {
        tabs.openAddress(typed);
      } else {
        unawaited(actions.editHost());
      }
    }

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final density = w / MediaQuery.textScalerOf(context).scale(1);
        final small = density < 590;
        final inset = small ? OwSpace.s10 : OwSpace.s16;
        final endpoint = VigiaDestination(
          destination,
          style: TextStyle(
            fontFamily: ow.fonts.mono,
            fontFamilyFallback: ow.fonts.fallback,
            color: VigiaArt.cloud,
            fontSize: OwText.lead,
            height: 1.35,
          ),
        );
        final size = small ? OwText.display : OwText.hero;
        const labelStyle = TextStyle(
          color: VigiaArt.snow,
          fontWeight: OwWeight.medium,
          fontSize: OwText.body,
        );
        final titleStyle = TextStyle(
          color: VigiaArt.snow,
          fontWeight: OwWeight.strong,
          fontFamily: ow.fonts.display ?? ow.fonts.ui,
          fontSize: size,
          height: 1.08,
          letterSpacing: -size * .041,
        );
        // Keep every digit that would be visible without the portrait.
        final column = (w - 2) * VigiaPanorama.column;
        final addressWidth = initial ? 0.0 : endpoint.fullWidth(context);
        final portrait = density >= 460 && addressWidth + inset * 2 <= column;
        // Make the snow behind the text darker. A short destination can
        // leave the central mountain fully lit. Buttons and environment
        // badges have their own opaque surfaces.
        double shadeExtent() {
          if (!portrait) return 1;
          if (initial || MediaQuery.boldTextOf(context)) {
            return VigiaPanorama.column;
          }
          final labelWidth =
              textWidth(context, label, labelStyle) +
              OwIcon.normal +
              OwSpace.s4;
          final widest = math.max(
            addressWidth,
            math.max(textWidth(context, name, titleStyle), labelWidth),
          );
          return (widest + inset + OwSpace.s4) / (w - 2);
        }

        final bannerHeight = (MediaQuery.sizeOf(context).height * .286).clamp(
          190.0,
          263.0,
        );
        return Container(
          key: const ValueKey('vigia.cover'),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(ow.shape.panel),
            border: Border.all(color: ow.colors.outline),
            color: VigiaArt.night,
          ),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Positioned.fill(
                child: VigiaPanorama(
                  portrait: portrait,
                  shadeTo: shadeExtent(),
                  pose: c != null && !active
                      ? VigiaPose.connecting
                      : VigiaPose.watch,
                ),
              ),
              Container(
                constraints: BoxConstraints(
                  minHeight: bannerHeight,
                  maxWidth: portrait ? column : w,
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: inset,
                  vertical: small ? OwSpace.s8 : OwSpace.s12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        if (c != null)
                          VigiaDot(
                            halo: true,
                            color: active ? VigiaArt.mint : VigiaArt.cloud,
                          )
                        else
                          VigiaIcon(
                            recentItem != null
                                ? Glyph.clock3
                                : initial
                                ? Glyph.terminal
                                : Glyph.server,
                            size: OwIcon.normal,
                            color: VigiaArt.mint,
                          ),
                        const SizedBox(width: OwSpace.s4),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: labelStyle,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: OwSpace.s5),
                    Wrap(
                      spacing: OwSpace.s6,
                      runSpacing: OwSpace.s3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Tooltip(
                          message: name,
                          excludeFromSemantics: true,
                          child: Text(
                            name,
                            maxLines: initial ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: titleStyle,
                          ),
                        ),
                        if (host?.environment case final mark?)
                          EnvironmentName(mark),
                      ],
                    ),
                    const SizedBox(height: OwSpace.s3),
                    if (initial)
                      Text(
                        destination,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: ow.fonts.ui,
                          fontFamilyFallback: ow.fonts.fallback,
                          color: VigiaArt.cloud,
                          fontSize: OwText.lead,
                          height: 1.35,
                        ),
                      )
                    else
                      endpoint,
                    const SizedBox(height: OwSpace.s11),
                    Wrap(
                      spacing: OwSpace.s5,
                      runSpacing: OwSpace.s4,
                      children: [
                        VigiaButton(
                          c != null
                              ? (isBrowser ? l.vigiaResumeFiles : l.resume)
                              : initial
                              ? l.newHost
                              : l.connect,
                          key: const ValueKey('vigia.continue'),
                          tone: VigiaTone.onPhoto,
                          after: initial ? Glyph.plus : Glyph.arrowUpRight,
                          onPressed: go,
                        ),
                        if (files)
                          VigiaButton(
                            l.vigiaFiles,
                            icon: Glyph.folder,
                            tone: VigiaTone.overPhoto,
                            key: const ValueKey('vigia.files'),
                            onPressed: () => tabs.openSftp(
                              hostId: host?.id,
                              target: c?.target ?? typed,
                              label:
                                  c?.label ??
                                  host?.label ??
                                  typed?.label ??
                                  name,
                            ),
                          )
                        else if (initial)
                          VigiaButton(
                            l.vigiaImport,
                            icon: Glyph.fileUp,
                            tone: VigiaTone.overPhoto,
                            onPressed: actions.import,
                          )
                        else if (c != null)
                          VigiaButton(
                            l.vigiaSessions,
                            icon: Glyph.panelsTopLeft,
                            tone: VigiaTone.overPhoto,
                            onPressed: () => tabs.openPage(PageKind.sessions),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _VigiaFavorites extends ConsumerStatefulWidget {
  const _VigiaFavorites({
    required this.hosts,
    required this.selected,
    required this.clicks,
    required this.onSelect,
    required this.move,
  });

  final List<HostView> hosts;
  final String? selected;
  final DoubleClicks clicks;
  final ValueChanged<String> onSelect;
  final Future<void> Function(String, int) move;

  @override
  ConsumerState<_VigiaFavorites> createState() => _VigiaFavoritesState();
}

class _VigiaFavoritesState extends ConsumerState<_VigiaFavorites> {
  // Cards can cross rows after a keyboard move or a resize. Preserve the
  // actual RowKeys node, including the focus to restore after the menu.
  final _cards = <String, GlobalKey>{};

  @override
  void didUpdateWidget(_VigiaFavorites oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.hosts, oldWidget.hosts)) {
      final ids = {for (final h in widget.hosts) h.id};
      _cards.removeWhere((id, _) => !ids.contains(id));
    }
  }

  Future<void> move(String id, int to) async {
    await widget.move(id, to);
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_cards[id]?.currentContext case final row?) revealRow(row);
    });
  }

  @override
  Widget build(BuildContext context) {
    final _VigiaFavorites(:hosts, :selected, :clicks, :onSelect) = widget;
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    if (hosts.isEmpty) {
      return SliverToBoxAdapter(
        child: Text(l.vigiaNothingSaved, style: TextStyle(color: c.textMuted)),
      );
    }
    final sessions = ref.watch(tabsProvider).sessions;
    final actions = HostActions(context, ref);
    return SliverLayoutBuilder(
      builder: (context, box) {
        const gap = OwSpace.s8;
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final columns = ((box.crossAxisExtent + gap) / (264 * scale))
            .floor()
            .clamp(1, hosts.length.clamp(3, 5));
        final width = (box.crossAxisExtent - gap * (columns - 1)) / columns;
        Widget tile(int i, HostView host) {
          final mine = sessions.where((s) => s.hostId == host.id).toList();
          final selectedHere = selected == 'favorite:${host.id}';
          final address = destinationOf(host);
          void open() => actions.connect(host);
          void menu(Offset at) => unawaited(
            actions.menu(at, [
              ...actions.hostMenu(host),
              const PopupMenuDivider(),
              actions.item(
                l.vigiaHostImage,
                () => chooseLandscape(context, host),
              ),
              if (i > 0)
                actions.item(l.moveEarlier, () => move(host.id, i - 1)),
              if (i + 1 < hosts.length)
                actions.item(l.moveLater, () => move(host.id, i + 1)),
            ]),
          );

          Widget card({FocusNode? node, bool over = false}) => VigiaTile(
            key: ValueKey('start.favorite.${host.label}'),
            color: selectedHere ? c.selected : c.raised,
            border: over || selectedHere ? c.accent : c.border,
            radius: ow.shape.radiusLarge,
            focusNode: node,
            selected: selectedHere,
            padding: const EdgeInsets.all(OwSpace.s8),
            tooltip: '${host.label} · $address',
            onFocusChange: (focused) {
              if (focused && node != null && !selectedHere) {
                onSelect('favorite:${host.id}');
              }
            },
            onTapDown: (_) => clicks.down(host.id),
            onTapCancel: clicks.cancel,
            onSecondaryTapDown: (event) => menu(event.globalPosition),
            semanticTap: open,
            onTap: () {
              if (clicks.second(host.id)) return open();
              node?.requestFocus();
              onSelect('favorite:${host.id}');
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    HostPortrait(host, size: 48),
                    const SizedBox(width: OwSpace.s6),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  host.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: OwText.heading,
                                    height: HostTileMetrics.lineHeight,
                                    fontWeight: OwWeight.strong,
                                    letterSpacing: -.25,
                                    color: c.text,
                                  ),
                                ),
                              ),
                              if (mine.isNotEmpty) ...[
                                const SizedBox(width: OwSpace.s3),
                                HostStatusDot(mine),
                              ],
                            ],
                          ),
                          const SizedBox(height: OwSpace.s1),
                          if (host.environment case final env?)
                            EnvironmentName(
                              env,
                              plain: true,
                              background: selectedHere ? c.selected : c.raised,
                            )
                          else
                            Text(
                              overSsh(host)
                                  ? 'SSH'
                                  : host.protocol.name.toUpperCase(),
                              style: TextStyle(
                                color: c.textMuted,
                                fontSize: OwText.small,
                                height: HostTileMetrics.lineHeight,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (selectedHere)
                      VigiaAction(
                        Glyph.arrowUpRight,
                        withKeys('${l.connect} · ${host.label}', '↩'),
                        key: ValueKey('vigia.favorite.connect.${host.id}'),
                        color: c.accentText,
                        onPressed: open,
                      ),
                    Builder(
                      builder: (button) => VigiaAction(
                        Glyph.ellipsis,
                        withKeys(
                          l.moreActions,
                          isApple ? '⇧F10' : '${l.shiftPrefix}F10',
                        ),
                        key: ValueKey('vigia.favorite.menu.${host.id}'),
                        onPressed: () {
                          final box = button.findRenderObject()! as RenderBox;
                          menu(box.localToGlobal(Offset(0, box.size.height)));
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: OwSpace.s8),
                VigiaDestination(
                  address,
                  tooltip: false,
                  style: monoStyle(
                    context,
                    size: OwText.body,
                    color: c.textMuted,
                  ).copyWith(height: HostTileMetrics.lineHeight),
                ),
              ],
            ),
          );

          return SizedBox(
            width: width,
            key: _cards[host.id] ??= GlobalKey(),
            child: Semantics(
              customSemanticsActions: {
                CustomSemanticsAction(label: l.connect): open,
                if (i > 0)
                  CustomSemanticsAction(label: l.moveEarlier): () =>
                      move(host.id, i - 1),
                if (i + 1 < hosts.length)
                  CustomSemanticsAction(label: l.moveLater): () =>
                      move(host.id, i + 1),
              },
              child: RowKeys(
                bindings: _connectKeys(open),
                onMenu: menu,
                builder: (_, node) => DragTarget<String>(
                  onWillAcceptWithDetails: (d) => d.data != host.id,
                  onAcceptWithDetails: (d) => unawaited(move(d.data, i)),
                  builder: (_, over, _) => Draggable<String>(
                    data: host.id,
                    onDragStarted: clicks.reset,
                    feedback: SizedBox(width: width, child: card()),
                    childWhenDragging: Opacity(opacity: .35, child: card()),
                    child: card(node: node, over: over.isNotEmpty),
                  ),
                ),
              ),
            ),
          );
        }

        final rows = (hosts.length / columns).ceil();
        return SliverFixedExtentList.builder(
          itemExtent: HostTileMetrics(context).favorite + gap,
          itemCount: rows,
          itemBuilder: (_, row) {
            final start = row * columns;
            final end = start + columns;
            return Padding(
              padding: const EdgeInsets.only(bottom: gap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = start; i < end && i < hosts.length; i++) ...[
                    if (i != start) const SizedBox(width: gap),
                    tile(i, hosts[i]),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _VigiaRecent extends ConsumerWidget {
  const _VigiaRecent({
    required this.recent,
    required this.library,
    required this.clicks,
    required this.selected,
    required this.onSelect,
  });
  final List<RecentConnection> recent;
  final Library library;
  final DoubleClicks clicks;
  final String? selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    if (recent.isEmpty) {
      return Text(l.vigiaNothingRecent, style: TextStyle(color: c.textMuted));
    }
    final tabs = ref.read(tabsProvider.notifier);
    final shown = recent.take(12).toList();
    final logs = [for (final r in shown) ref.watch(latestLogProvider(r.where))];
    return LayoutBuilder(
      builder: (context, box) {
        final wide =
            box.maxWidth > 590 * MediaQuery.textScalerOf(context).scale(1);
        Widget row(int i, RecentConnection r) {
          final host = r.hostId == null ? null : library.host(r.hostId!);
          final target = r.address == null
              ? null
              : QuickTarget.parseStored(r.address!);
          final log = logs[i];
          final title = host?.label ?? target!.label;
          final address = host == null ? l.notSaved : destinationOf(host);
          final ago = agoText(
            l,
            DateTime.now().difference(
              DateTime.fromMillisecondsSinceEpoch(r.at),
            ),
          );
          final age = [
            if (r.length case final d?) durationText(l, d),
            if (r.tmux) 'tmux',
            ago,
          ].join(' · ');
          void open() =>
              host == null ? tabs.openAddress(target!) : tabs.openHost(host);
          return RowKeys(
            bindings: _connectKeys(open),
            builder: (_, node) => VigiaTile(
              key: ValueKey('recent.${r.where}'),
              padding: const EdgeInsets.symmetric(
                vertical: OwSpace.s6,
                horizontal: OwSpace.s6,
              ),
              focusNode: node,
              selected: selected == r.where,
              tooltip: '$title · $address · $age',
              onTapDown: (_) => clicks.down(r.where),
              onTapCancel: clicks.cancel,
              semanticTap: open,
              onTap: () {
                if (clicks.second(r.where)) return open();
                node.requestFocus();
                onSelect(r.where);
              },
              child: Row(
                children: [
                  if (host != null)
                    HostPortrait(host, size: 42)
                  else
                    VigiaIcon(Glyph.history, color: c.textSubtle),
                  const SizedBox(width: OwSpace.s6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.text,
                                  fontWeight: OwWeight.strong,
                                  fontSize: OwText.title,
                                ),
                              ),
                            ),
                            if (host?.environment case final env?) ...[
                              const SizedBox(width: OwSpace.s4),
                              Flexible(
                                child: EnvironmentName(env, plain: true),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: OwSpace.s2),
                        VigiaDestination(
                          address,
                          tooltip: false,
                          style: monoStyle(context, size: OwText.small),
                        ),
                        if (!wide)
                          Text(
                            age,
                            style: TextStyle(
                              color: c.textMuted,
                              fontSize: OwText.small,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (wide)
                    Text(
                      age,
                      style: TextStyle(
                        color: c.textMuted,
                        fontSize: OwText.body,
                      ),
                    ),
                  if (log != null)
                    VigiaAction(
                      Glyph.history,
                      l.logSeeIt,
                      key: ValueKey('recent.log.${r.where}'),
                      onPressed: () => openLogById(context, ref, log),
                    ),
                  VigiaAction(Glyph.arrowRight, l.connect, onPressed: open),
                ],
              ),
            ),
          );
        }

        return Column(
          children: [for (final (i, r) in shown.indexed) row(i, r)],
        );
      },
    );
  }
}

class _HomeWorkspaces extends ConsumerWidget {
  const _HomeWorkspaces();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    final spaces = ref.watch(workspacesProvider);
    final library = ref.watch(libraryProvider);
    void open() =>
        ref.read(tabsProvider.notifier).openPage(PageKind.workspaces);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VigiaHeading(
          l.workspaces,
          section: true,
          action: VigiaButton(
            l.vigiaViewSpaces,
            tone: VigiaTone.link,
            after: Glyph.arrowRight,
            onPressed: open,
          ),
        ),
        const SizedBox(height: OwSpace.s2),
        if (spaces.isEmpty)
          Text(
            l.vigiaNoSpace,
            style: TextStyle(color: c.textMuted, height: 1.5),
          )
        else
          for (final space in spaces.take(4))
            LayoutBuilder(
              builder: (context, box) {
                final tabs = space.spec.tabs;
                final targets = tabs.expand(tabTargets).toList();
                final hosts = {
                  for (final t in targets)
                    if (t?.hostId case final id?) ?library.host(id),
                }.toList();
                final names = targets
                    .map((t) => targetLabel(l, ref, t))
                    .join(' · ');
                final wide =
                    box.maxWidth >
                    580 * MediaQuery.textScalerOf(context).scale(1);
                final count = hosts.length == targets.length && hosts.isNotEmpty
                    ? l.vigiaHostCount(hosts.length)
                    : tabsSummary(l, tabs);
                return VigiaTile(
                  key: ValueKey('vigia.space.${space.id}'),
                  tooltip: names,
                  onTap: () => reviewWorkspace(context, ref, space),
                  padding: const EdgeInsets.symmetric(
                    vertical: OwSpace.s5,
                    horizontal: OwSpace.s2,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        height: 34,
                        width: 62,
                        child: hosts.isEmpty
                            ? Align(
                                alignment: Alignment.centerLeft,
                                child: VigiaIcon(
                                  Glyph.layoutGrid,
                                  color: c.accentText,
                                ),
                              )
                            : Stack(
                                children: [
                                  for (final (i, host) in hosts.take(2).indexed)
                                    Positioned(
                                      left: i * 23,
                                      top: 0,
                                      child: Container(
                                        padding: const EdgeInsets.all(
                                          OwSpace.hair,
                                        ),
                                        decoration: BoxDecoration(
                                          color: c.surface,
                                          borderRadius: BorderRadius.circular(
                                            context.ow.shape.radius,
                                          ),
                                        ),
                                        child: HostPortrait(host, size: 32),
                                      ),
                                    ),
                                ],
                              ),
                      ),
                      const SizedBox(width: OwSpace.s4),
                      Expanded(
                        flex: 3,
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                space.spec.name,
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: OwText.title,
                                  color: c.text,
                                  fontWeight: OwWeight.medium,
                                ),
                              ),
                            ),
                            if (wide) ...[
                              const SizedBox(width: OwSpace.s6),
                              Text(
                                count,
                                style: TextStyle(
                                  color: c.textSubtle,
                                  fontSize: OwText.small,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (wide)
                        Expanded(
                          flex: 2,
                          child: Text(
                            names,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              color: c.textSubtle,
                              fontSize: OwText.body,
                            ),
                          ),
                        ),
                      const SizedBox(width: OwSpace.s6),
                      VigiaIcon(
                        Glyph.chevronRight,
                        size: OwIcon.normal,
                        color: c.textSubtle,
                      ),
                    ],
                  ),
                );
              },
            ),
      ],
    );
  }
}
