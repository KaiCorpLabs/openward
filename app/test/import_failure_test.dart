// An import that fails: the preview stays open, says at which item it
// stopped, and what was picked can be tried again without reading the
// file once more (DT-101).

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/hosts/editors.dart' show EditorFrame;
import 'package:vaelik/identities/identities.dart';
import 'package:vaelik/import/programs.dart';
import 'package:vaelik/import/termius_consent.dart';
import 'package:vaelik/keys/keys.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/programs.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/notices.dart' show DetailsButton;
import 'package:vaelik/ui/themes.dart';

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

class _Core extends FakeVaelik {
  _Core({this.termius = false, this.failure, this.previewFails});

  /// What is there is Termius's.
  final bool termius;

  /// Why it cannot be read, asked or not.
  final ReadFailure? failure;

  /// What stops the preview of what was read.
  final Exception? previewFails;

  final data = _Data();

  /// How each import ends, in order; the choices they were given.
  final answers = <Completer<ProgramReport>>[];
  final choices = <ProgramChoice>[];

  /// Each time it was read, and whether the user had said yes to Termius.
  final reads = <bool>[];

  /// How many times the keys of ~/.ssh were asked for.
  var keyReads = 0;
  List<SshKey> keyList = const [];

  @override
  Future<List<SshKey>> keys() async {
    keyReads++;
    return keyList;
  }

  @override
  Future<ProgramRead> readProgram({
    required String path,
    required bool termiusConfirmed,
  }) async {
    reads.add(termiusConfirmed);
    if (termius && !termiusConfirmed) {
      return const ProgramRead(
        failure: ReadFailure(
          kind: ReadFailureKind.termiusUnconfirmed,
          program: ProgramKind.termius,
          message: '',
        ),
      );
    }
    return failure == null
        ? ProgramRead(data: data)
        : ProgramRead(failure: failure);
  }

  @override
  Future<ProgramPreview> previewProgram({required ProgramData data}) async {
    if (previewFails case final why?) throw why;
    return ProgramPreview(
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
  }

  @override
  Future<ProgramReport> importProgramSelection({
    required ProgramData data,
    required ProgramChoice choice,
  }) async {
    choices.add(choice);
    answers.add(Completer());
    // The vault tells of its change before the files of its keys are in
    // their place; with nothing but keys to save, it has nothing to tell.
    if (tells) tellChange();
    return answers.last.future;
  }

  bool tells = true;

  var identityReads = 0;

  @override
  Future<List<IdentityView>> identities() async {
    identityReads++;
    return const [];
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

ProgramReport _report(int hosts, {List<String> savedKeys = const []}) =>
    ProgramReport(
      hosts: hosts,
      groups: 1,
      identities: 0,
      tunnels: 0,
      snippets: 0,
      knownHosts: 0,
      skipped: 0,
      savedKeys: savedKeys,
      exposedKeys: const [],
      withoutKey: const [],
      warnings: const [],
    );

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  /// Of the last one opened.
  late ProviderContainer container;

  Future<(_Core, Future<void>)> open(
    WidgetTester tester, [
    _Core? given,
    ProgramKind? program,
  ]) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final core = given ?? _Core();
    container = fakeContainer(core);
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
    final done = importFromProgram(
      root,
      container,
      path: '/tmp/putty.reg',
      program: program,
    );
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
    expect((core.reads.length, core.data.disposed), (1, 1));
  });

  testWidgets('while it comes in the button says so', (tester) async {
    final (core, done) = await open(tester);
    Finder button(String label) => find.widgetWithText(FilledButton, label);
    await tester.tap(button(es.importN(2)));
    await tester.pump();
    expect(button(es.importN(2)), findsNothing);
    expect(tester.widget<FilledButton>(button(es.importingNow)).enabled, false);
    expect(
      find.descendant(
        of: button(es.importingNow),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    // Nor do the keys start it twice.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pump();
    expect(core.choices, hasLength(1));

    core.answers.last.completeError(_refused);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(button(es.importN(2))).enabled, true);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.text(es.cancel));
    await tester.pumpAndSettle();
    await done;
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

  /// A folder dropped on the window may be Termius's: nothing of it is read
  /// before the user knows what that is (SG-113).
  testWidgets('Termius\'s data is asked about however it got here', (
    tester,
  ) async {
    var (core, done) = await open(tester, _Core(termius: true));
    expect(find.text(es.termiusTitle), findsOneWidget);
    expect(find.byType(EditorFrame), findsNothing);
    await tester.tap(find.text(es.cancel));
    await tester.pumpAndSettle();
    await done;
    expect(core.reads, [false]);
    expect(find.byType(AlertDialog), findsNothing, reason: 'nothing failed');

    (core, done) = await open(tester, _Core(termius: true));
    await tester.tap(find.text(es.continueLabel));
    await tester.pumpAndSettle();
    expect(core.reads, [false, true]);
    expect(find.byType(EditorFrame), findsOneWidget);
    await tester.tap(find.text(es.cancel));
    await tester.pumpAndSettle();
    await done;
    expect(core.data.disposed, 1);
  });

  testWidgets('from its button, Termius\'s data is asked about once', (
    tester,
  ) async {
    final (core, done) = await open(
      tester,
      _Core(termius: true),
      ProgramKind.termius,
    );
    expect(core.reads, isEmpty, reason: 'nothing before the answer');
    await tester.tap(find.text(es.continueLabel));
    await tester.pumpAndSettle();
    expect(core.reads, [true]);
    expect(find.byType(EditorFrame), findsOneWidget);
    await tester.tap(find.text(es.cancel));
    await tester.pumpAndSettle();
    await done;
  });

  /// Only macOS asks the user before it gives another program's key: on
  /// Windows and Linux this question is the only one, and says so.
  testWidgets(
    'what the system will do is what this system does',
    (tester) async {
      final (_, done) = await open(tester, _Core(termius: true));
      final (introduction, locked) = switch (defaultTargetPlatform) {
        TargetPlatform.windows => (
          es.termiusIntroWindows,
          es.readTermiusKeychainWindows,
        ),
        TargetPlatform.linux => (
          es.termiusIntroLinux,
          es.readTermiusKeychainOther,
        ),
        _ => (es.termiusIntro, es.readTermiusKeychain),
      };
      expect(find.text(introduction), findsOneWidget);
      const refused = ReadFailure(
        kind: ReadFailureKind.termiusKeychain,
        program: ProgramKind.termius,
        message: '',
      );
      expect(readFailureText(es, refused), locked);
      await tester.tap(find.text(es.cancel));
      await tester.pumpAndSettle();
      await done;
      final promises = defaultTargetPlatform == TargetPlatform.macOS;
      for (final (l, allow, on) in [
        (es, 'Permitir', 'pulsas «Continuar»'),
        (
          lookupAppLocalizations(const Locale('en')),
          'Allow',
          'choose “Continue”',
        ),
      ]) {
        final said = '${termiusIntroduction(l)} ${readFailureText(l, refused)}';
        expect(said.contains(allow), promises);
        expect(said.contains(on), !promises);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets('a preview that fails is told, and what was read goes', (
    tester,
  ) async {
    final core = _Core(
      previewFails: const VaultError(
        kind: VaultErrorKind.locked,
        message: 'locked',
      ),
    );
    final (_, done) = await open(tester, core);
    await done;
    expect(find.byType(EditorFrame), findsNothing);
    expect(core.data.disposed, 1);
  });

  /// The core puts them in ~/.ssh after the vault has told of its change.
  testWidgets('keys saved to ~/.ssh are listed at once', (tester) async {
    final (core, done) = await open(tester);
    final keys = container.listen(keysProvider, (_, _) {});
    addTearDown(keys.close);
    await tester.pumpAndSettle();
    expect(core.keyReads, 1);
    frame(tester).onSave();
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pump();
    expect(core.keyReads, 2, reason: 'the vault told, before the files came');
    core.answers.last.complete(
      _report(2, savedKeys: const ['~/.ssh/putty-web']),
    );
    await tester.pumpAndSettle();
    expect(core.keyReads, 3, reason: 'the files are there now');
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    await done;
  });

  /// An identity that was here and had its key missing has it now, and
  /// nothing changed in the vault.
  testWidgets('a key saved alone is no longer missing', (tester) async {
    final (core, done) = await open(tester, _Core()..tells = false);
    final identities = container.listen(identitiesProvider, (_, _) {});
    addTearDown(identities.close);
    await tester.pumpAndSettle();
    expect(core.identityReads, 1);
    frame(tester).onSave();
    await tester.pump();
    core.answers.last.complete(
      _report(0, savedKeys: const ['~/.ssh/putty-web']),
    );
    await tester.pumpAndSettle();
    expect(core.identityReads, 2);
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    await done;
  });

  /// Brought alone it changes what was here and had no key: the report says
  /// whose it is now.
  testWidgets('a key saved says who uses it now', (tester) async {
    SshKey key(String name, List<String> usedBy) => SshKey(
      path: '~/.ssh/$name',
      name: name,
      encrypted: true,
      securityKey: false,
      hasPublic: true,
      certificate: false,
      usedBy: usedBy,
      damaged: false,
    );
    final (core, done) = await open(tester);
    core.keyList = [
      key('mine', const ['db']),
      key('putty-ops', const []),
      key('putty-web', const ['bastion', 'deploy', 'web-9']),
    ];
    frame(tester).onSave();
    await tester.pump();
    core.answers.last.complete(
      _report(0, savedKeys: const ['~/.ssh/putty-ops', '~/.ssh/putty-web']),
    );
    await tester.pumpAndSettle();
    expect(find.text(es.madeKey('~/.ssh/putty-ops')), findsOneWidget);
    expect(find.text(es.madeKey('~/.ssh/putty-web')), findsOneWidget);
    expect(find.byIcon(Icons.link), findsOneWidget);
    expect(
      find.text(es.madeKeyUsers(3, es.namesAndMore('bastion, deploy', 1))),
      findsOneWidget,
    );
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    await done;
  });

  /// Telnet hosts come; what it says does not come must not name them.
  testWidgets('what Termius leaves behind is what is left behind', (
    tester,
  ) async {
    final (_, done) = await open(tester, _Core(termius: true));
    expect(find.text(es.termiusLeavesSerial), findsOneWidget);
    await tester.tap(find.text(es.cancel));
    await tester.pumpAndSettle();
    await done;
    for (final language in ['es', 'en']) {
      final l = lookupAppLocalizations(Locale(language));
      expect(l.termiusBringsHosts, contains('Telnet'));
      expect(l.termiusLeavesSerial, isNot(contains('Telnet')));
    }
  });

  testWidgets('why Termius could not be read, each in its words', (
    tester,
  ) async {
    for (final (kind, text, details) in [
      (ReadFailureKind.termiusKeychain, es.readTermiusKeychain, true),
      (ReadFailureKind.termiusTooBig, es.readTermiusTooBig, true),
      (ReadFailureKind.termiusNoKey, es.readTermiusNoKey, false),
      (ReadFailureKind.termiusNoSecretTool, es.readTermiusNoSecretTool, false),
    ]) {
      final failure = ReadFailure(
        kind: kind,
        program: ProgramKind.termius,
        message: 'the core\'s words',
      );
      final (_, done) = await open(tester, _Core(failure: failure));
      expect(find.text(text), findsOneWidget, reason: '$kind');
      expect(
        find.byType(DetailsButton),
        details ? findsOneWidget : findsNothing,
        reason: '$kind',
      );
      await tester.tap(find.text(es.ok));
      await tester.pumpAndSettle();
      await done;
    }
  });
}
