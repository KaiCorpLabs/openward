part of 'tunnel_editor.dart';

extension on _TunnelEditorState {
  Widget _desktopPorts(
    BuildContext context,
    String? host,
    Widget Function(String, Widget) labelled,
    VoidCallback onListen,
    VoidCallback onDestination,
  ) {
    final l = context.l10n;
    final remote = _kind == TunnelKind.remote;
    final proxy = _kind == TunnelKind.dynamic_;
    final mono = monoStyle(context, color: context.ow.colors.text);
    Widget number(
      String key,
      TextEditingController controller,
      String label,
      String hint,
      VoidCallback change,
    ) => labelled(
      label,
      TextField(
        key: ValueKey(key),
        controller: controller,
        keyboardType: TextInputType.number,
        style: mono,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(hintText: hint),
        onChanged: (_) => change(),
      ),
    );
    final listen = number(
      'tunnel.listen',
      _listen,
      remote ? l.vigiaServerPort : l.vigiaLocalPort,
      remote
          ? '8080'
          : proxy
          ? '1080'
          : '15432',
      onListen,
    );
    if (proxy) return listen;
    final port = number(
      'tunnel.destPort',
      _destPort,
      l.vigiaDestinationPort,
      remote ? '3000' : '5432',
      onDestination,
    );
    final dest = labelled(
      l.destination,
      TextField(
        key: const ValueKey('tunnel.dest'),
        controller: _dest,
        style: mono,
        decoration: InputDecoration(
          hintText: remote ? 'localhost' : 'db.internal',
        ),
        onChanged: (_) => onDestination(),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final short =
            box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 490;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (short) ...[
              listen,
              const SizedBox(height: OwSpace.s5),
              dest,
              const SizedBox(height: OwSpace.s5),
              port,
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: listen),
                  const SizedBox(width: OwSpace.s6),
                  Expanded(flex: 5, child: dest),
                  const SizedBox(width: OwSpace.s6),
                  Expanded(flex: 4, child: port),
                ],
              ),
            if (remote || host != null)
              Padding(
                padding: const EdgeInsets.only(top: OwSpace.s3),
                child: Text(
                  remote ? l.seenFromHere : l.seenFrom(visibleName(host!)),
                  style: TextStyle(
                    color: context.ow.colors.textMuted,
                    fontSize: OwText.small,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _routeExample(BuildContext context, String? selected) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final remote = _kind == TunnelKind.remote;
    final proxy = _kind == TunnelKind.dynamic_;
    final left = _port(_listen);
    final right = _port(_destPort);
    final host = selected == null ? l.vigiaTunnelHost : visibleName(selected);
    final address = switch (_scope) {
      TunnelScope.loopback => 'localhost',
      TunnelScope.network => '*',
      TunnelScope.address => listenText(widget.tunnel!),
    };
    String endpoint(String value, int port) =>
        value.startsWith('[') && value.endsWith(']')
        ? '$value:$port'
        : hostAndPort(value, port, usual: -1);
    final listen = left == null
        ? (remote ? l.vigiaServerPort : l.vigiaLocalPort)
        : endpoint(address, left);
    final target = visibleName(_dest.text.trim());
    final ready =
        selected != null &&
        left != null &&
        (proxy || right != null && target.isNotEmpty);
    final destination = proxy
        ? l.anyDestination
        : right == null || target.isEmpty
        ? l.vigiaDestinationPort
        : endpoint(target, right);
    final summary = !ready
        ? proxy
              ? selected == null
                    ? l.vigiaTunnelProxy
                    : l.vigiaTunnelListen
              : selected == null
              ? l.vigiaTunnelComplete
              : l.vigiaTunnelPorts
        : switch (_kind) {
            TunnelKind.local => l.localSentence(listen, destination, host),
            TunnelKind.remote => l.remoteSentence(host, '$left', destination),
            TunnelKind.dynamic_ => l.dynamicSentence(listen, host),
          };
    final scope = switch (_scope) {
      TunnelScope.loopback => remote ? l.onlyTheServer : l.onlyThisComputer,
      TunnelScope.network => remote ? l.theServerNetwork : l.theLocalNetwork,
      TunnelScope.address => address,
    };
    return Container(
      padding: const EdgeInsets.all(OwSpace.s7),
      decoration: BoxDecoration(
        color: c.sunken,
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
        border: Border.all(color: c.border),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow =
              box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 394;
          Widget node(Glyph icon, String name, String value) {
            final children = [
              VigiaIcon(icon, color: c.accentText),
              SizedBox(
                width: narrow ? OwSpace.s5 : 0,
                height: narrow ? 0 : OwSpace.s3,
              ),
              Flexible(
                flex: 1,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: narrow
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: narrow ? TextAlign.start : TextAlign.center,
                      style: TextStyle(
                        fontSize: OwText.body,
                        color: c.text,
                        fontWeight: OwWeight.strong,
                      ),
                    ),
                    Text(
                      value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: narrow ? TextAlign.start : TextAlign.center,
                      style: ready
                          ? monoStyle(
                              context,
                              size: OwText.small,
                              color: c.accentText,
                            )
                          : TextStyle(
                              fontSize: OwText.small,
                              color: c.textMuted,
                            ),
                    ),
                  ],
                ),
              ),
            ];
            return narrow
                ? Row(children: children)
                : Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: children,
                    ),
                  );
          }

          Widget link() => Padding(
            padding: narrow
                ? const EdgeInsets.symmetric(vertical: OwSpace.s2)
                : const EdgeInsets.only(top: OwSpace.s2),
            child: VigiaIcon(
              narrow ? Glyph.arrowDown : Glyph.arrowRight,
              color: c.textSubtle,
              size: OwIcon.normal,
            ),
          );
          final path = [
            node(
              remote ? Glyph.server : Glyph.laptop,
              remote ? host : l.thisComputer,
              listen,
            ),
            link(),
            node(
              remote ? Glyph.laptop : Glyph.server,
              remote ? l.thisComputer : host,
              'SSH',
            ),
            link(),
            node(
              proxy ? Glyph.network : Glyph.waypoints,
              proxy ? 'SOCKS5' : l.destination,
              destination,
            ),
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (narrow)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: path,
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: path,
                ),
              const SizedBox(height: OwSpace.s6),
              Divider(height: 1, color: c.border),
              const SizedBox(height: OwSpace.s6),
              Text(
                summary,
                key: const ValueKey('vigia.tunnelSummary'),
                style: TextStyle(color: c.textMuted, height: 1.4),
              ),
              if (ready) ...[
                const SizedBox(height: OwSpace.s3),
                Text(
                  scope,
                  style: TextStyle(
                    fontWeight: OwWeight.strong,
                    color: _scope == TunnelScope.loopback
                        ? c.accentText
                        : c.warn,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
