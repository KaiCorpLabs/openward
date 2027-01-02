// The app's window at a phone's size, over a core that is not there: what
// the phone's own tests share.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/home.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/ui/notices.dart' show appMessenger, appNavigator;
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart' show OwSize, OwTheme;
import 'package:vaelik/welcome/whats_new.dart';

import 'address_fake.dart';
import 'fakes.dart';

/// A phone upright, on its side, and a tablet.
const portrait = Size(360, 800);
const landscape = Size(800, 360);
const tablet = Size(1024, 768);

class PhoneApi extends Fake with CoreAddresses implements RustLibApi {
  @override
  String crateApiAppCoreVersion() => '0.1.0-test';
}

/// A session with no screen: it keeps the keys that go to the program.
class PhoneSession extends FakeSession {
  /// Each key pressed, with its [Mods] bits, and each text.
  final sent = <Object>[];

  /// What is under a finger.
  LinkView? link;

  /// Its log, if it keeps one.
  LogStateView? log;

  @override
  LogStateView? logState() => log;
  @override
  bool pauseLog({required bool paused}) => true;

  @override
  bool key({
    required int hidUsage,
    required KeyKind kind,
    required int mods,
    required String text,
    required int unshifted,
  }) {
    if (kind == KeyKind.down) sent.add((hidUsage, mods));
    return true;
  }

  @override
  void text({required String text}) => sent.add(text);

  @override
  LinkView? linkAt({required double x, required double y}) => link;

  @override
  String? selectionText() => null;

  @override
  TermFrame? poll() => null;

  /// The rest (the size, the theme, the focus) is nothing to these tests.
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class PhoneCore extends FakeVaelik {
  List<TunnelView> tunnelList = [];

  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) {
    final s = PhoneSession();
    sessions.add(s);
    return s;
  }

  @override
  List<TunnelView> tunnels() => tunnelList;

  /// Where it tells that a tunnel changed: the window asks 50 ms after.
  // Closed with the test.
  // ignore: close_sinks
  final tunnelEvents = StreamController<bool>.broadcast(sync: true);
  @override
  Stream<bool> watchTunnels() => tunnelEvents.stream;
  @override
  Future<List<SshKey>> keys() async => const [];
  @override
  Future<List<IdentityView>> identities() async => const [];
  @override
  Future<int> knownHostCount() async => 0;
  @override
  List<LogEntry> logs() => const [];
  @override
  Stream<String?> watchLogs() => const Stream.empty();
  @override
  int unreadableItems() => 0;
}

HostView phoneHost(String id, String label) => HostView(
  id: id,
  label: label,
  address: '10.0.0.1',
  tags: const [],
  user: 'deploy',
  port: 22,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
);

/// Before the tests of a file (`setUpAll`).
void initPhone() => RustLib.initMock(api: PhoneApi());

/// The app's state, past the first run and the news. Call it in `setUp`.
ProviderContainer phoneContainer(FakeVaelik core) {
  final ref = fakeContainer(core);
  ref
      .read(settingsProvider.notifier)
      .update((s) => s.copyWith(welcomed: true, seenNews: newsVersion));
  return ref;
}

/// [home] (the whole window, unless told) on a phone's screen of [size].
Future<void> startPhone(
  WidgetTester tester,
  ProviderContainer ref, {
  Size size = portrait,
  Widget home = const Home(),
  OwTheme? theme,
}) async {
  Device.debugMobile ??= true;
  addTearDown(() => Device.debugMobile = null);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.view.physicalSize = size;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: ref,
      child: MaterialApp(
        scaffoldMessengerKey: appMessenger,
        navigatorKey: appNavigator,
        theme: materialTheme(theme ?? OwThemes.grafito),
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // The test font is twice as wide as a real one.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(0.5)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

/// Turns the phone.
Future<void> turnPhone(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// The system's keyboard comes up ([height] high) or goes (0).
Future<void> raiseKeyboard(WidgetTester tester, double height) async {
  tester.view.viewInsets = FakeViewPadding(bottom: height);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// Takes the window away and lets its timers end.
Future<void> endPhone(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 2));
}

/// What answers a finger on the screen and is smaller than [OwSize.touch]
/// each way, one line each. As Flutter's own guideline
/// (`iOSTapTargetGuideline`), but it also measures what touches the edge
/// of the screen or of a list: here, every row does.
List<String> smallTargets(WidgetTester tester) {
  final small = <String>[];
  void look(SemanticsNode node) {
    node.visitChildren((child) {
      look(child);
      return true;
    });
    final data = node.getSemanticsData();
    if (node.isMergedIntoParent ||
        data.flagsCollection.isHidden ||
        data.flagsCollection.isLink ||
        !(data.hasAction(SemanticsAction.tap) ||
            data.hasAction(SemanticsAction.longPress))) {
      return;
    }
    // What a list cuts at its edge is whole once scrolled to.
    var rect = node.rect;
    var wide = false, high = false;
    for (SemanticsNode? n = node; n != null; n = n.parent) {
      if (n != node && n.flagsCollection.hasImplicitScrolling) {
        wide |= rect.left <= n.rect.left || rect.right >= n.rect.right;
        high |= rect.top <= n.rect.top || rect.bottom >= n.rect.bottom;
      }
      if (n.transform case final t?) rect = MatrixUtils.transformRect(t, rect);
    }
    final size = node.rect.size;
    const least = OwSize.touch - 0.01;
    if ((wide || size.width > least) && (high || size.height > least)) return;
    final name = [
      data.label,
      data.tooltip,
      data.value,
      data.hint,
    ].where((s) => s.isNotEmpty).join(' / ').replaceAll('\n', ' ');
    small.add(
      '${size.width.toStringAsFixed(1)}×${size.height.toStringAsFixed(1)} '
      '${name.isEmpty ? node.toStringShort() : name}',
    );
  }

  for (final view in tester.binding.renderViews) {
    look(view.owner!.semanticsOwner!.rootSemanticsNode!);
  }
  return small;
}
