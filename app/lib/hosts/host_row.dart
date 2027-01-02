// A host in a list: its row or card on the «Hosts» page, its row in the
// sidebar, and there that of an address that is not saved. What is done to
// it, in words and with Enter, and its star are the same in both.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../core/platform.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import '../tabs/drag.dart';
import '../terminal/controller.dart';
import '../ui/double_click.dart';
import '../ui/environment.dart';
import '../ui/focus_ring.dart';
import '../ui/page.dart';
import '../ui/row_keys.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'host_actions.dart';
import 'status.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_destination.dart';
import '../window/shortcuts.dart' show withKeys;
import '../ui/vigia_host.dart';
import 'vigia_inspector.dart';

part 'vigia_host_item.dart';

/// What a screen reader can do to a host from its row.
Map<CustomSemanticsAction, VoidCallback> hostSemantics(
  AppLocalizations l,
  HostActions a,
  HostView h,
) => {
  CustomSemanticsAction(label: l.connect): () => a.connect(h),
  if (overSsh(h)) CustomSemanticsAction(label: l.openSftp): () => a.sftp(h),
  CustomSemanticsAction(label: l.editEllipsis): () => a.editHost(id: h.id),
  CustomSemanticsAction(
    label: h.favorite == null ? l.addFavorite : l.removeFavorite,
  ): () =>
      a.toggleFavorite(h),
};

/// Enter on a row, either of them.
Map<ShortcutActivator, VoidCallback> _onEnter(VoidCallback connect) => {
  const SingleActivator(LogicalKeyboardKey.enter): connect,
  const SingleActivator(LogicalKeyboardKey.numpadEnter): connect,
};

/// The star to press of `h`; its `key` goes before the host's name.
Widget _favoriteButton(
  BuildContext context,
  HostView h,
  HostActions actions, {
  required String key,
  required double size,
}) {
  final l = context.l10n;
  final c = context.ow.colors;
  final on = h.favorite != null;
  return SizedBox.square(
    dimension: OwSize.control(28),
    child: IconButton(
      key: ValueKey('$key.${h.label}'),
      tooltip: on ? l.removeFavorite : l.addFavorite,
      padding: EdgeInsets.zero,
      iconSize: size,
      color: on ? c.warn : c.textSubtle,
      icon: Icon(on ? Icons.star_rounded : Icons.star_outline_rounded),
      onPressed: () => actions.toggleFavorite(h),
    ),
  );
}

/// How long ago `at` was, in ms since the epoch.
String _agoSince(AppLocalizations l, int at) => agoText(
  l,
  DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(at)),
);

/// When something of the sidebar was last connected, at its row's end.
Widget agoLabel(BuildContext context, int at) => Text(
  _agoSince(context.l10n, at),
  style: TextStyle(fontSize: OwText.small, color: context.ow.colors.textMuted),
);

/// Which columns the list has room for, of those that say something.
class HostColumns {
  const HostColumns(
    this.width, {
    required bool hasEnvironment,
    required bool hasSystem,
  }) : star = width >= 480,
       address = width >= 620,
       environment = width >= 760 && hasEnvironment,
       system = width >= 900 && hasSystem;

  final double width;

  /// The star to press. Without it (a phone), the favorites show theirs by
  /// the name, and the menu of a long press changes it.
  final bool star;
  final bool address;
  final bool environment;
  final bool system;
}

/// The list's column titles.
class ColumnTitles extends StatelessWidget {
  const ColumnTitles({super.key, required this.cols});

  final HostColumns cols;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: c.textSubtle,
      fontSize: OwText.small,
      letterSpacing: 0.6,
    );
    Text t(String s) => Text(s.toUpperCase(), style: style, maxLines: 1);
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          OwSpace.s6,
          0,
          OwSpace.s6,
          OwSpace.s3,
        ),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        child: _cells(
          cols,
          star: const SizedBox.shrink(),
          badge: const SizedBox.shrink(),
          name: t(l.hostsColName),
          address: t(l.hostsColAddress),
          system: t(l.hostsColSystem),
          env: t(l.hostsColEnvironment),
          dot: const SizedBox.shrink(),
          trailing: Align(
            alignment: Alignment.centerRight,
            child: t(l.hostsColLast),
          ),
        ),
      ),
    );
  }
}

/// A row's cells, in the columns there is room for.
Widget _cells(
  HostColumns cols, {
  required Widget star,
  required Widget badge,
  required Widget name,
  required Widget address,
  required Widget system,
  required Widget env,
  required Widget dot,
  required Widget trailing,
  double indent = 0,
}) => Row(
  children: [
    SizedBox(width: indent),
    if (cols.star) ...[
      SizedBox(width: OwSize.control(28), child: star),
      const SizedBox(width: 6),
    ],
    SizedBox(width: 32, child: badge),
    const SizedBox(width: 12),
    Expanded(flex: 12, child: name),
    if (cols.address) ...[
      const SizedBox(width: 12),
      Expanded(flex: 15, child: address),
    ],
    if (cols.system) ...[
      const SizedBox(width: 12),
      SizedBox(width: 120, child: system),
    ],
    if (cols.environment) ...[
      const SizedBox(width: 12),
      SizedBox(width: 110, child: env),
    ],
    const SizedBox(width: 12),
    SizedBox(width: 10, child: dot),
    const SizedBox(width: 12),
    // The buttons of a hover need the most; a phone has none.
    SizedBox(width: cols.star ? 196 : 84, child: trailing),
  ],
);

/// A host as a row or a card: a click picks it and leaves the keyboard on
/// it, a double click or Enter connects; ⌥Enter opens its files, E its
/// editor, F stars it. Dragged to the tab bar, it opens there.
class HostItem extends StatefulWidget {
  const HostItem({
    super.key,
    required this.host,
    required this.card,
    required this.depth,
    required this.cols,
    required this.sessions,
    required this.last,
    required this.selected,
    required this.node,
    this.docked = false,
    required this.onSelect,
    required this.actions,
  });

  final HostView host;
  final bool card;
  final int depth;
  final HostColumns cols;

  /// Its open sessions.
  final List<TerminalController> sessions;

  /// When it was last connected, in ms since the epoch.
  final int? last;
  final bool selected;

  /// What takes the keyboard in it.
  final FocusNode node;
  final VoidCallback onSelect;
  final bool docked;
  final HostActions actions;

  @override
  State<HostItem> createState() => _HostItemState();
}

class _HostItemState extends State<HostItem> {
  bool _hovered = false;
  final _clicks = DoubleClicks();

  @override
  void initState() {
    super.initState();
    KeyboardMode.active.addListener(_onKeyboard);
  }

  @override
  void dispose() {
    KeyboardMode.active.removeListener(_onKeyboard);
    _clicks.dispose();
    super.dispose();
  }

  /// The first key on a row that was clicked shows its buttons, for Tab to
  /// go to them. They do not go with a press of the pointer: it may be on
  /// one of them.
  void _onKeyboard() {
    if (KeyboardMode.active.value && widget.node.hasFocus) setState(() {});
  }

  /// A click on it, with either button.
  void _pick() {
    // A phone's keyboard, if it is up, stays.
    if (!touchFirst) widget.node.requestFocus();
    widget.onSelect();
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final h = widget.host;
    final a = widget.actions;
    final radius = widget.card ? ow.shape.radiusLarge : ow.shape.row;
    final item = InkWell(
      key: ValueKey('hosts.${widget.card ? 'card' : 'row'}.${h.label}'),
      borderRadius: BorderRadius.circular(radius),
      focusNode: widget.node,
      // Tab and the arrows pick it too.
      onFocusChange: (focused) {
        setState(() {});
        if (focused) widget.onSelect();
      },
      onTapDown: (_) => _clicks.down(h.id),
      onTapCancel: _clicks.cancel,
      // A tap connects on a phone, as a double click does here.
      onTap: touchFirst
          ? () {
              widget.onSelect();
              a.connect(h);
            }
          : () {
              _pick();
              if (_clicks.second(h.id)) a.connect(h);
            },
      child: Vigia.of(context)
          ? _destination(context)
          : widget.card
          ? _card(context)
          : _row(context),
    );
    return WindowDraggable(
      data: HostDrag(h),
      onStarted: Vigia.of(context) ? _clicks.reset : null,
      subtitle: hostAddress(h),
      child: GestureDetector(
        excludeFromSemantics: true,
        onSecondaryTapDown: (d) {
          _pick();
          unawaited(a.menu(d.globalPosition, _hostMenu(context)));
        },
        // A touch screen's right click.
        onLongPressStart: touchFirst
            ? ((d) {
                widget.onSelect();
                unawaited(a.menu(d.globalPosition, _hostMenu(context)));
              })
            : null,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: RowKeys(
            focusNode: widget.node,
            onMenu: (at) => unawaited(a.menu(at, _hostMenu(context))),
            bindings: {
              ..._onEnter(() => a.connect(h)),
              const SingleActivator(LogicalKeyboardKey.enter, alt: true): () =>
                  a.sftp(h),
              // Held down, they are still for one host, and once.
              const CharacterActivator('e', includeRepeats: false): () =>
                  a.editHost(id: h.id),
              const CharacterActivator('f', includeRepeats: false): () =>
                  a.toggleFavorite(h),
            },
            builder: (context, _) => FocusOutline(
              radius: radius,
              child: Padding(
                padding: EdgeInsets.only(bottom: widget.card ? 0 : OwSpace.s1),
                child: Material(
                  color: widget.selected
                      ? c.selected
                      : widget.card
                      ? c.raised
                      : _hovered
                      ? c.hover
                      : Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(radius),
                    side: Vigia.of(context) && widget.selected
                        ? BorderSide(
                            color: Color.alphaBlend(
                              c.accent.withValues(alpha: .35),
                              c.border,
                            ),
                          )
                        : widget.card
                        ? BorderSide(color: c.outline)
                        : BorderSide.none,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: MergeSemantics(
                    child: Semantics(
                      button: true,
                      selected: widget.selected,
                      customSemanticsActions: hostSemantics(l, a, h),
                      child: item,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _star(BuildContext context) => _favoriteButton(
    context,
    widget.host,
    widget.actions,
    key: 'hosts.star',
    size: 17,
  );

  /// How it is doing and when it was last used, if it is known; on hover or
  /// with the keyboard on it, its actions instead.
  Widget _trailing(BuildContext context, {required bool compact}) {
    final l = context.l10n;
    final c = context.ow.colors;
    final h = widget.host;
    final a = widget.actions;
    final keyboard = widget.node.hasFocus && KeyboardMode.active.value;
    if (!touchFirst && (_hovered || keyboard)) {
      Widget small(String key, IconData icon, String tip, VoidCallback f) =>
          SizedBox.square(
            dimension: OwSize.control(28),
            child: IconButton(
              key: ValueKey('hosts.$key.${h.label}'),
              tooltip: tip,
              padding: EdgeInsets.zero,
              iconSize: 15,
              style: IconButton.styleFrom(
                side: BorderSide(color: c.control),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(context.ow.shape.radius),
                ),
              ),
              icon: Icon(icon),
              onPressed: f,
            ),
          );
      return Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          FilledButton(
            key: ValueKey('hosts.connect.${h.label}'),
            onPressed: () => a.connect(h),
            style: compactButtonStyle(context, filled: true),
            child: Text(l.connect),
          ),
          if (!compact) ...[
            if (overSsh(h)) ...[
              const SizedBox(width: 6),
              small('sftp', Icons.folder_outlined, l.openSftp, () => a.sftp(h)),
            ],
            const SizedBox(width: 4),
            small(
              'edit',
              Icons.edit_outlined,
              l.editEllipsis,
              () => a.editHost(id: h.id),
            ),
          ],
        ],
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge(widget.sessions),
      builder: (context, _) {
        final status = hostStatus(widget.sessions);
        final last = widget.last;
        return Text(
          status == Status.connected
              ? l.hostsOpenNow
              : status == Status.warning || status == Status.connecting
              ? hostStatusText(l, status)
              // The list of the recent ones is short, and can be off: that it
              // is not there does not mean never.
              : last == null
              ? ''
              : _agoSince(l, last),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.right,
          style: TextStyle(fontSize: OwText.small, color: c.textMuted),
        );
      },
    );
  }

  Widget _dot() => widget.sessions.isEmpty
      ? const SizedBox.shrink()
      : ListenableBuilder(
          listenable: Listenable.merge(widget.sessions),
          builder: (context, _) =>
              Center(child: StatusDot(hostStatus(widget.sessions))),
        );

  Widget _row(BuildContext context) {
    final c = context.ow.colors;
    final h = widget.host;
    final env = h.environment;
    final stacked =
        !touchFirst &&
        (!widget.cols.address || (env != null && !widget.cols.environment));
    if (stacked) return _compactDestination(context);
    return SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: OwSpace.s6),
        child: _cells(
          widget.cols,
          indent: widget.depth * 16.0,
          star: _star(context),
          badge: SystemBadge(code: h.system?.code, env: env),
          name: Row(
            children: [
              Flexible(
                child: Text(
                  h.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
              if (!widget.cols.star && h.favorite != null)
                Padding(
                  padding: const EdgeInsets.only(left: OwSpace.s2),
                  child: Icon(Icons.star_rounded, size: 14, color: c.warn),
                ),
              for (final t in h.tags.take(2))
                Padding(
                  padding: const EdgeInsets.only(left: OwSpace.s3),
                  child: Pill.tag(t),
                ),
            ],
          ),
          address: Text(
            hostAddress(h),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: monoStyle(context, size: 12),
          ),
          system: Text(
            switch (h.system) {
              final s? => systemText(context.l10n, s),
              null => '—',
            },
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          ),
          env: Align(
            alignment: Alignment.centerLeft,
            child: env == null
                ? Text('—', style: TextStyle(color: c.textSubtle))
                : Semantics(
                    label: shownEnv(context.l10n, env).name,
                    child: EnvChip(env),
                  ),
          ),
          dot: _dot(),
          trailing: Align(
            alignment: Alignment.centerRight,
            child: _trailing(context, compact: false),
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    final h = widget.host;
    final env = h.environment;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 2,
          color: env == null ? c.border : envColors(c, env.color).fg,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            OwSpace.s6,
            OwSpace.s5,
            OwSpace.s4,
            OwSpace.s5,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SystemBadge(code: h.system?.code, env: env, size: 28),
                  const Spacer(),
                  _dot(),
                  const SizedBox(width: 6),
                  _star(context),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                h.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                hostAddress(h),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoStyle(context, size: 12),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: OwSize.control(28),
                child: Row(
                  children: [
                    if (env != null)
                      Semantics(
                        label: shownEnv(l, env).name,
                        child: EnvChip(env),
                      ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _trailing(context, compact: true),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A saved host in the sidebar: a click picks it, a double click or Enter
/// connects in a new tab; dragged onto a terminal it opens in a pane there.
class HostRow extends StatelessWidget {
  const HostRow({
    super.key,
    required this.host,
    required this.sessions,
    required this.at,
    required this.selected,
    required this.clicks,
    required this.onSelect,
    required this.actions,
  });

  final HostView host;

  /// Its open sessions.
  final List<TerminalController> sessions;

  /// When it was last connected, for the recent ones.
  final int? at;
  final bool selected;

  /// One for all the rows: a click on another in between is no double one.
  final DoubleClicks clicks;
  final VoidCallback onSelect;

  /// Those of the sidebar: the row can go with what it does.
  final HostActions actions;

  @override
  Widget build(BuildContext context) {
    final h = host;
    final ow = context.ow;
    final l = context.l10n;
    void menu(Offset at) {
      onSelect();
      unawaited(actions.menu(at, actions.hostMenu(h)));
    }

    return WindowDraggable(
      data: HostDrag(h),
      subtitle: hostAddress(h),
      child: GestureDetector(
        excludeFromSemantics: true,
        onSecondaryTapDown: (d) => menu(d.globalPosition),
        // A touch screen's right click.
        onLongPressStart: touchFirst ? (d) => menu(d.globalPosition) : null,
        child: Padding(
          padding: const EdgeInsets.only(bottom: OwSpace.s1),
          child: Material(
            color: selected ? ow.colors.selected : Colors.transparent,
            shadowColor: Colors.black26,
            elevation: selected && !ow.colors.dark ? 1 : 0,
            borderRadius: BorderRadius.circular(ow.shape.row),
            // Enter connects, but not from the star; the row is named by its
            // status, label and address, with «connect» among its actions.
            child: RowKeys(
              bindings: _onEnter(() => actions.connect(h)),
              onMenu: menu,
              builder: (context, node) => FocusOutline(
                child: MergeSemantics(
                  child: Semantics(
                    button: true,
                    selected: selected,
                    customSemanticsActions: hostSemantics(l, actions, h),
                    child: _ink(context, node),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _ink(BuildContext context, FocusNode node) {
    final h = host;
    final ow = context.ow;
    final l = context.l10n;
    final env = h.environment;
    final system = h.system;
    return _Hovered(
      builder: (hovered) => InkWell(
        key: ValueKey('sidebar.host.${h.label}'),
        focusNode: node,
        borderRadius: BorderRadius.circular(ow.shape.row),
        onTapDown: (_) => clicks.down(h.id),
        onTapCancel: clicks.cancel,
        // A tap connects on a phone, as a double click does here.
        onTap: touchFirst
            ? () {
                onSelect();
                actions.connect(h);
              }
            : () {
                onSelect();
                if (clicks.second(h.id)) actions.connect(h);
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: OwSpace.s4,
            vertical: OwSpace.s3,
          ),
          child: Row(
            children: [
              SystemBadge(code: system?.code, env: env),
              // Read with the row: «Debian 12, Producción».
              Semantics(
                label: [
                  if (system != null) systemText(l, system),
                  if (env != null) shownEnv(l, env).name,
                ].join(', '),
                child: const SizedBox(width: 10),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // The name and its mark, in words as well as color.
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            h.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                        ),
                        if (env != null) ...[
                          const SizedBox(width: 6),
                          ExcludeSemantics(child: EnvChip(env)),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      hostAddress(h),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoStyle(context, size: 12),
                    ),
                  ],
                ),
              ),
              // On hover, the star; otherwise how its tabs are doing, or
              // when it was last used.
              if (hovered)
                _favoriteButton(
                  context,
                  h,
                  actions,
                  key: 'host.favorite',
                  size: 16,
                )
              else if (sessions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: OwSpace.s4),
                  child: HostStatusDot(sessions),
                )
              else if (at case final at?)
                Padding(
                  padding: const EdgeInsets.only(left: OwSpace.s4),
                  child: agoLabel(context, at),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An address connected to without saving it: a double click or Enter
/// connects again; its menu saves it.
class AddressRow extends StatelessWidget {
  const AddressRow({
    super.key,
    required this.id,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.oneClick,
    required this.clicks,
    required this.onConnect,
    required this.onSave,
    required this.actions,
  });

  /// What its key says, and its clicks are told by.
  final String id;
  final String title;
  final String subtitle;
  final Widget trailing;

  /// A single click connects, also with a mouse.
  final bool oneClick;

  /// One for all the rows, as in [HostRow].
  final DoubleClicks clicks;
  final VoidCallback onConnect;
  final VoidCallback onSave;

  /// Those of the sidebar: the row can go with what it does.
  final HostActions actions;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final l = context.l10n;
    void menu(Offset at) => unawaited(
      actions.menu(at, [
        actions.item(l.connect, onConnect),
        actions.item(l.saveAsHost, onSave),
      ]),
    );
    return GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapDown: (d) => menu(d.globalPosition),
      // A touch screen's right click.
      onLongPressStart: touchFirst ? (d) => menu(d.globalPosition) : null,
      child: Padding(
        padding: const EdgeInsets.only(bottom: OwSpace.s1),
        child: RowKeys(
          bindings: _onEnter(onConnect),
          onMenu: menu,
          builder: (context, node) => FocusOutline(
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(ow.shape.row),
              child: MergeSemantics(
                child: Semantics(
                  button: true,
                  // Where a click only selects and a double click connects,
                  // a screen reader's tap connects.
                  onTap: onConnect,
                  customSemanticsActions: {
                    CustomSemanticsAction(label: l.connect): onConnect,
                    CustomSemanticsAction(label: l.saveAsHost): onSave,
                  },
                  child: InkWell(
                    key: ValueKey(id),
                    focusNode: node,
                    borderRadius: BorderRadius.circular(ow.shape.row),
                    onTapDown: (_) => clicks.down(id),
                    onTapCancel: clicks.cancel,
                    onTap: oneClick || touchFirst
                        ? onConnect
                        : () {
                            if (clicks.second(id)) onConnect();
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: OwSpace.s4,
                        vertical: OwSpace.s3,
                      ),
                      child: Row(
                        children: [
                          const SystemBadge(code: '?'),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: monoStyle(context, size: 12),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          trailing,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether the mouse is over its child.
class _Hovered extends StatefulWidget {
  const _Hovered({required this.builder});

  final Widget Function(bool hovered) builder;

  @override
  State<_Hovered> createState() => _HoveredState();
}

class _HoveredState extends State<_Hovered> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: widget.builder(_hovered),
  );
}
