// The phone's key bar: Ctrl with what is not a letter (MV-109), the arrows
// held down (MV-110) and keys a finger hits (MV-118).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/terminal/key_bar.dart';
import 'package:vaelik/terminal/keys.dart';
import 'package:vaelik/terminal/palette.dart';
import 'package:vaelik/terminal/terminal_pane.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart';

import 'phone.dart';

class _Target implements KeyBarTarget {
  final keys = <(int, int)>[];
  @override
  void barKey(int hid, int mods) => keys.add((hid, mods));
  @override
  void barText(String text) {}
  @override
  Future<void> barPaste() async {}
  @override
  void barKeyboard({required bool show}) {}
}

void main() {
  setUpAll(initPhone);
  tearDown(() {
    // The bar's modifiers are the app's: none is left held.
    for (final mod in [Mods.ctrl, Mods.alt]) {
      while (stickyMods.held(mod)) {
        stickyMods.tap(mod);
      }
    }
    Device.debugMobile = null;
  });

  group('the arrows held down', () {
    late _Target target;
    late int buzzes;

    Future<void> start(WidgetTester tester, [OwTheme? theme]) async {
      target = _Target();
      buzzes = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') buzzes++;
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = portrait;
      addTearDown(tester.view.reset);
      final c = TerminalController(app: PhoneCore(), label: 'web-1')
        ..keyBar = target;
      await tester.pumpWidget(
        MaterialApp(
          theme: materialTheme(theme ?? OwThemes.grafito),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Align(
            alignment: Alignment.bottomCenter,
            child: KeyBar(controller: c),
          ),
        ),
      );
    }

    final left = find.byIcon(Icons.keyboard_arrow_left);

    testWidgets('the first at once, the rest soon, one buzz', (tester) async {
      await start(tester);
      final g = await tester.startGesture(tester.getCenter(left));
      await tester.pump(const Duration(milliseconds: 120));
      expect(target.keys, [(Hid.arrowLeft, 0)]);
      await tester.pump(const Duration(milliseconds: 200));
      expect(target.keys, hasLength(1));
      // By half a second it goes on by itself.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(target.keys.length, greaterThan(5));
      expect(buzzes, 1);
      await g.up();
      final sent = target.keys.length;
      await tester.pump(const Duration(seconds: 1));
      expect(target.keys, hasLength(sent));
    });

    testWidgets('a tap is one key', (tester) async {
      await start(tester);
      await tester.tap(left);
      await tester.pump(const Duration(seconds: 1));
      expect(target.keys, [(Hid.arrowLeft, 0)]);
    });

    testWidgets('the system taking the touch away stops them', (tester) async {
      await start(tester);
      final g = await tester.startGesture(tester.getCenter(left));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      await g.cancel();
      final sent = target.keys.length;
      expect(sent, greaterThan(1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(target.keys, hasLength(sent));
    });

    testWidgets('going to the background stops them', (tester) async {
      await start(tester);
      final g = await tester.startGesture(tester.getCenter(left));
      await tester.pump(const Duration(milliseconds: 600));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      final sent = target.keys.length;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(target.keys, hasLength(sent));
      await g.up();
    });

    testWidgets('scrolling the bar from an arrow types nothing', (
      tester,
    ) async {
      await start(tester);
      await tester.drag(left, const Offset(-120, 0));
      await tester.pump(const Duration(seconds: 1));
      expect(target.keys, isEmpty);
    });

    testWidgets('Ctrl held for one key goes with all of a held arrow', (
      tester,
    ) async {
      await start(tester);
      stickyMods.tap(Mods.ctrl);
      final g = await tester.startGesture(tester.getCenter(left));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      await g.up();
      expect(target.keys.length, greaterThan(2));
      expect(target.keys.toSet(), {(Hid.arrowLeft, Mods.ctrl)});
      expect(stickyMods.held(Mods.ctrl), isFalse);
    });

    for (final theme in OwThemes.all.values) {
      testWidgets('${theme.id}: a key reads, held or not, and its edge shows', (
        tester,
      ) async {
        await start(tester, theme);
        stickyMods.tap(Mods.ctrl);
        await tester.pump();
        final c = theme.colors;
        for (final (label, ink) in [('Esc', c.text), ('Ctrl', c.onPrimary)]) {
          final text = find.text(label);
          final key = tester.widget<Material>(
            find.ancestor(of: text, matching: find.byType(Material)).first,
          );
          expect(tester.widget<Text>(text).style!.color, ink);
          expect(
            TermPalette.contrast(ink, key.color!),
            greaterThanOrEqualTo(4.5),
            reason: label,
          );
          final side = (key.shape! as RoundedRectangleBorder).side;
          final edge = side.style == BorderStyle.none ? key.color! : side.color;
          expect(
            TermPalette.contrast(edge, c.surface),
            greaterThanOrEqualTo(3),
            reason: label,
          );
        }
      });
    }

    testWidgets('every key is 44 by 44 or more', (tester) async {
      await start(tester);
      final keys = find.descendant(
        of: find.byType(KeyBar),
        matching: find.byType(InkWell),
      );
      expect(keys, findsWidgets);
      for (final e in keys.evaluate()) {
        final size = e.size!;
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, greaterThanOrEqualTo(44));
      }
    });
  });

  group('Ctrl and Alt of the bar', () {
    (int, int)? key(String typed, int mods) {
      final out = applySticky(typed, mods);
      if (out == null || out.keys.isEmpty) return null;
      final k = out.keys.single;
      return (k.hid, k.mods);
    }

    test('letters go as their key', () {
      expect(key('c', Mods.ctrl), (Hid.a + 2, Mods.ctrl));
      expect(key('C', Mods.ctrl), (Hid.a + 2, Mods.ctrl | Mods.shift));
      expect(key('b', Mods.alt), (Hid.a + 1, Mods.alt));
    });

    test('Ctrl makes a control of the classic symbols', () {
      // The key of a US keyboard with that character, for the encoder.
      expect(key(r'\', Mods.ctrl), (0x00070031, Mods.ctrl));
      expect(key(']', Mods.ctrl), (0x00070030, Mods.ctrl));
      expect(key('^', Mods.ctrl), (0x00070023, Mods.ctrl | Mods.shift));
      expect(key('_', Mods.ctrl), (0x0007002D, Mods.ctrl | Mods.shift));
      expect(key('?', Mods.ctrl), (0x00070038, Mods.ctrl | Mods.shift));
      expect(key('/', Mods.ctrl), (0x00070038, Mods.ctrl));
      expect(key('6', Mods.ctrl), (0x00070023, Mods.ctrl));
      expect(key(' ', Mods.ctrl), (Hid.space, Mods.ctrl));
      // The same control as Ctrl+space.
      expect(key('@', Mods.ctrl), (Hid.space, Mods.ctrl));
      // Escape itself: the encoder makes something else of Ctrl+[.
      expect(key('[', Mods.ctrl), (Hid.escape, 0));
    });

    test('Ctrl waits when it can do nothing with what is typed', () {
      for (final c in ['.', '9', 'ñ', '€', '👍']) {
        expect(applySticky(c, Mods.ctrl), isNull, reason: c);
      }
    });

    test('Alt is Esc before anything but a letter', () {
      final out = applySticky('.x', Mods.alt)!;
      expect(out.keys.single.hid, Hid.escape);
      expect(out.text, '.x');
    });

    test('only the first character takes them', () {
      expect(applySticky(']ls', Mods.ctrl)!.text, 'ls');
    });
  });

  testWidgets('Ctrl+] reaches the program, and Ctrl waits after a full stop', (
    tester,
  ) async {
    Device.debugMobile = true;
    final core = PhoneCore();
    final c = TerminalController(app: core, label: 'web-1');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: phoneContainer(core),
        child: MaterialApp(
          theme: materialTheme(OwThemes.grafito),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: TerminalPane(controller: c, autofocus: true)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final sent = (c.session as PhoneSession).sent..clear();
    stickyMods.tap(Mods.ctrl);
    c.keyBar!.barText('.');
    expect(sent, ['.']);
    expect(stickyMods.held(Mods.ctrl), isTrue);
    sent.clear();
    c.keyBar!.barText(']');
    expect(sent, [(0x00070030, Mods.ctrl)]);
    expect(stickyMods.held(Mods.ctrl), isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('the keyboard is as light or dark as the terminal', (
    tester,
  ) async {
    Device.debugMobile = true;
    final core = PhoneCore();
    final ref = phoneContainer(core);
    final c = TerminalController(app: core, label: 'web-1');
    String look() =>
        (tester.testTextInput.setClientArgs!['keyboardAppearance'] as String);
    Future<void> show(OwTheme theme) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: ref,
          child: MaterialApp(
            theme: materialTheme(theme),
            themeAnimationDuration: Duration.zero,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: TerminalPane(controller: c, autofocus: true)),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    await show(OwThemes.papel);
    expect(look(), 'Brightness.light');
    // Another theme with the keyboard up.
    await show(OwThemes.grafito);
    expect(look(), 'Brightness.dark');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });
}
