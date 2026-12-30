// How a host is doing by its open sessions, said the same everywhere: the
// sidebar, the rail, the hosts and the start page (UI-141).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/platform.dart';
import 'package:openward/home/start_page.dart';
import 'package:openward/hosts/hosts_page.dart';
import 'package:openward/hosts/rail.dart';
import 'package:openward/hosts/sidebar.dart';
import 'package:openward/l10n/app_localizations.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/src/rust/api/vault.dart';
import 'package:openward/tabs/tabs.dart';
import 'package:openward/terminal/controller.dart';
import 'package:openward/ui/widgets.dart';

import 'fakes.dart';
import 'phone.dart';
import 'sftp_fakes.dart' show sftpConnected, sftpCut;

/// A session as it is now, and nothing else.
class _Now extends Fake implements TerminalController {
  _Now(this.phase, {this.stalledSince, this.error});

  @override
  Phase phase;
  @override
  DateTime? stalledSince;
  @override
  String? error;
  @override
  ClosedView? closed;
}

const _host = HostView(
  id: 'h',
  label: 'web-1',
  address: '10.0.0.1',
  tags: [],
  user: 'deploy',
  port: 22,
  favorite: 0,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
);

final _silent = event(
  SessionEventKind.health,
  health: HealthView(stalled: true, silentMs: BigInt.from(5000)),
);
final _answers = event(
  SessionEventKind.health,
  health: HealthView(stalled: false, silentMs: BigInt.zero, rttMs: 12),
);

void main() {
  setUpAll(initPhone);
  final es = lookupAppLocalizations(const Locale('es'));

  test('the best of its sessions counts, in whatever order they are', () {
    final connected = _Now(Phase.connected);
    final silent = _Now(Phase.connected, stalledSince: DateTime.now());
    final connecting = _Now(Phase.connecting);
    final reconnecting = _Now(Phase.reconnecting);
    final failed = _Now(Phase.closed, error: 'refused');
    final closed = _Now(Phase.closed);
    for (final (sessions, status) in [
      (<_Now>[], Status.idle),
      ([closed], Status.idle),
      ([silent], Status.warning),
      ([failed, closed], Status.failed),
      ([connecting, failed], Status.connecting),
      ([silent, reconnecting], Status.warning),
      ([silent, failed], Status.warning),
      ([silent, connected], Status.connected),
      ([silent, connecting, failed, closed, connected], Status.connected),
    ]) {
      expect(hostStatus(sessions), status);
      expect(hostStatus(sessions.reversed), status);
    }
    expect(
      {for (final s in Status.values) hostStatusText(es, s)},
      hasLength(Status.values.length),
      reason: 'each says something else',
    );
  });

  late PhoneCore core;
  late ProviderContainer ref;
  setUp(() {
    Device.debugMobile = false;
    core = PhoneCore()..hostList = [_host];
    ref = phoneContainer(core);
  });

  Future<void> send(WidgetTester tester, SessionEvent e) async {
    core.lastEvents.add(e);
    await tester.pump();
    await tester.pump();
  }

  /// `page` with a session of the host that is up.
  Future<void> show(WidgetTester tester, Widget page) async {
    ref.read(tabsProvider.notifier).openHost(_host);
    await startPhone(
      tester,
      ref,
      size: const Size(1200, 800),
      home: Scaffold(body: page),
    );
    await send(tester, sftpConnected);
  }

  /// The session closes, and with it what counts its time.
  Future<void> end(WidgetTester tester) async {
    ref.read(tabsProvider.notifier).close(0);
    await endPhone(tester);
  }

  testWidgets('the sidebar says that it does not answer', (tester) async {
    final semantics = tester.ensureSemantics();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await show(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 260, child: Sidebar(searchFocus: focus)),
      ),
    );
    expect(find.byTooltip(es.statusConnected), findsWidgets);
    await send(tester, _silent);
    expect(find.byTooltip(es.statusNotAnswering), findsWidgets);
    expect(find.byTooltip(es.statusConnected), findsNothing);
    expect(find.byTooltip(es.statusIdle), findsNothing);
    // Its row in the open tabs, which has the mark alone.
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('sidebar.open.web-1')))
          .label,
      contains(es.statusNotAnswering),
    );
    semantics.dispose();
    await end(tester);
  });

  testWidgets('the rail says it too', (tester) async {
    await show(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 52, child: SidebarRail(onSearch: () {})),
      ),
    );
    String hint() => tester
        .widget<Tooltip>(
          find.descendant(
            of: find.byKey(const ValueKey('rail.favorite.web-1')),
            matching: find.byType(Tooltip),
          ),
        )
        .message!;
    expect(hint(), contains(es.hostsOpenNow));
    await send(tester, _silent);
    expect(hint(), contains(es.statusNotAnswering));
    expect(hint(), isNot(contains(es.hostsOpenNow)));
    // In the list of what is open, where there is only its mark.
    await tester.tap(find.byKey(const ValueKey('rail.open')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('rail.open.web-1')))
          .getSemanticsData()
          .label,
      contains(es.statusNotAnswering),
    );
    await end(tester);
  });

  testWidgets('so does the hosts page, instead of when it was last used', (
    tester,
  ) async {
    await show(tester, const HostsPage());
    expect(find.text(es.hostsOpenNow), findsOneWidget);
    await send(tester, _silent);
    expect(find.text(es.statusNotAnswering), findsOneWidget);
    expect(find.text(es.hostsOpenNow), findsNothing);
    await send(tester, sftpCut);
    expect(find.text(es.statusConnecting), findsOneWidget);
    await end(tester);
  });

  testWidgets('and the start page, without a tab opening or closing', (
    tester,
  ) async {
    await show(tester, const StartPage());
    expect(find.byTooltip(es.statusConnected), findsOneWidget);
    await send(tester, _silent);
    expect(find.byTooltip(es.statusConnected), findsNothing);
    expect(find.byTooltip(es.statusNotAnswering), findsOneWidget);
    await send(tester, _answers);
    expect(find.byTooltip(es.statusConnected), findsOneWidget);
    await end(tester);
  });
}
