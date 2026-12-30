// A finger on a link (MV-104): it says where it leads before going there,
// as holding ⌘ or Ctrl does on the desktop.
import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/terminal/controller.dart';
import 'package:openward/terminal/keys.dart';
import 'package:openward/terminal/links.dart';
import 'package:openward/terminal/terminal_pane.dart';

import 'phone.dart';

LinkView _link(String url, String text) =>
    LinkView(url: url, text: text, row: 0, start: 0, end: 10);

void main() {
  setUpAll(initPhone);

  late List<Uri> opened;
  setUp(() {
    opened = [];
    final launch = launchLink;
    launchLink = (uri) async => opened.add(uri);
    addTearDown(() => launchLink = launch);
  });

  Future<void> tapLink(WidgetTester tester, LinkView link) async {
    final core = PhoneCore();
    final c = TerminalController(app: core, label: 'web-1');
    (c.session as PhoneSession).link = link;
    await startPhone(
      tester,
      phoneContainer(core),
      home: Scaffold(body: TerminalPane(controller: c)),
    );
    await tester.tapAt(const Offset(100, 100), kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  testWidgets('a link that names another site says so, and waits', (
    tester,
  ) async {
    await tapLink(tester, _link('https://evil.test/in', 'panel.empresa.com'));
    expect(opened, isEmpty);
    expect(key('link.sheet'), findsOneWidget);
    expect(find.textContaining('https://evil.test/in'), findsWidgets);
    expect(key('link.misleads'), findsOneWidget);
    // The keyboard stays away: the tap was for the link.
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(key('link.open'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://evil.test/in')]);
    expect(key('link.sheet'), findsNothing);
    await endPhone(tester);
  });

  testWidgets('a plain link shows its address, to open or copy', (
    tester,
  ) async {
    final clipboard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    const url = 'https://openward.test/docs';
    await tapLink(tester, _link(url, url));
    expect(key('link.misleads'), findsNothing);
    await tester.tap(key('link.copy'));
    await tester.pumpAndSettle();
    expect(clipboard, [url]);
    expect(opened, isEmpty);
    await endPhone(tester);
  });

  // The mouse is already over it when the key goes down, and still there
  // when it comes up.
  testWidgets('⌘ or Ctrl shows the link under a mouse that does not move', (
    tester,
  ) async {
    const url = 'https://openward.test/docs';
    final core = PhoneCore();
    final c = TerminalController(app: core, label: 'web-1');
    final session = c.session as PhoneSession..link = _link(url, 'docs');
    await startPhone(
      tester,
      phoneContainer(core),
      home: Scaffold(body: TerminalPane(controller: c)),
    );
    const at = Offset(100, 100);
    final modifier = isApple
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    final target = find.byType(LinkTarget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(at);
    await tester.pump();
    expect(target, findsNothing);
    expect(c.currentRenderer!.link, isNull);

    await tester.sendKeyDownEvent(modifier);
    await tester.pump();
    expect(target, findsOneWidget);
    expect(c.currentRenderer!.link, isNotNull);
    await mouse.down(at);
    await mouse.up();
    expect(opened, [Uri.parse(url)]);

    await tester.sendKeyUpEvent(modifier);
    await tester.pump();
    expect(target, findsNothing);
    expect(c.currentRenderer!.link, isNull);

    // Nor does it stay when the mouse goes elsewhere.
    await tester.sendKeyDownEvent(modifier);
    await tester.pump();
    expect(target, findsOneWidget);
    await mouse.moveTo(const Offset(-10, -10));
    await tester.pump();
    expect(target, findsNothing);

    // Something over the terminal, and gone, with the mouse still.
    await mouse.moveTo(at);
    await tester.pump();
    expect(target, findsOneWidget);
    final pane = tester.element(find.byType(TerminalPane));
    unawaited(
      showDialog<void>(context: pane, builder: (_) => const SizedBox()),
    );
    await tester.pumpAndSettle();
    expect(target, findsNothing);
    Navigator.of(pane, rootNavigator: true).pop();
    await tester.pumpAndSettle();
    expect(target, findsOneWidget);

    // Another app comes in front: it is the one that sees the key let go.
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(target, findsNothing);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(target, findsNothing);
    await tester.sendKeyUpEvent(modifier);
    // Back, with the mouse where it was.
    await tester.sendKeyDownEvent(modifier);
    await tester.pump();
    expect(target, findsOneWidget);
    await tester.sendKeyUpEvent(modifier);
    await tester.pump();

    // A selection that ends out of it leaves nothing under the mouse.
    await mouse.moveTo(at + const Offset(0, 1));
    await mouse.down(at);
    await mouse.moveTo(const Offset(-10, -10));
    await mouse.up();
    await tester.sendKeyDownEvent(modifier);
    await tester.pump();
    expect(target, findsNothing);
    session.link = null;
    await tester.sendKeyUpEvent(modifier);
    await mouse.removePointer();
    await endPhone(tester);
  });

  testWidgets('one that does not open from a terminal can only be copied', (
    tester,
  ) async {
    await tapLink(tester, _link('file:///etc/passwd', 'informe'));
    expect(key('link.sheet'), findsOneWidget);
    expect(key('link.open'), findsNothing);
    expect(key('link.copy'), findsOneWidget);
    await endPhone(tester);
  });
}
