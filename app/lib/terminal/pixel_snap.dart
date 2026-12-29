// Puts the terminal's grid on the screen's pixels, wherever its pane falls.

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Moves its child to the nearest device pixel.
///
/// The cells are whole pixels already ([CellMetrics.measure]), but where the
/// grid starts depends on borders, headers and how a split shares the room:
/// with a fraction of a pixel left over, every glyph is spread over its
/// neighbours, and the same prompt reads softer in one pane than in another.
class PixelSnap extends SingleChildRenderObjectWidget {
  const PixelSnap({super.key, required this.devicePixelRatio, super.child});

  final double devicePixelRatio;

  @override
  RenderPixelSnap createRenderObject(BuildContext context) =>
      RenderPixelSnap(devicePixelRatio);

  @override
  void updateRenderObject(BuildContext context, RenderPixelSnap renderObject) =>
      renderObject.devicePixelRatio = devicePixelRatio;
}

class RenderPixelSnap extends RenderProxyBox {
  RenderPixelSnap(this._devicePixelRatio);

  double _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (value == _devicePixelRatio) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  /// How far the child was moved when it was last painted: under half a
  /// device pixel each way.
  Offset _shift = Offset.zero;

  /// What is missing to the nearest pixel from where this is on the screen.
  Offset _missing() {
    final origin = MatrixUtils.getAsTranslation(getTransformTo(null));
    // Scaled or turned, on its way somewhere: no pixel to keep to.
    if (origin == null) return Offset.zero;
    double to(double at) =>
        (at * _devicePixelRatio).roundToDouble() / _devicePixelRatio - at;
    return Offset(to(origin.dx), to(origin.dy));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _shift = _missing();
    super.paint(context, offset + _shift);
  }

  // What is under the pointer, and where the input method puts its window,
  // go by where the child is seen.
  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) =>
      transform.translateByDouble(_shift.dx, _shift.dy, 0, 1);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: _shift,
        position: position,
        hitTest: (result, at) => child?.hitTest(result, position: at) ?? false,
      );
}
