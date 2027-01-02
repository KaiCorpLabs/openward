// Links in a terminal: anyone's output can carry one, so they say where
// they lead and only some open.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/visible_text.dart' show visibleName;
import '../l10n/l10n.dart';
import '../src/rust/api/session.dart';
import '../ui/notices.dart' show showPlainErrorNotice;
import '../ui/tokens.dart';
import '../ui/widgets.dart' show monoStyle;

/// Hands a link to the app for it; tests look at what goes.
@visibleForTesting
Future<void> Function(Uri uri) launchLink = (uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// Web and mail links open in their apps; others are not opened from a
/// terminal, where anyone's output can carry them.
Future<void> openTerminalLink(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null) return;
  if (!_opens(uri)) {
    if (ScaffoldMessenger.maybeOf(context) case final notices?) {
      showPlainErrorNotice(notices, context.l10n.linkNotOpened(uri.scheme));
    }
    return;
  }
  await launchLink(uri);
}

bool _opens(Uri? uri) =>
    const {'http', 'https', 'mailto', 'ftp'}.contains(uri?.scheme);

/// What a tap on a link asks with: where it leads, to open it or copy it.
/// A finger has no hover to say so before, and the tap may only have been
/// for the keyboard.
Future<void> showLinkSheet(BuildContext context, LinkView link) async {
  final uri = Uri.tryParse(link.url);
  final open = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) {
      final l = context.l10n;
      final ow = context.ow;
      final warn = linkMisleads(link.text, link.url);
      return SafeArea(
        key: const ValueKey('link.sheet'),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(OwSpace.s8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l.linkSheetTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: OwSpace.s4),
              if (warn) ...[
                Container(
                  key: const ValueKey('link.misleads'),
                  padding: const EdgeInsets.all(OwSpace.s5),
                  decoration: BoxDecoration(
                    color: ow.colors.warnSoft,
                    borderRadius: BorderRadius.circular(ow.shape.radius),
                    border: Border.all(color: ow.colors.warnLine),
                  ),
                  child: Text(l.linkSheetMisleads(visibleName(link.text))),
                ),
                const SizedBox(height: OwSpace.s4),
              ],
              Text(visibleName(link.url), style: monoStyle(context)),
              if (!_opens(uri)) ...[
                const SizedBox(height: OwSpace.s4),
                Text(
                  l.linkNotOpened(uri?.scheme ?? ''),
                  style: TextStyle(color: ow.colors.textMuted),
                ),
              ],
              const SizedBox(height: OwSpace.s8),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: OwSpace.s4,
                runSpacing: OwSpace.s4,
                children: [
                  OutlinedButton(
                    key: const ValueKey('link.copy'),
                    onPressed: () {
                      unawaited(
                        Clipboard.setData(ClipboardData(text: link.url)),
                      );
                      Navigator.of(context).pop(false);
                    },
                    child: Text(l.copy),
                  ),
                  if (_opens(uri))
                    FilledButton(
                      key: const ValueKey('link.open'),
                      onPressed: () => Navigator.of(context).pop(true),
                      child: Text(l.linkOpen),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
  if ((open ?? false) && context.mounted) {
    await openTerminalLink(context, link.url);
  }
}

/// Whether a link's `text` reads as an address of another host than the
/// `url` it opens (an OSC 8 link's text is anything the program wrote).
bool linkMisleads(String text, String url) {
  final shown = text.trim();
  if (shown == url || !shown.contains('.') || shown.contains(' ')) {
    return false;
  }
  final said = Uri.tryParse(shown.contains('://') ? shown : 'https://$shown');
  final real = Uri.tryParse(url);
  if (said == null || real == null || said.host.isEmpty) return false;
  return said.host.toLowerCase() != real.host.toLowerCase();
}

/// Where the link under the pointer leads, as a browser says it: an OSC 8
/// link's text can name another site than the one it opens.
class LinkTarget extends StatelessWidget {
  const LinkTarget({super.key, required this.link});

  final LinkView link;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final warn = linkMisleads(link.text, link.url);
    return Semantics(
      liveRegion: true,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        margin: const EdgeInsets.all(OwSpace.s2),
        padding: const EdgeInsets.symmetric(
          horizontal: OwSpace.s4,
          vertical: OwSpace.s2,
        ),
        decoration: BoxDecoration(
          color: warn ? ow.colors.warnSoft : ow.colors.raised,
          borderRadius: BorderRadius.circular(ow.shape.radius),
          border: Border.all(
            color: warn ? ow.colors.warnLine : ow.colors.outline,
          ),
        ),
        child: Text(
          warn ? context.l10n.linkLeadsElsewhere(link.url) : link.url,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: OwText.small, color: ow.colors.text),
        ),
      ),
    );
  }
}
