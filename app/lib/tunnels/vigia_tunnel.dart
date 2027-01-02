part of 'tunnels_page.dart';

/// A forwarding rule is not just its SSH host: the listening and target
/// addresses are separate, and for a reverse forward the sides swap.
class _TunnelCard extends ConsumerWidget {
  const _TunnelCard({
    super.key,
    required this.t,
    required this.notices,
    required this.onToggle,
    required this.onStop,
  });
  final TunnelView t;
  final List<Widget> notices;
  final ValueChanged<bool> onToggle;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final spec = t.spec;
    final host = ref.watch(libraryProvider.select((s) => s.host(spec.hostId)));
    final remote = spec.kind == TunnelKind.remote;
    final proxy = spec.kind == TunnelKind.dynamic_;
    final canOpen =
        t.state == TunnelStateKind.closed || t.state == TunnelStateKind.failed;
    final port = t.state == TunnelStateKind.open && t.port != 0
        ? t.port
        : spec.listenPort;
    final source = '${listenText(t)}:$port';
    final destination = proxy
        ? 'SOCKS5'
        : hostAndPort(spec.destHost ?? '', spec.destPort ?? 0, usual: -1);
    final status = switch (t.state) {
      TunnelStateKind.open => Status.connected,
      TunnelStateKind.opening ||
      TunnelStateKind.reconnecting => Status.connecting,
      TunnelStateKind.waiting => Status.warning,
      TunnelStateKind.failed => Status.failed,
      TunnelStateKind.closed => Status.idle,
    };
    final ink = switch (status) {
      Status.connected => c.accentText,
      Status.failed => c.danger,
      Status.warning => c.warn,
      _ => c.textMuted,
    };
    void edit() => showTunnelEditor(context, ref, tunnel: t);
    Widget end(bool server, String address) => Container(
      padding: const EdgeInsets.all(OwSpace.s7),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(ow.shape.row),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          if (server && host != null)
            HostPortrait(host, size: OwSpace.s18)
          else
            SizedBox.square(
              dimension: OwSpace.s18,
              child: Center(
                child: VigiaIcon(
                  server ? Glyph.server : Glyph.laptop,
                  color: c.accentText,
                  size: OwSpace.s11,
                ),
              ),
            ),
          const SizedBox(width: OwSpace.s6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  server ? visibleName(t.hostLabel) : l.thisComputer,
                  style: const TextStyle(
                    fontWeight: OwWeight.strong,
                    fontSize: OwText.lead,
                  ),
                ),
                const SizedBox(height: OwSpace.s2),
                Text(
                  visibleName(address),
                  style: monoStyle(context, color: c.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: OwSpace.s6),
      child: VigiaTile(
        onTap: edit,
        color: c.raised,
        border: c.border,
        radius: ow.shape.radiusLarge,
        padding: const EdgeInsets.all(OwSpace.s9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: OwSpace.s6,
                    runSpacing: OwSpace.s3,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          visibleName(spec.label),
                          style: const TextStyle(
                            fontSize: OwText.heading,
                            fontWeight: OwWeight.strong,
                          ),
                        ),
                      ),
                      if (host?.environment case final env?)
                        EnvironmentName(env),
                      Text(
                        kindText(l, spec.kind),
                        style: TextStyle(color: c.textMuted),
                      ),
                      if (t.imported)
                        Text(
                          l.fromSshConfig,
                          style: TextStyle(color: c.textSubtle),
                        ),
                    ],
                  ),
                ),
                VigiaAction(Glyph.pencil, l.editEllipsis, onPressed: edit),
              ],
            ),
            const SizedBox(height: OwSpace.s6),
            LayoutBuilder(
              builder: (context, box) {
                final vertical = box.maxWidth < heightForText(context, 580);
                final from = end(remote, source);
                final to = end(!remote, destination);
                final direction = Padding(
                  padding: EdgeInsets.all(vertical ? OwSpace.s3 : OwSpace.s8),
                  child: VigiaIcon(
                    vertical ? Glyph.arrowDown : Glyph.arrowRight,
                    color: c.accentText,
                  ),
                );
                return vertical
                    ? Column(children: [from, direction, to])
                    : Row(
                        children: [
                          Expanded(child: from),
                          direction,
                          Expanded(child: to),
                        ],
                      );
              },
            ),
            if (openToText(l, t) case final who?)
              Padding(
                padding: const EdgeInsets.only(top: OwSpace.s5),
                child: Text(
                  who,
                  key: ValueKey('tunnel.openTo.${t.spec.label}'),
                  style: TextStyle(color: c.warn, fontWeight: OwWeight.medium),
                ),
              ),
            const SizedBox(height: OwSpace.s6),
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              overflowSpacing: OwSpace.s4,
              spacing: OwSpace.s6,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StatusDot(status, size: OwSpace.s4),
                    const SizedBox(width: OwSpace.s4),
                    Flexible(
                      child: Text(
                        stateText(l, t),
                        style: TextStyle(
                          color: ink,
                          fontWeight: OwWeight.medium,
                        ),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: OwSpace.s8,
                  runSpacing: OwSpace.s4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    MergeSemantics(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              l.onConnect,
                              style: TextStyle(color: c.textMuted),
                            ),
                          ),
                          const SizedBox(width: OwSpace.s4),
                          Switch(value: spec.autostart, onChanged: onToggle),
                        ],
                      ),
                    ),
                    if (canOpen)
                      VigiaButton(
                        t.state == TunnelStateKind.failed
                            ? l.retry
                            : l.openAction,
                        key: ValueKey('tunnel.open.${spec.label}'),
                        icon: Glyph.play,
                        tone: VigiaTone.primary,
                        onPressed: () => openTunnel(context, ref, t),
                      )
                    else
                      VigiaButton(
                        l.stopAction,
                        key: ValueKey('tunnel.close.${spec.label}'),
                        icon: Glyph.circleStop,
                        onPressed: onStop,
                      ),
                  ],
                ),
              ],
            ),
            ...notices,
          ],
        ),
      ),
    );
  }
}
