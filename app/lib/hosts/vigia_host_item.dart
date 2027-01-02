part of 'host_row.dart';

extension _DesktopHostItem on _HostItemState {
  List<PopupMenuEntry<VoidCallback>> _hostMenu(BuildContext context) {
    final h = widget.host;
    final a = widget.actions;
    final l = context.l10n;
    if (!Vigia.of(context)) return a.hostMenu(h);
    return [
      a.item(l.vigiaDetails, () => showHostInspector(context, h.id)),
      ...a.hostMenu(h),
      const PopupMenuDivider(),
      a.item(l.vigiaHostImage, () => chooseLandscape(context, h)),
    ];
  }

  Widget _destination(BuildContext context) {
    final h = widget.host;
    final l = context.l10n;
    final c = context.ow.colors;
    final a = widget.actions;
    final address = destinationOf(h);
    final env = h.environment;
    final card = widget.card;
    final surface = widget.selected
        ? c.selected
        : card
        ? c.raised
        : _hovered
        ? c.hover
        : c.surface;

    final star = VigiaAction(
      Glyph.star,
      h.favorite == null ? l.addFavorite : l.removeFavorite,
      key: ValueKey('hosts.star.${h.label}'),
      filled: h.favorite != null,
      color: h.favorite == null ? c.textSubtle : c.warn,
      onPressed: () => a.toggleFavorite(h),
    );
    final menu = VigiaMenu<VoidCallback>(
      key: ValueKey('hosts.menu.${h.label}'),
      icon: Glyph.ellipsis,
      tooltip: l.moreActions,
      size: OwSpace.s16,
      outlined: false,
      items: (_) => _hostMenu(context),
      onSelected: (f) => f(),
    );
    final details = VigiaAction(
      Glyph.info,
      l.vigiaDetails,
      key: ValueKey('hosts.details.${h.label}'),
      onPressed: () {
        _pick();
        unawaited(showHostInspector(context, h.id));
      },
    );
    final status = hostStatus(widget.sessions);
    final connect = VigiaAction(
      Glyph.arrowRight,
      withKeys(l.connect, '↵'),
      key: ValueKey('hosts.connect.${h.label}'),
      color: widget.sessions.isNotEmpty ? c.accentText : c.textMuted,
      onPressed: () => a.connect(h),
    );
    final title = Text(
      h.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: card ? OwText.heading : OwText.title,
        height: HostTileMetrics.lineHeight,
        letterSpacing: -.18,
        fontWeight: OwWeight.strong,
        color: c.text,
      ),
    );
    final dest = VigiaDestination(
      address,
      style: monoStyle(
        context,
        size: OwText.small,
        color: c.textMuted,
      ).copyWith(height: HostTileMetrics.lineHeight),
    );

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final logical = w / MediaQuery.textScalerOf(context).scale(1);
        final indent = math.min(w * .14, widget.depth * OwSpace.s8);
        final generous = logical > HostTileMetrics.inlineEnvironment;
        final compact = logical < HostTileMetrics.smallPortrait;
        final portrait = Stack(
          clipBehavior: Clip.none,
          children: [
            HostPortrait(h, size: compact ? 40 : 46),
            if (widget.sessions.isNotEmpty)
              Positioned(
                right: -2,
                bottom: -2,
                child: Semantics(
                  label: hostStatusText(l, status),
                  child: Container(
                    padding: const EdgeInsets.all(OwSpace.s1),
                    decoration: BoxDecoration(
                      color: c.surface,
                      shape: BoxShape.circle,
                    ),
                    child: StatusDot(status, size: 10),
                  ),
                ),
              ),
          ],
        );
        if (card) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: HostTileMetrics.coverRatio,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    HostLandscape(h),
                    Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: const EdgeInsets.all(OwSpace.s3),
                        child: VigiaAction(
                          Glyph.star,
                          h.favorite == null ? l.addFavorite : l.removeFavorite,
                          key: ValueKey('hosts.star.${h.label}'),
                          color: h.favorite == null ? null : c.warn,
                          photo: true,
                          filled: h.favorite != null,
                          onPressed: () => a.toggleFavorite(h),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  OwSpace.s7,
                  OwSpace.s6,
                  OwSpace.s7,
                  OwSpace.s4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: title),
                        if (widget.sessions.isNotEmpty) ...[
                          const SizedBox(width: OwSpace.s3),
                          Semantics(
                            label: hostStatusText(l, status),
                            child: StatusDot(status),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: OwSpace.s2),
                    dest,
                    const SizedBox(height: OwSpace.s3),
                    Row(
                      children: [
                        Expanded(
                          child: env == null
                              ? const SizedBox.shrink()
                              : EnvironmentName(
                                  env,
                                  plain: true,
                                  background: surface,
                                ),
                        ),
                        if (!widget.docked) details,
                        connect,
                        menu,
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        }
        return Padding(
          padding: EdgeInsets.fromLTRB(
            indent + (compact ? OwSpace.s4 : OwSpace.s6),
            OwSpace.s7,
            OwSpace.s3,
            OwSpace.s7,
          ),
          child: Row(
            children: [
              if (w >= 280) ...[portrait, const SizedBox(width: OwSpace.s6)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(child: title),
                        if (w < 395 && h.favorite != null) ...[
                          const SizedBox(width: OwSpace.s2),
                          VigiaIcon(
                            Glyph.star,
                            color: c.warn,
                            size: OwIcon.small,
                            filled: true,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: OwSpace.s2),
                    dest,
                    if (!generous && env != null) ...[
                      const SizedBox(height: OwSpace.s2),
                      EnvironmentName(env, plain: true, background: surface),
                    ],
                  ],
                ),
              ),
              if (generous)
                SizedBox(
                  width: w * .22,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: env == null
                        ? const SizedBox.shrink()
                        : EnvironmentName(env),
                  ),
                ),
              if (w > 805 && h.system != null) ...[
                SystemBadge(code: h.system?.code, env: env),
                const SizedBox(width: OwSpace.s6),
              ],
              if (w >= 395) star,
              if (!widget.docked && w >= 290) details,
              if (w >= 234) connect,
              menu,
            ],
          ),
        );
      },
    );
  }

  /// Keep the destination and its environment together even when the
  /// traditional desktop table loses its optional columns.
  Widget _compactDestination(BuildContext context) {
    final h = widget.host;
    final c = context.ow.colors;
    final env = h.environment;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: OwSpace.s6,
        vertical: OwSpace.s3,
      ),
      child: Row(
        children: [
          if (widget.cols.star) _star(context),
          SystemBadge(code: h.system?.code, env: env),
          const SizedBox(width: OwSpace.s4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        h.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: OwWeight.medium),
                      ),
                    ),
                    if (env != null) ...[
                      const SizedBox(width: OwSpace.s4),
                      Flexible(child: EnvironmentName(env, plain: true)),
                    ],
                  ],
                ),
                Text(
                  hostAddress(h),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: monoStyle(
                    context,
                    size: OwText.small,
                    color: c.textMuted,
                  ),
                ),
              ],
            ),
          ),
          _dot(),
          _trailing(context, compact: true),
        ],
      ),
    );
  }
}
