import '../core/library.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/vigia_host.dart';
import '../l10n/l10n.dart';
import '../ui/tokens.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_dialog.dart';
import 'drag.dart' show paneTitle;
import 'session_navigation.dart';
import 'tabs.dart';

/// Never clip the ordinal that distinguishes panes with the same title.
/// The full title is available on hover and to assistive technologies.
class VigiaPaneName extends StatelessWidget {
  const VigiaPaneName({
    super.key,
    required this.base,
    required this.name,
    required this.style,
    this.showTooltip = true,
  });
  final String base;
  final String name;
  final TextStyle style;
  final bool showTooltip;

  @override
  Widget build(BuildContext context) {
    final suffix = name.startsWith('$base ') ? name.substring(base.length) : '';
    final text = Semantics(
      label: name,
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, box) {
          if (suffix.isNotEmpty &&
              box.maxWidth <
                  MediaQuery.textScalerOf(context)
                          .scale(style.fontSize ?? OwText.body) *
                      suffix.length) {
            return FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(suffix.trimLeft(), style: style),
            );
          }
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  suffix.isEmpty ? name : base,
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (suffix.isNotEmpty)
                Text(
                  suffix,
                  key: const ValueKey('vigia.pane.number'),
                  style: style,
                  maxLines: 1,
                ),
            ],
          );
        },
      ),
    );
    return showTooltip
        ? Tooltip(message: name, excludeFromSemantics: true, child: text)
        : text;
  }
}

/// Keep the broadcast warning and the action that stops it on screen,
/// even with a lot of panes, a very long alias or a large text setting.
class VigiaBroadcastLabel extends StatelessWidget {
  const VigiaBroadcastLabel({
    super.key,
    required this.panes,
    required this.full,
    required this.color,
  });
  final Panes panes;
  final String full;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: color, fontWeight: OwWeight.strong);
    return LayoutBuilder(
      builder: (context, area) {
        final width = area.maxWidth / MediaQuery.textScalerOf(context).scale(1);
        if (width > 300 && full.length * 8 < width * 1.6) {
          return Text(
            full,
            style: style,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          );
        }
        final l = context.l10n;
        final names = paneNames(panes, (p) => paneTitle(context, p));
        final active = panes.leaves.where(panes.receives);
        final count = Text(
          l.vigiaBroadcastCount(active.length, panes.leaves.length),
          style: style,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        Widget label(Pane p) => VigiaPaneName(
          name: names[p]!,
          base: paneTitle(context, p),
          style: style,
        );
        if (width < 280) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [count, if (active.length == 1) label(active.single)],
          );
        }
        return Row(
          children: [
            count,
            if (active.length <= 3)
              for (final pane in active) ...[
                const SizedBox(width: OwSpace.s8),
                Flexible(child: label(pane)),
              ],
          ],
        );
      },
    );
  }
}

/// Read-only. A live list prevents the window from reporting a recipient
/// that disappeared while the user checked where their typing would go.
Future<void> showVigiaRecipients(
  BuildContext context,
  SessionTab tab,
) => showDialog<void>(
  context: context,
  builder: (context) => Consumer(
    builder: (context, ref, _) {
      final l = context.l10n;
      final c = context.ow.colors;
      final open = ref.watch(tabsProvider.select((s) => s.tabs.contains(tab)));
      final library = ref.watch(libraryProvider);
      return VigiaDialog(
        title: l.vigiaRecipients,
        icon: Glyph.list,
        actions: [
          VigiaButton(l.close, onPressed: () => Navigator.of(context).pop()),
        ],
        body: !open
            ? Text(l.vigiaClosed)
            : ListenableBuilder(
                listenable: tab.panes,
                builder: (context, _) {
                  final panes = tab.panes;
                  final names = paneNames(panes, (p) => paneTitle(context, p));
                  final receiving = panes.leaves.where(panes.receives).toList();
                  if (receiving.isEmpty) {
                    return Text(l.vigiaBroadcastCount(0, panes.leaves.length));
                  }
                  return ListView.separated(
                    shrinkWrap: true,
                    itemCount: receiving.length,
                    separatorBuilder: (_, _) =>
                        Divider(color: c.border, height: OwSpace.s12),
                    itemBuilder: (context, i) {
                      final pane = receiving[i];
                      final controller = pane.controller!;
                      final id = controller.hostId;
                      final host = id == null ? null : library.host(id);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: OwSpace.s5,
                            runSpacing: OwSpace.s3,
                            children: [
                              Text(
                                names[pane]!,
                                style: TextStyle(
                                  fontWeight: OwWeight.strong,
                                  color: c.text,
                                ),
                              ),
                              if (host?.environment case final env?)
                                EnvironmentName(env),
                            ],
                          ),
                          const SizedBox(height: OwSpace.s3),
                          Text(
                            liveDestination(l, controller, host),
                            style: TextStyle(
                              fontFamily: context.ow.fonts.mono,
                              fontSize: OwText.body,
                              color: c.textMuted,
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
      );
    },
  ),
);
