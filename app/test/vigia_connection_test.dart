import 'package:vaelik/core/vault_changes.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/connection.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/connection_motion.dart';
import 'package:vaelik/tabs/connection_panels.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/tokens.dart';
import 'package:vaelik/ui/vigia_art.dart';
import 'package:vaelik/ui/widgets.dart';

import 'vigia_fixtures.dart';

ClosedView _failure(FailureKind kind) => ClosedView(
  failure: FailureView(
    kind: kind,
    net: kind == FailureKind.network ? NetKind.silent : null,
    message: 'Synthetic diagnostic string',
    label: 'Atlas',
    host: 'atlas.example.com',
    port: 22,
    user: 'deploy',
    algorithm: 'ssh-ed25519',
    fingerprint: 'SHA256:synthetic',
    key: '',
    methods: const [],
    reason: '',
    previous: const [],
    seconds: 30,
    expiredCertificate: '',
  ),
);

class _SystemCore extends VigiaCore {
  final probes = <String>[];

  @override
  Future<bool> readOsRelease({required String id}) async {
    probes.add(id);
    return false;
  }
}

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'one signal for a pending connection and a distinct cancellation at $scale',
      (tester) async {
        final core = VigiaCore();
        final ref = await vigiaDesktop(
          tester,
          data: core,
          scale: scale,
          size: scale == 2 ? const Size(760, 480) : const Size(1280, 800),
        );
        ref
            .read(settingsProvider.notifier)
            .update((s) => s.copyWith(motion: MotionChoice.reduce));
        ref.read(tabsProvider.notifier).openHost(core.hostList.first);
        final c = ref.read(tabsProvider).currentSession!;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byType(ConnectingCard), findsNothing);
        await tester.pump(OwMotion.showAfter);
        await tester.pumpAndSettle();
        expect(find.byType(ConnectingCard), findsOneWidget);
        expect(find.byType(RouteGraphic), findsNothing);
        if (scale == 1) expect(find.byType(VigiaPortrait), findsOneWidget);
        expect(find.byType(OwSpinner), findsNothing);
        await captureVigia(tester, 'conectando-${scale.toInt()}');
        c
          ..route = ['Bastión', 'Atlas']
          ..stage = const StageView(
            hop: 1,
            hops: 2,
            label: 'Atlas',
            stage: StageKind.authenticating,
          )
          ..notify();
        await tester.pumpAndSettle();
        if (scale == 1) expect(find.byType(RouteGraphic), findsOneWidget);
        expect(find.byType(VigiaPortrait), findsNothing);
        expect(find.byType(OwSpinner), findsNothing);
        await captureVigia(tester, 'ruta-${scale.toInt()}');
        await tester.tap(vigiaKey('vigia.cancelConnect'));
        await tester.pumpAndSettle();
        expect(c.cancelled, isTrue);
        expect(vigiaKey('vigia.retryConnection'), findsNothing);
        expect(vigiaKey('vigia.backHosts'), findsOneWidget);
        await captureVigia(tester, 'cancelada-${scale.toInt()}');
        await tester.ensureVisible(vigiaKey('vigia.backHosts'));
        await tester.tap(vigiaKey('vigia.backHosts'));
        await tester.pumpAndSettle();
        expect(
          (ref.read(tabsProvider).current as PageTab).page,
          PageKind.hosts,
        );
        expect(ref.read(tabsProvider).sessions, isEmpty);
        await finishVigia(tester, ref);
      },
    );
  }

  for (final kind in [
    FailureKind.hostKeyRejected,
    FailureKind.hostKeyRevoked,
    FailureKind.cancelled,
    FailureKind.network,
  ]) {
    testWidgets(
      'a failed ${kind.name} connection offers the appropriate action',
      (tester) async {
        final core = VigiaCore();
        final ref = await vigiaDesktop(tester, data: core);
        ref.read(tabsProvider.notifier).openHost(core.hostList.first);
        final c = ref.read(tabsProvider).currentSession!;
        c
          ..phase = Phase.closed
          ..closed = _failure(kind)
          ..notify();
        await tester.pumpAndSettle();
        expect(find.byType(FailureCard), findsOneWidget);
        final cancelled =
            kind == FailureKind.hostKeyRejected ||
            kind == FailureKind.cancelled;
        expect(
          find.bySemanticsLabel(
            RegExp('Atlas, Producción, Conexión cancelada'),
          ),
          cancelled ? findsOneWidget : findsNothing,
        );
        expect(find.text('Detalles'), findsOneWidget);
        expect(
          find.textContaining('Synthetic diagnostic string'),
          findsNothing,
        );
        await captureVigia(tester, 'fallo-${kind.name}');
        if (kind == FailureKind.network) {
          expect(vigiaKey('vigia.backHosts'), findsNothing);
          await tester.tap(vigiaKey('vigia.reviewDestination'));
          await tester.pumpAndSettle();
          expect(find.text('Editar host'), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(c.phase, Phase.closed);
          await tester.tap(vigiaKey('vigia.retryConnection'));
          await tester.pump();
          expect(c.phase, Phase.connecting);
        } else {
          expect(vigiaKey('vigia.retryConnection'), findsNothing);
          expect(vigiaKey('vigia.backHosts'), findsOneWidget);
          await tester.pump(const Duration(minutes: 1));
          expect(c.phase, Phase.closed);
        }
        await finishVigia(tester, ref);
      },
    );
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'system identification never covers the session and requires consent at $scale',
      (tester) async {
        final core = _SystemCore();
        final ref = await vigiaDesktop(
          tester,
          data: core,
          connected: true,
          scale: scale,
          size: scale == 2 ? const Size(760, 480) : const Size(1280, 800),
        );
        ref.read(tabsProvider.notifier).select(0);
        await tester.pumpAndSettle();
        final l = tester.element(vigiaKey('vigia.session.menu')).l10n;
        final previous = systemsNotTold.value;
        addTearDown(() => systemsNotTold.value = previous);
        systemsNotTold.value = ['brisa'];
        await tester.pumpAndSettle();
        expect(vigiaKey('system.offer'), findsNothing);
        expect(core.probes, isEmpty);

        Future<void> ask() async {
          await tester.tap(vigiaKey('vigia.session.menu'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text(l.findOutSystem));
          await tester.tap(find.text(l.findOutSystem));
          await tester.pumpAndSettle();
          expect(find.textContaining('/etc/os-release'), findsOneWidget);
          expect(vigiaKey('vigia.system.enable'), findsOneWidget);
        }

        await ask();
        await captureVigia(tester, 'sistema-${scale.toInt()}');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(vigiaKey('vigia.system.enable'), findsNothing);
        expect(core.probes, isEmpty);
        await ask();
        // Even a confirmed request may not run against a stale destination.
        if (scale == 2) {
          core.hostList = core.hostList.where((h) => h.id != 'brisa').toList();
          ref.read(vaultChangesProvider.notifier).opened();
          await tester.pumpAndSettle();
        }
        await tester.tap(vigiaKey('vigia.system.enable'));
        await tester.pumpAndSettle();
        expect(core.probes, scale == 2 ? <String>[] : ['brisa']);
        expect(vigiaKey('vigia.system.enable'), findsNothing);
        await finishVigia(tester, ref);
      },
    );
  }

  testWidgets('a favorite starts a fresh session after a declined key', (
    tester,
  ) async {
    final data = VigiaCore();
    final ref = await vigiaDesktop(tester, data: data);
    final tabs = ref.read(tabsProvider.notifier);
    tabs.openHost(data.hostList.first);
    final old = ref.read(tabsProvider).currentSession!;
    old
      ..phase = Phase.closed
      ..closed = _failure(FailureKind.hostKeyRejected)
      ..notify();
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('sidebar.fold'));
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('rail.favorite.Atlas'));
    await tester.pump();
    final retry = ref.read(tabsProvider).currentSession!;
    expect(retry, isNot(same(old)));
    expect(retry.hostId, 'atlas');
    expect(retry.phase, Phase.connecting);
    await finishVigia(tester, ref);
  });
}
