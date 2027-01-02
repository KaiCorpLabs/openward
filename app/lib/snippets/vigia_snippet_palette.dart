part of 'palette.dart';

extension on _PaletteState {
  double get _extent => 64 * MediaQuery.textScalerOf(context).scale(1);

  void _revealSelected() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final start = _selected * _extent;
    final end = start + _extent;
    final bottom = position.pixels + position.viewportDimension;
    if (start >= position.pixels && end <= bottom) return;
    final offset = start < position.pixels
        ? start
        : end - position.viewportDimension;
    position.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
  }

  Widget _desktop(List<SnippetView> shown) {
    final c = context.ow.colors;
    final l = context.l10n;
    final selected = shown.isEmpty ? -1 : _selected.clamp(0, shown.length - 1);
    final destinations = widget.destinations;
    final broadcast = destinations.length > 1;
    final summary = broadcast
        ? l.runSnippetBroadcast(destinations.length)
        : destinations.first;
    final detail = destinations.join('\n');
    return VigiaPaletteFrame(
      field: Focus(
        onKeyEvent: (node, event) => _key(node, event, shown),
        child: TextField(
          key: const ValueKey('snippets.query'),
          controller: _query,
          autofocus: true,
          style: TextStyle(fontSize: OwText.title, color: c.text),
          onChanged: (_) => _choose(0),
          decoration: InputDecoration(
            hintText: l.findASnippet,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            prefixIcon: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: VigiaIcon(Glyph.squareTerminal, color: c.accentText),
            ),
          ),
        ),
      ),
      destination: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: OwSpace.s10,
          vertical: OwSpace.s5,
        ),
        child: Row(
          children: [
            VigiaIcon(
              broadcast ? Glyph.panelsTopLeft : Glyph.terminal,
              size: OwIcon.normal,
              color: broadcast ? c.warn : c.textMuted,
            ),
            const SizedBox(width: OwSpace.s4),
            Expanded(
              child: Tooltip(
                message: detail,
                excludeFromSemantics: true,
                child: Text(
                  summary,
                  key: const ValueKey('vigia.snippets.destination'),
                  semanticsLabel: broadcast ? '$summary. $detail' : detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: broadcast ? c.warn : c.textMuted,
                    fontSize: OwText.body,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      body: SizedBox(
        height: _extent * shown.length.clamp(2, 7),
        child: shown.isEmpty
            ? Center(
                child: Text(
                  ref.read(snippetsProvider).isEmpty
                      ? l.noSnippetsYet
                      : l.noSnippetMatches,
                  style: TextStyle(color: c.textMuted),
                ),
              )
            : ListView.builder(
                itemExtent: _extent,
                itemCount: shown.length,
                controller: _scroll,
                padding: const EdgeInsets.symmetric(horizontal: OwSpace.s4),
                itemBuilder: (context, i) =>
                    _desktopRow(context, shown[i], selected == i),
              ),
      ),
      footer: (room) => Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: OwSpace.s6,
          vertical: OwSpace.s3,
        ),
        child: Row(
          children: [
            if (room > 300) ...[
              if (room > 490) ...[
                const KeyCap('↑↓'),
                const SizedBox(width: OwSpace.s3),
                Text(
                  l.paletteChoose,
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
                const SizedBox(width: OwSpace.s8),
              ],
              KeyCap(isApple ? '⌥↩' : 'Alt+↩'),
              const SizedBox(width: OwSpace.s3),
              Text(
                l.vigiaInsertText,
                style: TextStyle(fontSize: OwText.small, color: c.textMuted),
              ),
            ],
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: VigiaButton(
                  l.manageSnippets,
                  tone: VigiaTone.link,
                  key: const ValueKey('vigia.snippets.manage'),
                  small: true,
                  onPressed: () {
                    Navigator.pop(context);
                    ref.read(tabsProvider.notifier).openPage(PageKind.snippets);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _desktopRow(BuildContext context, SnippetView s, bool selected) {
    final c = context.ow.colors;
    final l = context.l10n;
    final spec = s.spec;
    final mode = spec.typeOnly ? l.vigiaInsertText : l.vigiaPaletteRun;
    final variables = s.variables.asked;
    final title = visibleName(spec.label);
    final script = visibleName(spec.script);
    final info = [
      title,
      mode,
      if (variables.isNotEmpty) l.vigiaSnippetParameters(variables.length),
      script,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: OwSpace.s1),
      child: VigiaTile(
        key: ValueKey('palette.${spec.label}'),
        selected: selected,
        tooltip: info,
        color: selected ? c.selected : c.raised,
        padding: const EdgeInsets.symmetric(horizontal: OwSpace.s6),
        onTap: () => Navigator.pop(context, (s, false)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.text,
                      fontWeight: OwWeight.strong,
                      fontSize: OwText.lead,
                    ),
                  ),
                  const SizedBox(height: OwSpace.s2),
                  Text(
                    script,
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
            if (variables.isNotEmpty) ...[
              const SizedBox(width: OwSpace.s4),
              Text(
                l.vigiaSnippetParameters(variables.length),
                style: TextStyle(color: c.warn, fontSize: OwText.small),
              ),
            ],
            const SizedBox(width: OwSpace.s7),
            Text(
              mode,
              style: TextStyle(
                color: selected ? c.accentText : c.textMuted,
                fontSize: OwText.body,
                fontWeight: OwWeight.medium,
              ),
            ),
            const SizedBox(width: OwSpace.s4),
            SizedBox(
              width: KeyCap.widthOf(context, '↩'),
              child: selected ? const KeyCap('↩') : null,
            ),
          ],
        ),
      ),
    );
  }
}
