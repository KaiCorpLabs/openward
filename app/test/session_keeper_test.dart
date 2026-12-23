// What the system hears of the open sessions (`openward/sessions`): Android
// keeps them alive with a service, iOS asks for time. In every layout, and
// through a turn of the phone.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/platform.dart';
import 'package:openward/core/settings.dart';
import 'package:openward/home.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/src/rust/api/identities.dart';
import 'package:openward/src/rust/api/keychain.dart';
import 'package:openward/src/rust/api/logs.dart';
import 'package:openward/src/rust/api/tunnels.dart';
import 'package:openward/src/rust/api/vault.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/tabs/tabs.dart';
import 'package:openward/ui/themes.dart';

import 'fakes.dart';

class _Api extends Fake implements RustLibApi {
  @override
  String crateApiAppCoreVersion() => '0.1.0-test';
}

class _Core extends FakeOpenWard {
  @override
  Stream<bool> watchVault() => const Stream.empty();
  @override
  List<TunnelView> tunnels() => const [];
  @override
  Stream<bool> watchTunnels() => const Stream.empty();
  @override
  Future<List<SshKey>> keys() async => const [];
  @override
  Future<List<IdentityView>> identities() async => const [];
  @override
  Future<int> knownHostCount() async => 0;
  @override
  List<LogEntry> logs() => const [];
  @override
  Stream<bool> watchLogs() => const Stream.empty();
  @override
  int unreadableItems() => 0;
}

const _host = HostView(
  id: 'h1',
  label: 'web-1',
  address: '10.0.0.1',
  tags: [],
  user: 'deploy',
  port: 22,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
);

const _portrait = Size(360, 800);
const _landscape = Size(800, 360);
const _tablet = Size(1024, 768);

/// The desktop's sidebar does not fit in a phone on its side (MV-108): not
/// what is tried here.
void _onItsSide(WidgetTester tester) {
  if (tester.view.physicalSize != _landscape) return;
  final e = tester.takeException();
  if (e != null) expect('$e', contains('overflowed'));
}

void main() {
  setUpAll(() => RustLib.initMock(api: _Api()));

  late List<Object?> told;
  late ProviderContainer ref;

  setUp(() {
    told = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('openward/sessions'), (
          call,
        ) async {
          expect(call.method, 'count');
          told.add(call.arguments);
          return null;
        });
    ref = fakeContainer(_Core());
    ref
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(welcomed: true));
  });

  tearDown(() {
    Device.debugMobile = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('openward/sessions'),
          null,
        );
  });

  /// A session more, with the start page in front of it.
  void open() {
    ref.read(tabsProvider.notifier)
      ..openHost(_host)
      ..showStart();
  }

  void close() {
    ref.read(tabsProvider.notifier)
      ..close(0)
      ..showStart();
  }

  Future<void> turn(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    _onItsSide(tester);
  }

  Future<void> start(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = size;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: ref,
        child: MaterialApp(
          theme: materialTheme(OwThemes.grafito),
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          // The test font is twice as wide as a real one.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(0.5)),
            child: child!,
          ),
          home: const Home(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    _onItsSide(tester);
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  }

  for (final (name, size) in [
    ('a phone', _portrait),
    ('a phone on its side', _landscape),
    ('a tablet', _tablet),
  ]) {
    testWidgets('$name tells how many sessions are open', (tester) async {
      Device.debugMobile = true;
      await start(tester, size);
      // The first count too, and also none: a service left by a process
      // that is gone stops here.
      expect(told, [0]);
      open();
      await tester.pump();
      open();
      await tester.pump();
      expect(told, [0, 1, 2]);
      close();
      await tester.pump();
      expect(told, [0, 1, 2, 1]);
      await end(tester);
    });
  }

  testWidgets('sessions closed on its side are told, and a turn tells none '
      'again', (tester) async {
    Device.debugMobile = true;
    await start(tester, _portrait);
    open();
    await tester.pump();
    expect(told, [0, 1]);
    await turn(tester, _landscape);
    expect(told, [0, 1]);
    close();
    await tester.pump();
    expect(told, [0, 1, 0]);
    await turn(tester, _portrait);
    expect(told, [0, 1, 0]);
    await end(tester);
  });

  testWidgets('a computer tells nobody', (tester) async {
    Device.debugMobile = false;
    await start(tester, _tablet);
    open();
    await tester.pump();
    expect(told, isEmpty);
    await end(tester);
  });
}
