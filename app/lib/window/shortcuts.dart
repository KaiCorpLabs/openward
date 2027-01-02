// Every keyboard shortcut on one sheet (⌘/, Ctrl+Shift+/ elsewhere), with
// a search that finds them by what they do or by their keys; and how a
// tooltip names the shortcut of its button.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/keys.dart';
import '../l10n/l10n.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/widgets.dart';
import 'shortcut_table.dart';

/// `apple` on macOS, `other` elsewhere.
String keysFor(String apple, String other) => macShortcuts ? apple : other;

/// A button's tooltip with its shortcut: «Carpeta nueva (⌘⇧N)».
String withKeys(String text, String keys) => '$text ($keys)';

/// One line of the sheet: what it does and the keys that do it, any of
/// them.
class ShortcutRow {
  const ShortcutRow(this.title, this.keys);

  final String title;
  final List<String> keys;
}

class ShortcutGroup {
  const ShortcutGroup(this.title, this.rows);

  final String title;
  final List<ShortcutRow> rows;
}

/// The shortcuts of the window (`AppShortcut`), and those that the terminal,
/// the SFTP browser and the editors have for themselves, for macOS or not.
List<ShortcutGroup> shortcutGroups(
  AppLocalizations l, {
  bool? apple,
  bool vigia = false,
}) {
  final mac = apple ?? macShortcuts;
  final cs = l.ctrlShiftPrefix;
  // In the SFTP browser and the editors, Ctrl alone elsewhere.
  String c(String key) => mac ? '⌘$key' : 'Ctrl+$key';
  String k(String apple, String other) => mac ? apple : other;
  List<String> of(AppShortcut shortcut) => shortcut.labels(l, apple: mac);
  // Without a line if this keyboard has no keys for it.
  List<ShortcutRow> rows(List<(String, AppShortcut)> all) => [
    for (final (title, shortcut) in all)
      if (of(shortcut) case final keys when keys.isNotEmpty)
        ShortcutRow(title, keys),
  ];
  // The four arrows at once: they only differ in the key.
  final arrows = mac ? AppShortcut.focusLeft.mac : AppShortcut.focusLeft.pc;
  return [
    ShortcutGroup(l.shortcutsWindow, [
      ...rows([
        (l.shortcutPalette, AppShortcut.palette),
        (l.openLocal, AppShortcut.openLocal),
        (l.newHost, AppShortcut.newHost),
        (l.shortcutHosts, AppShortcut.hosts),
        (l.logs, AppShortcut.logs),
        (vigia ? l.vigiaCloseShortcut : l.closeTab, AppShortcut.closeTab),
        (vigia ? l.vigiaReopenLayout : l.reopenTab, AppShortcut.reopenTab),
        (l.toggleSidebar, AppShortcut.toggleSidebar),
        (l.settings, AppShortcut.settings),
        (l.vaultLock, AppShortcut.lockVault),
        (l.shortcutsTitle, AppShortcut.shortcuts),
      ]),
      // Of the row that has the keyboard, in any list.
      ShortcutRow(l.shortcutMenu, [
        k('⇧F10', '${l.shiftPrefix}F10'),
        if (!mac) l.keyMenu,
      ]),
    ]),
    ShortcutGroup(
      l.shortcutsTabs,
      rows([
        (l.shortcutNextTab, AppShortcut.nextTab),
        (l.shortcutPreviousTab, AppShortcut.previousTab),
        // Off macOS with the left Alt: the right one is AltGr.
        (l.shortcutGoToTab, AppShortcut.goToTab),
        (l.shortcutLastTab, AppShortcut.lastTab),
      ]),
    ),
    ShortcutGroup(l.shortcutsPanes, [
      ...rows([
        (l.splitRight, AppShortcut.splitRight),
        (l.splitDown, AppShortcut.splitDown),
        (l.maximizePane, AppShortcut.maximizePane),
        (l.equalizePanes, AppShortcut.equalizePanes),
        (l.growPane, AppShortcut.growPane),
        (l.shrinkPane, AppShortcut.shrinkPane),
      ]),
      ShortcutRow(l.shortcutGoToPane, [
        arrows.first.label(l, mac: mac, key: '←↑↓→'),
      ]),
      ...rows([(l.paletteBroadcast, AppShortcut.broadcast)]),
    ]),
    ShortcutGroup(l.shortcutsForms, [
      ShortcutRow(l.save, [c('↩')]),
      ShortcutRow(l.close, ['Esc']),
      if (vigia) ...[
        ShortcutRow(l.vigiaQuickAction, ['/']),
        ShortcutRow(l.vigiaDetails, ['F6']),
      ],
      ShortcutRow(l.shortcutConnectTyped, [k('⌥↩', 'Alt+↩')]),
    ]),
    ShortcutGroup(l.shortcutsTerminal, [
      ...rows([(l.findInTerminal, AppShortcut.find)]),
      // Enter is the search box's own.
      ShortcutRow(l.shortcutFindOlder, ['↩', ...of(AppShortcut.findOlder)]),
      ShortcutRow(l.shortcutFindNewer, [
        k('⇧↩', '${l.shiftPrefix}↩'),
        ...of(AppShortcut.findNewer),
      ]),
      ...rows([
        (l.copy, AppShortcut.copy),
        (l.paste, AppShortcut.paste),
        (l.selectAllText, AppShortcut.selectAll),
      ]),
      ShortcutRow(l.shortcutHistoryPage, [
        k('⇧⇞', '${l.shiftPrefix}${l.keyBarPageUp}'),
        k('⇧⇟', '${l.shiftPrefix}${l.keyBarPageDown}'),
      ]),
      ShortcutRow(l.shortcutHistoryEnds, [
        k('⇧↖', '${l.shiftPrefix}${l.keyBarHome}'),
        k('⇧↘', '${l.shiftPrefix}${l.keyBarEnd}'),
      ]),
      ...rows([
        (l.snippets, AppShortcut.snippets),
        (l.openSftp, AppShortcut.openSftp),
        (l.shortcutTextBigger, AppShortcut.textBigger),
        (l.shortcutTextSmaller, AppShortcut.textSmaller),
        (l.shortcutTextReset, AppShortcut.textReset),
      ]),
    ]),
    ShortcutGroup('SFTP', [
      ShortcutRow(l.filterFolder, [c('F')]),
      ShortcutRow(l.upOneLevel, [c('↑'), k('⌫', l.keyBackspace)]),
      ShortcutRow(l.reload, [c('R'), 'F5']),
      ShortcutRow(l.newFolder, [k('⌘⇧N', '${cs}N')]),
      ShortcutRow(l.rename, ['F2']),
      ShortcutRow(l.shortcutPermissions, [c('I')]),
      ShortcutRow(l.delete, [k('⌘⌫', l.keyDelete), if (mac) l.keyDelete]),
      ShortcutRow(l.selectAllText, [c('A')]),
      ShortcutRow(l.shortcutCopyAcross, [c('↩')]),
      ShortcutRow(l.copyPaths(1), [k('⌘⌥C', '${cs}C')]),
      ShortcutRow(l.goToPath, [k('⌘⇧G', 'Ctrl+L')]),
      ShortcutRow(l.shortcutHidden, [k('⌘⇧.', 'Ctrl+H')]),
      ShortcutRow(l.shortcutSwitchSide, ['Tab']),
      ShortcutRow(l.shortcutRegions, ['F6', k('⇧F6', '${l.shiftPrefix}F6')]),
    ]),
  ];
}

/// Lowercase and without accents, to find «búsqueda» by «busqueda».
String _fold(String s) {
  const from = 'áàäâéèëêíìïîóòöôúùüûñç';
  const to = 'aaaaeeeeiiiioooouuuunc';
  final out = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    out.write(i < 0 ? ch : to[i]);
  }
  return out.toString();
}

/// The groups with only the lines that match `query`, by what they do or
/// by their keys; the groups left empty go.
List<ShortcutGroup> filterShortcuts(List<ShortcutGroup> groups, String query) {
  final q = _fold(query.trim());
  if (q.isEmpty) return groups;
  bool keyed(ShortcutRow r) => r.keys.any((k) => _fold(k).contains(q));
  return [
    for (final g in groups)
      if ([
            for (final r in g.rows)
              if (_fold(r.title).contains(q) || keyed(r)) r,
          ]
          case final rows when rows.isNotEmpty)
        ShortcutGroup(g.title, rows),
  ];
}

bool _open = false;

/// Shows the sheet; once, however many keys asked for it.
Future<void> showShortcuts(BuildContext context) async {
  if (_open) return;
  _open = true;
  try {
    await showDialog<void>(
      context: context,
      builder: (_) => const ShortcutsSheet(),
    );
  } finally {
    _open = false;
  }
}

class ShortcutsSheet extends StatefulWidget {
  const ShortcutsSheet({super.key});

  @override
  State<ShortcutsSheet> createState() => _ShortcutsSheetState();
}

class _ShortcutsSheetState extends State<ShortcutsSheet> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final groups = filterShortcuts(
      shortcutGroups(l, vigia: Vigia.of(context)),
      _query.text,
    );
    // Two columns when there is room: the window's on the left, the
    // terminal's and the SFTP browser's on the right.
    final split = groups.indexWhere((g) => g.title == l.shortcutsTerminal);
    Widget column(List<ShortcutGroup> gs) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final g in gs) _Group(g)],
    );
    return CallbackShortcuts(
      // Also with the cursor in the search, which would keep Esc otherwise.
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.maybePop(context),
      },
      child: Dialog(
        key: const ValueKey('shortcuts'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 640),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  OwSpace.s10,
                  OwSpace.s7,
                  OwSpace.s4,
                  OwSpace.s4,
                ),
                child: Row(
                  children: [
                    Icon(Icons.keyboard_outlined, size: 18, color: c.textMuted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l.shortcutsTitle,
                        style: const TextStyle(
                          fontSize: OwText.title,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: withKeys(l.close, 'Esc'),
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: OwSpace.s10),
                child: TextField(
                  key: const ValueKey('shortcuts.search'),
                  controller: _query,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  style: fieldTextStyle(context),
                  decoration: InputDecoration(
                    isDense: OwSize.dense,
                    hintText: l.shortcutsSearch,
                    prefixIcon: Icon(
                      Icons.search,
                      size: 16,
                      color: c.textSubtle,
                    ),
                    prefixIconConstraints: const BoxConstraints(minWidth: 34),
                  ),
                ),
              ),
              Flexible(
                child: groups.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(OwSpace.s14),
                        child: Text(
                          l.shortcutsNone(_query.text.trim()),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c.textMuted),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, box) => SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(
                            OwSpace.s10,
                            OwSpace.s4,
                            OwSpace.s10,
                            OwSpace.s10,
                          ),
                          child: box.maxWidth >= 640 && split > 0
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: column(groups.sublist(0, split)),
                                    ),
                                    const SizedBox(width: 32),
                                    Expanded(
                                      child: column(groups.sublist(split)),
                                    ),
                                  ],
                                )
                              : column(groups),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.group);

  final ShortcutGroup group;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: OwSpace.s7),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(group.title),
        const SizedBox(height: 4),
        for (final r in group.rows)
          Semantics(
            // Read as one: «Dividir a la derecha, ⌘D».
            label: '${r.title}, ${r.keys.join(', ')}',
            excludeSemantics: true,
            child: Padding(
              key: ValueKey('shortcut.${r.title}'),
              padding: const EdgeInsets.symmetric(vertical: OwSpace.s2),
              child: LayoutBuilder(
                builder: (context, box) => Row(
                  children: [
                    Expanded(
                      child: Text(
                        r.title,
                        style: const TextStyle(fontSize: OwText.body),
                      ),
                    ),
                    const SizedBox(width: 12),
                    // Two long ones go one under the other rather than off
                    // the sheet («Ctrl+Mayús+Alt+L», with big text).
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6),
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 4,
                        runSpacing: 4,
                        children: [for (final k in r.keys) KeyCap(k)],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
