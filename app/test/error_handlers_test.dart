import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/error_handlers.dart';
import 'package:vaelik/core/errors.dart';
import 'package:vaelik/core/recent_errors.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/ui/themes.dart';

class _Broken extends StatelessWidget {
  const _Broken();

  @override
  Widget build(BuildContext context) =>
      throw StateError('no such host: db.example.org');
}

/// Fails on every frame, as a painter that divides by nothing does.
class _BrokenPaint extends CustomPainter {
  _BrokenPaint(this.again) : super(repaint: again);
  final Listenable again;

  @override
  void paint(Canvas canvas, Size size) => throw StateError('paint');

  @override
  bool shouldRepaint(_BrokenPaint old) => true;
}

void main() {
  final l = AppLocalizationsEs();

  /// Runs `body` with the app's handlers in place of the test's, which are
  /// back when it ends: the binding looks at them before any tear-down.
  Future<void> handled(Future<void> Function() body) async {
    final onError = FlutterError.onError;
    final builder = ErrorWidget.builder;
    final uncaught = PlatformDispatcher.instance.onError;
    final present = FlutterError.presentError;
    recentErrors.clear();
    installErrorHandlers();
    FlutterError.presentError = (_) {};
    try {
      await body();
    } finally {
      FlutterError.onError = onError;
      FlutterError.presentError = present;
      ErrorWidget.builder = builder;
      PlatformDispatcher.instance.onError = uncaught;
      recentErrors.now = DateTime.now;
    }
  }

  Widget app(Widget child) => MaterialApp(
    scaffoldMessengerKey: appMessenger,
    navigatorKey: appNavigator,
    theme: materialTheme(OwThemes.grafito),
    locale: const Locale('es'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );

  testWidgets('a throw in a build: a panel and a notice, with «Detalles»', (
    tester,
  ) async {
    await handled(() async {
      await tester.pumpWidget(
        app(const Column(children: [Text('el resto'), _Broken()])),
      );
      await tester.pumpAndSettle();
      // The rest of the window stands; the hole says what it is.
      expect(find.text('el resto'), findsOneWidget);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(find.text(l.brokenPanel), findsOneWidget);
      expect(find.text(l.errInternal), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(BrokenPanel),
          matching: find.text(l.details),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(l.errorDetailsTitle), findsOneWidget);
      final said = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(said.data, contains('no such host: db.example.org'));
      expect(said.data, contains('building _Broken'));
      expect(said.data, contains('error_handlers_test.dart'));
      await tester.tap(find.text(l.close));
      await tester.pumpAndSettle();

      // And the notice's own button opens the same.
      await tester.tap(find.byType(SnackBarAction));
      await tester.pumpAndSettle();
      expect(find.text(l.errorDetailsTitle), findsOneWidget);
    });
  });

  testWidgets('it stands anywhere: no room, no app above it', (tester) async {
    await handled(() async {
      await tester.pumpWidget(
        app(
          const Center(child: SizedBox(width: 12, height: 6, child: _Broken())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BrokenPanel), findsOneWidget);
      // A row and a list give no bounds.
      await tester.pumpWidget(app(const Row(children: [_Broken()])));
      await tester.pumpAndSettle();
      await tester.pumpWidget(app(ListView(children: const [_Broken()])));
      await tester.pumpAndSettle();
      expect(find.text(l.brokenPanel), findsOneWidget);
      // Only the throws themselves: the panel added none of its own.
      expect(recentErrors.all.map((e) => e.kind).toSet(), {'StateError'});

      // In place of the whole app: no theme, texts, direction or navigator.
      await tester.pumpWidget(const _Broken());
      await tester.pumpAndSettle();
      expect(find.byType(BrokenPanel), findsOneWidget);
      expect(find.byType(TextButton), findsNothing);
      expect(find.textContaining('no such host'), findsOneWidget);
      expect(recentErrors.all.map((e) => e.kind).toSet(), {'StateError'});
    });
  });

  testWidgets('one that keeps coming is said once', (tester) async {
    await handled(() async {
      var now = DateTime(2026);
      recentErrors.now = () => now;
      final again = ValueNotifier(0);
      addTearDown(again.dispose);
      await tester.pumpWidget(
        app(CustomPaint(painter: _BrokenPaint(again), size: Size.infinite)),
      );
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        now = now.add(const Duration(seconds: 1));
        again.value++;
        // Whatever the person does meanwhile: it is not what makes it fail.
        if (i == 10) await tester.tapAt(const Offset(10, 10));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text(l.errInternal), findsOneWidget);
      // One notice, and no other waiting behind it.
      appMessenger.currentState!.hideCurrentSnackBar();
      await tester.pumpAndSettle();
      expect(find.text(l.errInternal), findsNothing);
      expect(recentErrors.all.single.times, greaterThan(20));

      // Later it is news again.
      now = now.add(const Duration(minutes: 1));
      again.value++;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(l.errInternal), findsOneWidget);
    });
  });

  testWidgets('a button that fails says so each time it is pressed', (
    tester,
  ) async {
    await handled(() async {
      var now = DateTime(2026);
      recentErrors.now = () => now;
      await tester.pumpWidget(
        app(
          Center(
            child: TextButton(
              onPressed: () => throw StateError('press'),
              child: const Text('pulsar'),
            ),
          ),
        ),
      );
      Future<void> press() async {
        now = now.add(const Duration(seconds: 1));
        await tester.tap(find.text('pulsar'));
        await tester.pumpAndSettle();
      }

      Future<void> close() async {
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
      }

      await press();
      expect(find.text(l.errInternal), findsOneWidget);
      await close();
      expect(find.text(l.errInternal), findsNothing);
      await press();
      expect(find.text(l.errInternal), findsOneWidget);
      expect(recentErrors.all.single.times, 2);
      // With its notice still up, no other waits behind it.
      await press();
      await press();
      await close();
      expect(find.text(l.errInternal), findsNothing);
    });
  });

  testWidgets('a key is something done too, and time alone is not', (
    tester,
  ) async {
    await handled(() async {
      var now = DateTime(2026);
      recentErrors.now = () => now;
      await tester.pumpWidget(app(const SizedBox()));
      Future<void> fail() async {
        now = now.add(const Duration(seconds: 1));
        FlutterError.reportError(
          FlutterErrorDetails(exception: StateError('timer')),
        );
        await tester.pumpAndSettle();
      }

      await fail();
      for (final again in [true, false]) {
        appMessenger.currentState!.hideCurrentSnackBar();
        await tester.pumpAndSettle();
        if (again) await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await fail();
        expect(
          find.text(l.errInternal),
          again ? findsOneWidget : findsNothing,
          reason: 'a key: $again',
        );
      }
    });
  });

  testWidgets('one that comes back by itself stays closed, whatever is done '
      'meanwhile', (tester) async {
    await handled(() async {
      var now = DateTime(2026);
      recentErrors.now = () => now;
      await tester.pumpWidget(app(const SizedBox()));
      Future<void> tick([Duration after = const Duration(seconds: 1)]) async {
        now = now.add(after);
        reportUncaught(StateError('timer'), StackTrace.empty);
        await tester.pumpAndSettle();
      }

      await tick();
      await tick();
      expect(find.text(l.errInternal), findsOneWidget);
      // With its own button, which is a press too.
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        await tick();
        expect(find.text(l.errInternal), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      }
      // It had stopped.
      await tick(const Duration(minutes: 1));
      expect(find.text(l.errInternal), findsOneWidget);
    });
  });

  testWidgets('silent ones stay so', (tester) async {
    await handled(() async {
      await tester.pumpWidget(app(const SizedBox()));
      FlutterError.reportError(
        FlutterErrorDetails(exception: StateError('image'), silent: true),
      );
      await tester.pumpAndSettle();
      expect(find.text(l.errInternal), findsNothing);
      expect(recentErrors.all, isEmpty);
      // Reported by hand (the startup snippet) and outside any frame.
      FlutterError.reportError(
        FlutterErrorDetails(exception: StateError('snippet')),
      );
      await tester.pumpAndSettle();
      expect(find.text(l.errInternal), findsOneWidget);
    });
  });

  test('what is kept: the type and the place, never the message', () {
    final errors = RecentErrors();
    for (var i = 0; i < 12; i++) {
      errors.add(
        StateError('user@db.example.org'),
        StackTrace.fromString(
          '#0  f (file:///Users/someone/vaelik/lib/a.dart:1:2)\n'
          '#1  g (package:flutter/src/b.dart:3:4)\n'
          '#2  h (package:vaelik/home.dart:$i:6)\n',
        ),
      );
    }
    errors.add(StateError('x'), StackTrace.fromString(''));
    expect(errors.all, hasLength(10));
    final text = errors.all.join('\n');
    expect(text, contains('StateError · package:vaelik/home.dart:11:6'));
    expect(text, isNot(contains('example')));
    expect(text, isNot(contains('someone')));
  });
}
