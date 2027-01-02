import 'package:flutter/widgets.dart';

import '../core/platform.dart';

/// The desktop composition is selected at the app boundary. Window size
/// alone cannot tell an iPad from a Mac. Embedders can still opt out.
class Vigia extends InheritedWidget {
  const Vigia({
    super.key,
    required super.child,
    this.enabled = true,
    this.accountPreview,
  });

  final bool enabled;

  /// Supplied only by the standalone review target. No account prototype
  /// or simulated session is imported by the normal app.
  final WidgetBuilder? accountPreview;

  static bool of(BuildContext context) =>
      !Device.mobile &&
      (context.dependOnInheritedWidgetOfExactType<Vigia>()?.enabled ?? false);

  static WidgetBuilder? accountOf(BuildContext context) => of(context)
      ? context.dependOnInheritedWidgetOfExactType<Vigia>()?.accountPreview
      : null;

  @override
  bool updateShouldNotify(Vigia oldWidget) =>
      enabled != oldWidget.enabled ||
      accountPreview != oldWidget.accountPreview;
}
