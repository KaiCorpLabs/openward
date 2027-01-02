import 'package:flutter/material.dart';

import '../ui/tokens.dart';

/// A visible thumb makes the rest of the navigation discoverable without
/// a pointing device. Only the flexible middle of the sidebar scrolls.
class VigiaNavScroll extends StatefulWidget {
  const VigiaNavScroll({super.key, required this.builder, this.reveal});

  final Widget Function(ScrollController) builder;

  /// The newly active destination, e.g. after a keyboard shortcut.
  final GlobalKey? reveal;

  @override
  State<VigiaNavScroll> createState() => _VigiaNavScrollState();
}

class _VigiaNavScrollState extends State<VigiaNavScroll> {
  final _scroll = ScrollController(keepScrollOffset: false);
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(VigiaNavScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reveal != oldWidget.reveal) _reveal();
  }

  void _reveal() {
    if (widget.reveal == null || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      final item = widget.reveal?.currentContext;
      if (item == null) return;
      final viewport = context.findRenderObject() as RenderBox;
      final row = item.findRenderObject() as RenderBox;
      final top = row.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top < 0 || top + row.size.height > viewport.size.height) {
        Scrollable.ensureVisible(item, alignment: .5);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _reveal();
        return false;
      },
      child: Scrollbar(
        controller: _scroll,
        thumbVisibility: true,
        thickness: OwSpace.s2,
        child: widget.builder(_scroll),
      ),
    ),
  );
}
