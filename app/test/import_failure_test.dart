// An import that fails: the preview stays open, says at which item it
// stopped, and what was picked can be tried again without reading the
// file once more (DT-101).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/hosts/editors.dart' show EditorFrame;
import 'package:openward/import/programs.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/src/rust/api/programs.dart';
import 'package:openward/src/rust/api/tunnels.dart';
import 'package:openward/src/rust/api/vault.dart';
import 'package:openward/ui/themes.dart';

import 'fakes.dart';

class _Data extends Fake implements ProgramData {
  var disposed = 0;

  @override
  void dispose() => disposed++;
}

ProgramItem _item(String label, {String? unsupported}) => ProgramItem(
  id: label,
  isGroup: false,
  label: label,
  address: unsupported == null ? '$label.example.com' : '',
  existing: false,
  unsupported: unsupported,
  jumps: const [],
  tunnels: 0,
  tags: const [],
);

class _Core extends FakeOpenWard {
  final data = _Data();

  /// How each import ends, in order; the choices they were given.
  final answers = <Completer<ProgramReport>>[];
  final choices = <ProgramChoice>[];
  var reads = 0;

  @override
  Future<ProgramRead> readProgram({required String path}) async {
    reads++;
    return ProgramRead(data: data);
  }

  @override
  ProgramPreview previewProgram({required ProgramData data}) => ProgramPreview(
    program: ProgramKind.putty,
    items: [
      _item('web-1'),
      _item('web-2'),
      _item('colores', unsupported: noAddress),
    ],
    identities: 0,
    newIdentities: 0,
    newTunnels: 0,
    newSnippets: 0,
    newKnownHosts: 0,
    keys: const [],
    warnings: const [],
    passwords: 0,
    passphrases: 0,
  );

  @override
  Future<ProgramReport> importProgramSelection({
    required ProgramData data,
    required ProgramChoice choice,
  }) {
    choices.add(choice);
    answers.add(Completer());
    return answers.last.future;
  }

  @override
  List<TunnelView> tunnels() => const [];

  @override
  Stream<bool> watchTunnels() => const Stream.empty();
}

const _refused = ProgramImportError(
  kind: VaultErrorKind.invalid,
  item: 'web-2',
  message: '«web-2»: a host needs a label and an address',
);

ProgramReport _report(int hosts) => ProgramReport(
  hosts: hosts,
  groups: 1,
  identities: 0,
  tunnels: 0,
  snippets: 0,
  knownHosts: 0,
  skipped: 0,
  savedKeys: const [],
  exposedKeys: const [],
  withoutKey: const [],
  warnings: const [],
);

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  Future<(_Core, Future<void>)> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final core = _Core();
    final container = fakeContainer(core);
    late BuildContext root;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: materialTheme(OwThemes.grafito),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('es'),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                root = context;
                return const Text('la ventana');
              },
            ),
          ),
        ),
      ),
    );
    final done = importFromProgram(root, container, path: '/tmp/putty.reg');
    await tester.pumpAndSettle();
    return (core, done);
  }

  EditorFrame frame(WidgetTester tester) =>
      tester.widget<EditorFrame>(find.byType(EditorFrame));

  testWidgets('one that fails names the item and can be tried again', (
    tester,
  ) async {
    final (core, done) = await open(tester);
    expect(find.text(es.previewNoAddress), findsOneWidget);
    frame(tester).onSave();
    await tester.pump();
    expect(core.choices.single.hosts, ['web-1', 'web-2']);
    expect(frame(tester).saveEnabled, isFalse, reason: 'it is coming in');

    core.answers.last.completeError(_refused);
    await tester.pumpAndSettle();
    expect(
      find.text(es.importFailedItem('web-2', es.errInvalid)),
      findsOneWidget,
    );
    expect(core.data.disposed, 0, reason: 'what was read is still needed');

    // Without it, the rest comes.
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is Checkbox && w.semanticLabel == 'web-2',
      ),
    );
    await tester.pumpAndSettle();
    frame(tester).onSave();
    await tester.pump();
    expect(core.choices.last.hosts, ['web-1']);
    core.answers.last.complete(_report(1));
    await tester.pumpAndSettle();
    expect(find.byType(EditorFrame), findsNothing);
    expect(find.text('• ${es.checkNoAddress('colores')}'), findsOneWidget);
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    await done;
    expect((core.reads, core.data.disposed), (1, 1));
  });

  /// Cancelled with the import on its way: that cannot be undone, so what
  /// came in (or why it did not) is still said, and only the preview goes.
  testWidgets('closed halfway, it still says how it went', (tester) async {
    for (final fails in [true, false]) {
      final (core, done) = await open(tester);
      frame(tester).onSave();
      await tester.pump();
      await tester.tap(find.text(es.cancel));
      if (fails) {
        await tester.pump();
        core.answers.last.completeError(_refused);
        await tester.pumpAndSettle();
        expect(
          find.text(es.importFailedItem('web-2', es.errInvalid)),
          findsOneWidget,
        );
      } else {
        await tester.pump();
        core.answers.last.complete(_report(2));
        await tester.pumpAndSettle();
        expect(find.text(es.reportTitle(2, 'PuTTY')), findsOneWidget);
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();
      }
      await done;
      expect(find.text('la ventana'), findsOneWidget);
      expect(core.data.disposed, 1);
    }
  });
}
