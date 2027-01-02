import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'chrome.dart';
import '../ui/tokens.dart';
import '../ui/vaelik_signature.dart';
import '../ui/vigia_art.dart';

/// A quiet background for the first run and the closed vault. When the
/// available width changes the form stays in the same subtree, including
/// its focus, validation and scroll position. Nothing is drawn behind it.
class VigiaEntry extends StatelessWidget {
  const VigiaEntry({
    super.key,
    required this.body,
    required this.topBar,
    this.pose = VigiaPose.watch,
    this.width = 540,
    this.scrollKey,
  });
  final Widget body;
  final VigiaPose? pose;
  final double width;
  final bool topBar;
  final Key? scrollKey;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context);
    return VigiaEntryFrame(
      pose: pose,
      width: width,
      child: LayoutBuilder(
        builder: (context, box) {
          final tall = box.maxHeight > 605;
          final margin = box.maxWidth > 640 ? OwSpace.s16 : OwSpace.s10;
          return SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (topBar)
                  const SizedBox(height: topBarHeight, child: WindowDragArea()),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      key: scrollKey,
                      primary: false,
                      padding: EdgeInsets.fromLTRB(
                        margin,
                        topBar ? OwSpace.s4 : margin,
                        margin,
                        tall ? OwSpace.s16 : OwSpace.s6,
                      ),
                      child: SizedBox(
                        width: scale.scale(width).clamp(width, 740.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Align(
                              alignment: Alignment.centerLeft,
                              child: VaelikSignature(),
                            ),
                            SizedBox(height: tall ? OwSpace.s14 : OwSpace.s8),
                            body,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Keep the cover in one place from the opening frame to the first form.
/// On a narrow window or with large text all the room goes to the form.
class VigiaEntryFrame extends StatelessWidget {
  const VigiaEntryFrame({
    super.key,
    this.pose = VigiaPose.watch,
    this.width = 540,
    required this.child,
  });

  final VigiaPose? pose;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context);
    return Material(
      color: context.ow.colors.surface,
      child: LayoutBuilder(
        builder: (context, box) {
          final split = box.maxWidth > scale.scale(790);
          final left = !split
              ? 0.0
              : math.min(
                  box.maxWidth * .46,
                  box.maxWidth - math.min(650.0, scale.scale(width + 40)),
                );
          return Stack(
            children: [
              const Positioned.fill(child: WindowDragArea()),
              if (split)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: left,
                  child: _Cover(pose: pose),
                ),
              Positioned.fill(left: left, child: child),
            ],
          );
        },
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.pose});

  final VigiaPose? pose;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, box) {
          final height = math.min(
            225.0,
            math.min(box.maxHeight * .26, box.maxWidth * .39),
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: VigiaArt.night),
              Image.asset(
                VigiaArt.aurora,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
              ),
              if (pose case final pose?)
                Align(
                  alignment: const Alignment(0, -.14),
                  child: VigiaPortrait(
                    height: height,
                    pose: pose,
                    compass: true,
                    blinkOnMount: false,
                  ),
                ),
              const WindowDragArea(),
            ],
          );
        },
      ),
    );
  }
}
