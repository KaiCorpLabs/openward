part of 'connection_panels.dart';

extension on ConnectingCard {
  Widget _desktopProgress(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final s = controller;
    final stage = s.stage;
    final several = s.route.length > 1 || (stage?.hops ?? 0) > 1;
    final short = _PaneHeight.of(context) < heightForText(context, 422);
    final portrait =
        wolf && !several && !short && s.banner == null && !QueuedCommand.of(s);
    final stageName = switch (stage?.stage) {
      StageKind.connecting => l.stepConnecting,
      StageKind.authenticating => l.stepAuthenticating,
      StageKind.touchKey => l.stepTouchKey,
      StageKind.touchId => l.enclaveBusy,
      StageKind.openingShell => l.stepOpeningShell,
      StageKind.openingSftp => l.stepOpeningSftp,
      null => l.connectingEllipsis,
    };
    return OverlayPanel(
      width: 500,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (portrait) ...[
            const Center(
              child: VigiaPortrait(height: 74, compass: true, waiting: true),
            ),
            const SizedBox(height: OwSpace.s4),
          ],
          if (several && !short) ...[
            connectingRoute(l, s),
            const SizedBox(height: OwSpace.s6),
          ],
          Text(
            visibleName(s.label),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: OwText.section,
              fontWeight: OwWeight.strong,
              color: c.text,
            ),
          ),
          const SizedBox(height: OwSpace.s3),
          Semantics(
            liveRegion: true,
            child: Text(
              several && stage != null
                  ? visibleName(stageText(l, stage))
                  : stageName,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.textMuted, fontSize: OwText.lead),
            ),
          ),
          if (several && (short || stage == null) && viaText(l, s) != null)
            Text(
              visibleName(viaText(l, s)!),
              textAlign: TextAlign.center,
              style: TextStyle(color: c.textMuted),
            ),
          const SizedBox(height: OwSpace.s8),
          Center(
            child: VigiaButton(
              l.cancel,
              key: const ValueKey('vigia.cancelConnect'),
              onPressed: s.cancel,
            ),
          ),
          if (s.banner case final said?) ...[
            const SizedBox(height: OwSpace.s6),
            ServerSays(said),
          ],
          if (s case final TerminalController t when QueuedCommand.of(t)) ...[
            const SizedBox(height: OwSpace.s6),
            QueuedCommand(t),
          ],
        ],
      ),
    );
  }
}

extension on FailureCard {
  String _closeScope(BuildContext context, WidgetRef ref) {
    final split = ref.watch(
      tabsProvider.select(
        (state) => state.tabs.whereType<SessionTab>().any(
          (t) => t.panes.isSplit && t.panes.controllers.contains(controller),
        ),
      ),
    );
    return split ? context.l10n.closePane : context.l10n.closeTheTab;
  }

  Widget _desktopProblem(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    final s = controller;
    final failure = s.closed?.failure;
    final kind = failure?.kind;
    final error = failure ?? s.errorCause;
    final rejected = kind == FailureKind.hostKeyRejected;
    final cancelled = connectionCancelled(s);
    final denied =
        kind == FailureKind.hostKeyRevoked ||
        kind == FailureKind.badCertificate;
    final back =
        cancelled ||
        denied ||
        kind == FailureKind.hostDeleted ||
        kind == FailureKind.damaged;
    final id = s.hostId;
    final host = id == null
        ? null
        : ref.watch(libraryProvider.select((lib) => lib.host(id)));
    final address = visibleName(liveDestination(l, s, host));
    final title = cancelled
        ? l.vigiaCancelled
        : denied
        ? l.vigiaDenied
        : l.cannotConnect(visibleName(s.label));
    final note = rejected
        ? l.vigiaUntrusted(visibleName(s.label))
        : cancelled
        ? l.vigiaCancelledNote
        : statusText(l, s);
    final ink = cancelled
        ? c.textMuted
        : denied
        ? c.danger
        : c.warn;
    final icon = cancelled
        ? Glyph.shield
        : denied
        ? Glyph.triangleAlert
        : kind == FailureKind.network
        ? Glyph.wifiOff
        : Glyph.circleAlert;
    void toHosts() {
      if (s.isDisposed || s.phase != Phase.closed) return;
      final tabs = ref.read(tabsProvider.notifier);
      tabs.closeConnection(s);
      tabs.openPage(PageKind.hosts);
    }

    return OverlayPanel(
      width: 512,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              VigiaIcon(icon, color: ink, size: OwSpace.s10),
              const SizedBox(width: OwSpace.s5),
              Expanded(
                child: Semantics(
                  header: true,
                  liveRegion: true,
                  child: Text(
                    title,
                    style: TextStyle(
                      color: c.text,
                      fontSize: OwText.section,
                      fontWeight: OwWeight.strong,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (!s.isLocal && address.isNotEmpty) ...[
            const SizedBox(height: OwSpace.s5),
            SelectableText(
              address,
              style: monoStyle(context, color: c.textMuted),
            ),
          ],
          const SizedBox(height: OwSpace.s6),
          Text(note, style: TextStyle(color: c.text, height: 1.45)),
          if (kind == FailureKind.network &&
              failure?.net != NetKind.knownHosts) ...[
            const SizedBox(height: OwSpace.s3),
            Text(l.vigiaCheckAddress, style: TextStyle(color: c.textMuted)),
          ],
          if (s.banner case final said?) ...[
            const SizedBox(height: OwSpace.s6),
            ServerSays(said),
          ],
          if (s case final TerminalController t when QueuedCommand.of(t)) ...[
            const SizedBox(height: OwSpace.s6),
            QueuedCommand(t),
          ],
          const SizedBox(height: OwSpace.s8),
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: OwSpace.s4,
            runSpacing: OwSpace.s4,
            children: [
              if (error != null) DetailsButton(error),
              VigiaButton(
                _closeScope(context, ref),
                key: const ValueKey('vigia.closeFailure'),
                tone: VigiaTone.quiet,
                small: true,
                wrap: true,
                onPressed: () => _closeTab(ref),
              ),
              if (!back && host != null)
                VigiaButton(
                  l.vigiaCheckTarget,
                  small: true,
                  wrap: true,
                  key: const ValueKey('vigia.reviewDestination'),
                  onPressed: () async {
                    await showHostEditor(context, ref, id: host.id);
                  },
                ),
              VigiaButton(
                back ? l.vigiaBackHosts : l.tryAgain,
                key: ValueKey(
                  back ? 'vigia.backHosts' : 'vigia.retryConnection',
                ),
                small: true,
                wrap: true,
                tone: VigiaTone.primary,
                onPressed: back ? toHosts : s.start,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
