// What an editor takes from the library, a group or a host, out of a list
// that may be long.

import 'package:flutter/material.dart';

import '../../core/match.dart';
import '../../core/providers.dart';
import '../../l10n/l10n.dart';
import '../../src/rust/api/vault.dart';
import '../../ui/search_picker.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';
import '../host_actions.dart' show hostAddress;

/// A field whose value is chosen in a dialog, that [onTap] opens. It looks
/// like a dropdown, with no list of its own to build.
class PickerField extends StatelessWidget {
  const PickerField({
    super.key,
    required this.label,
    required this.onTap,
    this.value,
    this.hint,
  });

  /// What it is, for a screen reader.
  final String label;

  /// What is chosen; without it, [hint] shows.
  final String? value;
  final String? hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final style = fieldTextStyle(context);
    return Semantics(
      container: true,
      button: true,
      label: label,
      value: value,
      // It hides the InkWell's own: the action goes here.
      onTap: onTap,
      excludeSemantics: true,
      child: FocusOutline(
        radius: ow.shape.radius,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(ow.shape.radius),
            onTap: onTap,
            child: InputDecorator(
              decoration: const InputDecoration(),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      value ?? hint ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: value == null
                          ? style.copyWith(color: c.textSubtle)
                          : style,
                    ),
                  ),
                  Icon(Icons.arrow_drop_down, color: c.textMuted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks for one of `hosts`, found as everywhere else. Its id, or null if
/// cancelled.
Future<String?> pickHost(
  BuildContext context,
  Library library, {
  required Iterable<HostView> hosts,
  required String title,
}) async {
  final l = context.l10n;
  PickerItem<String> item(HostView h) =>
      PickerItem(value: h.id, title: h.label, detail: hostAddress(h));
  final chosen = await pickOne<String>(
    context,
    title: title,
    hint: l.searchHosts,
    nothing: l.noResults,
    items: [for (final h in hosts) item(h)],
    find: (query) => [
      for (final h in HostMatcher(query, library).filter(hosts)) item(h),
    ],
  );
  return chosen?.value;
}

/// Asks for a group, by its path, or for `none` of them, which goes first.
/// Null if cancelled; the record tells that from no group. `excluding`
/// leaves out a group and all that is in it.
Future<({String? value})?> pickGroup(
  BuildContext context,
  Library library, {
  required String? chosen,
  required String title,
  required String none,
  String? excluding,
}) {
  final l = context.l10n;
  return pickOne<String?>(
    context,
    title: title,
    hint: l.searchGroups,
    nothing: l.noGroupMatches,
    items: [
      PickerItem(value: null, title: none),
      for (final (id, path) in groupChoices(library, excluding: excluding))
        PickerItem(value: id, title: path),
    ],
    chosen: {chosen},
  );
}

/// The groups with their path: `prod / eu`.
List<(String, String)> groupChoices(Library library, {String? excluding}) {
  final out = <(String, String)>[];
  void walk(String? parent, String prefix) {
    for (final g in library.groupsIn(parent)) {
      if (g.id == excluding) continue;
      final name = prefix.isEmpty ? g.name : '$prefix / ${g.name}';
      out.add((g.id, name));
      walk(g.id, name);
    }
  }

  walk(null, '');
  return out;
}

/// The path of one group, as [groupChoices] has it; null if there is no
/// such group.
String? groupPath(Library library, String? id) {
  final names = <String>[];
  final seen = <String>{};
  while (id != null && seen.add(id)) {
    final g = library.group(id);
    if (g == null) break;
    names.add(g.name);
    id = g.parentId;
  }
  return names.isEmpty ? null : names.reversed.join(' / ');
}
