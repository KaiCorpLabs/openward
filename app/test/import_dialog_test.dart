// «Import…» opens at once, and looks for programs with the files already
// there to choose (UI-147).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/import/import_dialog.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/src/rust/api/programs.dart';
import 'package:openward/src/rust/api/vault.dart';
import 'package:openward/ui/themes.dart';

import 'fakes.dart';

/// Looks for as long as the test says.
class _Core extends FakeOpenWard {
  final programs = Completer<List<FoundProgram>>();
  final sshConfig = Completer<List<ImportPreview>>();
  int reads = 0;

  @override
  Future<List<FoundProgram>> installedPrograms() => programs.future;

  @override
  Future<List<ImportPreview>> previewSshConfig({String? file}) {
    reads++;
    return sshConfig.future;
  }
}

const _web = ImportPreview(
  alias: 'web',
  address: 'web.example.com',
  jumps: [],
  existing: false,
  tunnels: 0,
);

const _termius = FoundProgram(
  program: ProgramKind.termius,
  path: '/tmp/Termius',
);

const _tabby = FoundProgram(
  program: ProgramKind.tabby,
  path: '/tmp/tabby/config.yaml',
);

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  /// The title of what is on this computer, as titles are shown.
  final here = find.text(es.onThisComputer.toUpperCase());

  Future<_Core> open(WidgetTester tester, {bool sshConfig = true}) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final core = _Core();
    late BuildContext root;
    late WidgetRef ref;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: fakeContainer(core),
        child: MaterialApp(
          theme: materialTheme(OwThemes.grafito),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('es'),
          home: Scaffold(
            body: Consumer(
              builder: (context, r, _) {
                root = context;
                ref = r;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    unawaited(showImport(root, ref, sshConfig: sshConfig));
    // Not settled: something goes round while it looks.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return core;
  }

  testWidgets('it opens while it looks', (tester) async {
    final core = await open(tester);
    expect(find.text(es.importHostsTitle), findsOneWidget);
    expect(here, findsOneWidget);
    expect(find.text(es.lookingForPrograms), findsOneWidget);
    expect(find.byKey(const ValueKey('import.csv')), findsOneWidget);
    expect(find.text('Termius'), findsNothing);

    core.programs.complete([_termius]);
    await tester.pump();
    await tester.pump();
    expect(find.text(es.lookingForPrograms), findsOneWidget);

    core.sshConfig.complete([_web]);
    await tester.pumpAndSettle();
    expect(find.text('Termius'), findsOneWidget);
    expect(find.text('~/.ssh/config'), findsOneWidget);
    expect(find.text(es.lookingForPrograms), findsNothing);

    // What it found there is what is shown next.
    await tester.tap(find.text(es.review));
    await tester.pumpAndSettle();
    expect(find.text('web'), findsOneWidget);
    expect(core.reads, 1);
  });

  /// A row that came in over another would take its place under the pointer,
  /// and its keyboard.
  testWidgets('what is found comes in all at once', (tester) async {
    for (final sshFirst in [true, false]) {
      final core = await open(tester);
      void ssh() => core.sshConfig.complete([_web]);
      void programs() => core.programs.complete([_tabby]);
      sshFirst ? ssh() : programs();
      await tester.pump();
      await tester.pump();
      expect(find.text(es.review), findsNothing, reason: 'ssh: $sshFirst');
      expect(find.text(es.lookingForPrograms), findsOneWidget);
      sshFirst ? programs() : ssh();
      await tester.pumpAndSettle();
      expect(find.text(es.review), findsNWidgets(2));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('import.from.tabby'))).dy,
        lessThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('import.from.ssh-config')))
              .dy,
        ),
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('what fails is not there, and the rest is', (tester) async {
    final core = await open(tester);
    core.programs.completeError(
      const VaultError(kind: VaultErrorKind.locked, message: 'locked'),
    );
    core.sshConfig.complete([_web]);
    await tester.pumpAndSettle();
    expect(find.text('~/.ssh/config'), findsOneWidget);
    expect(find.text(es.lookingForPrograms), findsNothing);
  });

  testWidgets('with nothing found, only the files are left', (tester) async {
    final core = await open(tester, sshConfig: false);
    expect(find.text(es.lookingForPrograms), findsOneWidget);
    core.programs.complete([]);
    await tester.pumpAndSettle();
    expect(here, findsNothing);
    expect(find.byKey(const ValueKey('import.csv')), findsOneWidget);
    expect(core.reads, 0);
  });

  testWidgets('closed before it is done looking', (tester) async {
    final core = await open(tester);
    await tester.tap(find.text(es.close));
    await tester.pumpAndSettle();
    core.programs.complete([_termius]);
    core.sshConfig.completeError(
      const VaultError(kind: VaultErrorKind.locked, message: 'locked'),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(es.importHostsTitle), findsNothing);
  });
}
