import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/platform.dart';
import '../core/settings.dart';
import '../l10n/l10n.dart';
import '../terminal/controller.dart';
import '../ui/notices.dart' show showPlainErrorNotice;
import '../ui/tokens.dart';
import '../ui/vigia_controls.dart';
import '../ui/widgets.dart' show textWidth;

/// Search through the terminal and its history (⌘F). Enter goes to the
/// next match towards older output, Shift+Enter back; Esc closes.
///
/// As wide as it is let be, up to a limit. In a narrow pane it is what is
/// searched for that stays: the count goes first and then the arrows, which
/// Enter does too.
class FindBar extends StatefulWidget {
  const FindBar({super.key, required this.controller, this.inline = false});

  /// In the desktop session header search uses the toolbar's space.
  final bool inline;

  final TerminalController controller;

  @override
  State<FindBar> createState() => _FindBarState();
}

class _FindBarState extends State<FindBar> {
  late final _text = TextEditingController(text: widget.controller.findText);
  final _focus = FocusNode(debugLabel: 'find');

  TerminalController get _c => widget.controller;

  /// Each change starts the search over: it waits for a pause in the
  /// typing, or for Enter.
  Timer? _pending;

  @override
  void dispose() {
    _pending?.cancel();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed(String text) {
    _pending?.cancel();
    _pending = Timer(const Duration(milliseconds: 120), () => _search(text));
  }

  void _search(String text) {
    _pending = null;
    _c.find(text);
    // The newest match, nearest the prompt, comes into view at once.
    _c.findStep();
  }

  /// Enter right after typing searches for what is there first.
  void _step({bool older = true}) {
    if (_pending != null) {
      _pending!.cancel();
      _search(_text.text);
      if (older) return;
    }
    _c.findStep(older: older);
  }

  /// Asked for from the terminal, which has the keyboard: autofocus
  /// would leave it there.
  void _takeFocus() {
    if (!_c.findWantsFocus) return;
    _c.findWantsFocus = false;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    _takeFocus();
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final count = _c.findText.isEmpty
        ? ''
        : _c.findSearching && _c.findTotal == 0
        ? l.findSearching
        : _c.findSelected != null
        ? l.findCount(_c.findSelected!, _c.findTotal)
        : l.findTotal(_c.findTotal);
    final inline = widget.inline;
    final countStyle = TextStyle(fontSize: OwText.small, color: c.textMuted);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _c.closeFind,
        const SingleActivator(LogicalKeyboardKey.enter): _step,
        const SingleActivator(LogicalKeyboardKey.enter, shift: true): () =>
            _step(older: false),
      },
      child: Container(
        constraints: const BoxConstraints(maxWidth: 380),
        padding: inline
            ? const EdgeInsets.only(left: OwSpace.s5, right: OwSpace.s1)
            : const EdgeInsets.fromLTRB(
                OwSpace.s5,
                OwSpace.s2,
                OwSpace.s2,
                OwSpace.s2,
              ),
        decoration: BoxDecoration(
          color: c.raised,
          borderRadius: BorderRadius.circular(
            inline ? ow.shape.control : ow.shape.radiusLarge,
          ),
          border: Border.all(color: inline ? c.control : c.outline),
          boxShadow: inline ? null : OwElevation.raised,
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            // Material's size for each button, or a little over.
            final button = inline
                ? OwSpace.s16
                : touchFirst
                ? kMinInteractiveDimension
                : 40.0;
            final field = inline
                ? MediaQuery.textScalerOf(context).scale(72)
                : 72.0;
            final room = box.maxWidth - OwIcon.normal - OwSpace.s3 - button;
            final label =
                textWidth(context, count, countStyle) +
                (inline ? OwSpace.s6 : 0);
            final counted = room - label - (inline ? 0 : 2 * button) >= field;
            final arrows =
                room - (inline && counted ? label : 0) - 2 * button >= field;
            return Row(
              children: [
                // Without room for the count, it is still told here.
                Semantics(
                  container: !counted,
                  liveRegion: counted ? null : true,
                  label: counted ? null : count,
                  child: inline
                      ? VigiaIcon(
                          Glyph.search,
                          size: OwIcon.normal,
                          color: c.textMuted,
                        )
                      : Icon(Icons.search, size: 16, color: c.textSubtle),
                ),
                const SizedBox(width: OwSpace.s3),
                Expanded(
                  child: TextField(
                    key: const ValueKey('find.text'),
                    controller: _text,
                    focusNode: _focus,
                    autofocus: true,
                    onChanged: _changed,
                    style: TextStyle(
                      fontSize: OwText.body,
                      height: inline ? 1.2 : null,
                    ),
                    decoration: InputDecoration(
                      hintText: l.findHint,
                      filled: false,
                      isDense: OwSize.dense,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: inline
                          ? EdgeInsets.zero
                          : const EdgeInsets.symmetric(vertical: OwSpace.s4),
                    ),
                  ),
                ),
                if (counted)
                  Semantics(
                    container: true,
                    liveRegion: true,
                    child: Padding(
                      padding: inline
                          ? const EdgeInsets.symmetric(horizontal: OwSpace.s3)
                          : EdgeInsets.zero,
                      child: Text(count, style: countStyle),
                    ),
                  ),
                // Older output is further up.
                if (inline) ...[
                  if (arrows) ...[
                    VigiaAction(
                      Glyph.chevronUp,
                      l.findOlder,
                      onPressed: _c.findText.isEmpty
                          ? null
                          : () => _c.findStep(),
                    ),
                    VigiaAction(
                      Glyph.chevronDown,
                      l.findNewer,
                      onPressed: _c.findText.isEmpty
                          ? null
                          : () => _c.findStep(older: false),
                    ),
                  ],
                  VigiaAction(Glyph.x, l.findClose, onPressed: _c.closeFind),
                ] else ...[
                  if (arrows) ...[
                    IconButton(
                      tooltip: l.findOlder,
                      icon: const Icon(Icons.keyboard_arrow_up, size: 18),
                      onPressed: _c.findText.isEmpty
                          ? null
                          : () => _c.findStep(),
                    ),
                    IconButton(
                      tooltip: l.findNewer,
                      icon: const Icon(Icons.keyboard_arrow_down, size: 18),
                      onPressed: _c.findText.isEmpty
                          ? null
                          : () => _c.findStep(older: false),
                    ),
                  ],
                  IconButton(
                    tooltip: l.findClose,
                    icon: const Icon(Icons.close, size: 16),
                    onPressed: _c.closeFind,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A short flash over the terminal on each BEL, if the setting asks for
/// it. With fewer animations it is a still outline instead.
class BellFlash extends ConsumerStatefulWidget {
  const BellFlash({super.key, required this.controller});

  final TerminalController controller;

  @override
  ConsumerState<BellFlash> createState() => _BellFlashState();
}

class _BellFlashState extends ConsumerState<BellFlash> {
  late int _seen = widget.controller.bells;
  bool _on = false;
  Timer? _off;

  @override
  void dispose() {
    _off?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bells = widget.controller.bells;
    if (bells != _seen) {
      _seen = bells;
      if (ref.read(settingsProvider).bellFlash) {
        _on = true;
        _off?.cancel();
        _off = Timer(const Duration(milliseconds: 180), () {
          if (mounted) setState(() => _on = false);
        });
      }
    }
    final ow = context.ow;
    final still = MediaQuery.disableAnimationsOf(context);
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _on ? 1 : 0,
        duration: still ? Duration.zero : OwMotion.fast,
        child: Container(
          decoration: BoxDecoration(
            color: still
                ? null
                : ow.terminal.foreground.withValues(alpha: 0.08),
            border: Border.all(color: ow.colors.warn, width: 2),
          ),
        ),
      ),
    );
  }
}

/// Says that something typed or pasted went nowhere: the program is not
/// reading, and too much waits for it already. Once until it is closed,
/// however many keys follow.
class InputLostNotice extends StatelessWidget {
  const InputLostNotice({super.key, required this.controller});

  final TerminalController controller;

  void _tell(BuildContext context) {
    if (!context.mounted || !controller.inputLost) return;
    controller.inputLost = false;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    showPlainErrorNotice(messenger, context.l10n.inputLost);
  }

  @override
  Widget build(BuildContext context) {
    if (controller.inputLost) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _tell(context));
    }
    return const SizedBox.shrink();
  }
}
