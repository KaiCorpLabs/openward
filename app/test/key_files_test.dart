// Keys coming in, going out and going away: the dialogs of «Claves» and
// the credentials saved in the vault, with file dialogs that answer at once.

import 'dart:async';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/import/program_preview.dart';
import 'package:vaelik/import/program_report.dart';
import 'package:vaelik/keys/key_dialogs.dart';
import 'package:vaelik/keys/keys_page.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/security/credentials.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/programs.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/ui/widgets.dart';

import 'address_fake.dart';
import 'fakes.dart';
import 'key_fakes.dart';

/// Taps, and gives what looks at files time of its own: the test's clock
/// does not move the disk's.
Future<void> tapAndRead(WidgetTester t, Finder what) async {
  await t.tap(what);
  for (var i = 0; i < 10; i++) {
    await t.pump();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await t.pumpAndSettle();
}

/// As the system's dialogs give a path: `\` on Windows, where a file's name
/// is what follows the last one.
File fileIn(Directory dir, String name) =>
    File([dir.path, name].join(Platform.pathSeparator));

void main() {
  setUpAll(initAddresses);

  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('vaelik-keys-');
    FileSelectorPlatform.instance = files = Files();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('import', () {
    Future<Core> open(WidgetTester t) async {
      final core = Core();
      await pump(t, core, opener((c) => unawaited(showImportKeyDialog(c))));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      return core;
    }

    testWidgets('a file goes into the vault without being pasted (UI-105)', (
      t,
    ) async {
      final core = await open(t);
      expect(find.text('~/.ssh/'), findsOneWidget);
      await t.tap(keyed('importKey.inVault'));
      await t.pumpAndSettle();
      expect(find.text('~/.ssh/'), findsNothing, reason: 'it is no file there');
      expect(find.textContaining('~/.ssh'), findsNothing);

      final file = fileIn(dir, 'deploy.pem')..writeAsStringSync('x');
      files.open = file.path;
      await tapAndRead(t, find.text('Choose…'));
      expect(find.text('deploy.pem'), findsOneWidget);
      expect(enabled(t, 'importKey.save'), isTrue);

      // Taken back, there is nothing to import.
      await t.tap(keyed('importKey.clearFile'));
      await t.pumpAndSettle();
      expect(find.text('deploy.pem'), findsNothing);
      expect(enabled(t, 'importKey.save'), isFalse);

      await tapAndRead(t, find.text('Choose…'));
      await t.tap(keyed('importKey.save'));
      await t.pumpAndSettle();
      expect(core.calls, ['vault file deploy ${file.path}']);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('the keyboard learns nothing of a pasted key (SG-119)', (
      t,
    ) async {
      await open(t);
      final field = t.widget<TextField>(keyed('importKey.text'));
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isFalse);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      expect(field.smartDashesType, SmartDashesType.disabled);
      expect(field.smartQuotesType, SmartQuotesType.disabled);
    });

    testWidgets('a file too big to be a key is not read (SG-119)', (t) async {
      await open(t);
      final big = fileIn(dir, 'photo.raw');
      (big.openSync(mode: FileMode.write)..truncateSync(3 << 20)).closeSync();
      files.open = big.path;
      await tapAndRead(t, find.text('Choose…'));
      expect(find.text('That file is too big to be a key.'), findsOneWidget);
      final text = t.widget<TextField>(keyed('importKey.text')).controller!;
      expect(text.text, isEmpty);

      final small = fileIn(dir, 'id_small')..writeAsStringSync('key text');
      files.open = small.path;
      await tapAndRead(t, find.text('Choose…'));
      expect(text.text, 'key text');
      expect(find.text('That file is too big to be a key.'), findsNothing);
    });

    testWidgets('while it is brought in, its button says so', (t) async {
      final core = await open(t);
      final wait = core.importing = Completer();
      await t.enterText(keyed('importKey.text'), 'key text');
      await t.enterText(keyed('importKey.name'), 'deploy');
      await t.pump();
      expect(find.byType(OwSpinner), findsNothing);
      await t.tap(keyed('importKey.save'));
      await t.pump();
      expect(enabled(t, 'importKey.save'), isFalse);
      expect(
        find.descendant(
          of: keyed('importKey.save'),
          matching: find.byType(OwSpinner),
        ),
        findsOneWidget,
      );
      wait.complete();
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(core.calls, ['text deploy']);
    });

    testWidgets('a name taken in the vault is not said of ~/.ssh (DT-141)', (
      t,
    ) async {
      final core = await open(t)
        ..refuse = const SshKeyFailure(
          kind: SshKeyFailureKind.exists,
          message: 'x',
        );
      await t.tap(keyed('importKey.inVault'));
      await t.pumpAndSettle();
      final file = fileIn(dir, 'deploy')..writeAsStringSync('x');
      files.open = file.path;
      await tapAndRead(t, find.text('Choose…'));
      await t.tap(keyed('importKey.save'));
      await t.pumpAndSettle();
      expect(core.calls, hasLength(1));
      expect(
        find.textContaining('stored key named deploy already'),
        findsOneWidget,
      );
      expect(find.textContaining('~/.ssh'), findsNothing);
    });
  });

  group('a new key', () {
    Future<Core> open(WidgetTester t, {List<SshKey> saved = const []}) async {
      final core = Core()..saved = [...saved];
      await pump(t, core, const KeysPage());
      await t.tap(keyed('keys.new'));
      await t.pumpAndSettle();
      return core;
    }

    Future<void> protect(WidgetTester t, String phrase, String again) async {
      await t.enterText(keyed('newKey.passphrase'), phrase);
      await t.enterText(keyed('newKey.again'), again);
      await t.pump();
    }

    Future<void> make(WidgetTester t) async {
      await t.tap(keyed('newKey.make'));
      await t.pumpAndSettle();
    }

    testWidgets('two passphrases that differ make none', (t) async {
      final core = await open(t);
      await protect(t, 'one phrase', 'other phrase');
      await make(t);
      expect(find.text('The two passphrases differ.'), findsOneWidget);
      expect(core.calls, isEmpty);

      await protect(t, 'one phrase', 'one phrase');
      await make(t);
      expect(core.calls, ['make file id_ed25519 ed25519 one phrase']);
      expect(find.byType(AlertDialog), findsNothing);
      expect(keyed('key.id_ed25519'), findsOneWidget);
    });

    testWidgets('in the vault, of the chosen type, it is no file', (t) async {
      final core = await open(t);
      await t.tap(keyed('newKey.inVault'));
      await t.pumpAndSettle();
      await t.tap(find.text('ECDSA P-256'));
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('~/.ssh'),
        ),
        findsNothing,
      );
      await make(t);
      // Without a passphrase it is told so, not an empty one.
      expect(core.calls, ['make vault id_ecdsa ecdsa null']);
      expect(find.text('“id_ecdsa” saved.'), findsOneWidget);
    });

    for (final where in ['inVault', 'enclave']) {
      for (final (kind, said) in [
        (SshKeyFailureKind.exists, 'stored key named deploy already'),
        (SshKeyFailureKind.badName, 'it cannot be empty or that long'),
      ]) {
        testWidgets('$where: ${kind.name} is not said of ~/.ssh', (t) async {
          final core = await open(t)
            ..refuse = SshKeyFailure(kind: kind, message: 'x');
          await t.tap(keyed('newKey.$where'));
          await t.pumpAndSettle();
          await t.enterText(keyed('newKey.name'), 'deploy');
          await t.pump();
          await make(t);
          expect(core.calls, hasLength(1));
          Finder inDialog(String text) => find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining(text),
          );
          expect(inDialog(said), findsOneWidget);
          expect(inDialog('~/.ssh'), findsNothing);
          expect(inDialog('key file'), findsNothing);
          expect(enabled(t, 'newKey.make'), isTrue);
        });
      }
    }

    testWidgets('the vault locks while it is made: it is said', (t) async {
      final core = Core();
      await pump(t, core, const KeysPage(), locks: true);
      await t.tap(keyed('keys.new'));
      await t.pumpAndSettle();
      await t.tap(keyed('newKey.inVault'));
      await t.pumpAndSettle();
      final wait = core.making = Completer();
      await t.tap(keyed('newKey.make'));
      await t.pump();
      await core.lockVault();
      await frames(t);
      await core.unlockVault(password: '');
      await frames(t);
      wait.complete();
      await frames(t);
      expect(find.text(lockedMeanwhile), findsOneWidget);
      // It was made all the same, and the page has it.
      expect(keyed('key.id_ed25519'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a taken name is not offered, and is said if typed', (t) async {
      final core = await open(t, saved: [sshKey('~/.ssh/id_rsa', 'id_rsa')]);
      await t.tap(find.text('RSA 4096'));
      await t.pumpAndSettle();
      final name = t.widget<TextField>(keyed('newKey.name')).controller!;
      expect(name.text, 'id_rsa_2');

      core.refuse = const SshKeyFailure(
        kind: SshKeyFailureKind.exists,
        message: 'x',
      );
      await t.enterText(keyed('newKey.name'), 'config');
      await protect(t, 'a phrase', 'a phrase');
      await make(t);
      expect(find.textContaining('a file named config'), findsOneWidget);
      // Nothing was made, and another name can be tried.
      core.refuse = null;
      await t.enterText(keyed('newKey.name'), 'work');
      await protect(t, 'a phrase', 'a phrase');
      await make(t);
      expect(core.calls, [
        'make file config rsa a phrase',
        'make file work rsa a phrase',
      ]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(keyed('key.work'), findsOneWidget);
    });
  });

  testWidgets('the vault locks while a key comes in: it is said', (t) async {
    final core = Core();
    await pump(t, core, const KeysPage(), locks: true);
    await t.tap(keyed('keys.import'));
    await t.pumpAndSettle();
    final wait = core.importing = Completer();
    await t.enterText(keyed('importKey.text'), 'key text');
    await t.enterText(keyed('importKey.name'), 'deploy');
    await t.pump();
    await t.tap(keyed('importKey.save'));
    await t.pump();
    await core.lockVault();
    await frames(t);
    await core.unlockVault(password: '');
    await frames(t);
    wait.complete();
    await frames(t);
    expect(find.text(lockedMeanwhile), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  group('install (UI-140)', () {
    Future<Core> connecting(WidgetTester t) async {
      final core = Core();
      await pump(
        t,
        core,
        opener(
          (c) => unawaited(
            showInstallKeyDialog(c, sshKey('~/.ssh/a', 'a'), 'ssh-ed25519 A'),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.enterText(keyed('installKey.query'), 'demo@web.example');
      await t.pump();
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      return core;
    }

    Future<Core> writing(WidgetTester t) async {
      final core = await connecting(t);
      core.connection.add(event(SessionEventKind.connected));
      await t.pump();
      await t.pump();
      expect(core.server.closed, isFalse);
      expect(keyed('installKey.cancel'), findsOneWidget);
      return core;
    }

    // CX-130: on a phone on its side, with its keyboard up.
    testWidgets('what the server says leaves room for its password', (t) async {
      final core = await connecting(t);
      core.connection
        ..add(longBanner)
        ..add(event(SessionEventKind.prompt, prompt: passwordPrompt));
      await t.pump();
      t.view.physicalSize = const Size(800, 360);
      t.view.viewInsets = const FakeViewPadding(bottom: 200);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
      final go = find.text('Continue');
      await t.ensureVisible(go);
      await t.pump();
      expect(go.hitTestable(), findsOneWidget);
      expect(t.getRect(go).bottom, lessThan(160));
      await t.pumpWidget(const SizedBox());
    });

    for (final how in ['Cancel', 'Esc']) {
      testWidgets('$how leaves a server that does not answer', (t) async {
        final core = await writing(t);
        how == 'Esc'
            ? await t.sendKeyEvent(LogicalKeyboardKey.escape)
            : await t.tap(find.text('Cancel'));
        await t.pump();
        expect(core.server.closed, isTrue);
        expect(keyed('installKey.failed'), findsOneWidget);
        // It may have been written all the same.
        expect(find.textContaining('already there'), findsOneWidget);
        // What it says later changes nothing.
        core.server.written.complete(true);
        await t.pump();
        expect(keyed('installKey.failed'), findsOneWidget);
        await t.tap(keyed('installKey.close'));
        await t.pumpAndSettle();
        expect(find.byType(FilledButton), findsNothing);
      });
    }
  });

  group('export (SG-118)', () {
    Future<Core> export(
      WidgetTester t, {
      required TargetPlatform on,
      bool private = true,
      bool there = false,
    }) async {
      final core = Core()
        ..saved = [sshKey('~/.ssh/id_demo', 'id_demo')]
        ..private = private;
      final to = fileIn(dir, 'copy');
      if (there) to.writeAsStringSync('mine');
      files.save = to.path;
      await pump(t, core, const KeysPage(), platform: on);
      await t.tap(keyed('key.menu.id_demo'));
      await t.pumpAndSettle();
      await tapAndRead(t, find.text('Export…'));
      return core;
    }

    testWidgets('the core writes it, and it is told if others can read it', (
      t,
    ) async {
      final core = await export(
        t,
        on: TargetPlatform.macOS,
        private: false,
        there: true,
      );
      // The system's own dialog asked already.
      expect(core.calls, ['export ~/.ssh/id_demo replace:true']);
      expect(find.textContaining('can read it'), findsOneWidget);
    });

    testWidgets('kept private, it is only said where it went', (t) async {
      await export(t, on: TargetPlatform.macOS);
      expect(find.textContaining('copied to'), findsOneWidget);
      expect(find.textContaining('can read it'), findsNothing);
    });

    testWidgets('the dialog of Linux does not ask before replacing', (t) async {
      var core = await export(t, on: TargetPlatform.linux, there: true);
      expect(core.calls, isEmpty);
      expect(find.text('Replace copy?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(core.calls, isEmpty);

      core = await export(t, on: TargetPlatform.linux, there: true);
      await tapAndRead(t, find.text('Replace'));
      expect(core.calls, ['export ~/.ssh/id_demo replace:true']);
    });
  });

  group('keys page', () {
    testWidgets('deleting a stored key says what goes, not its reference', (
      t,
    ) async {
      final core = Core()
        ..saved = [
          sshKey(storedPath, 'deploy', usedBy: ['web-1']),
        ];
      await pump(t, core, const KeysPage());
      await t.tap(keyed('key.menu.deploy'));
      await t.pumpAndSettle();
      await t.tap(find.text('Delete…'));
      await t.pumpAndSettle();
      expect(find.textContaining('vault:'), findsNothing);
      expect(find.textContaining('.pub'), findsNothing);
      expect(
        find.textContaining('no longer be one of their keys'),
        findsOneWidget,
      );
      await t.tap(keyed('key.delete.confirm'));
      await t.pumpAndSettle();
      expect(core.calls, ['delete $storedPath']);
    });

    testWidgets('a damaged key is said to be, and can only be deleted', (
      t,
    ) async {
      final core = Core()..saved = [sshKey(storedPath, 'lost', damaged: true)];
      await pump(t, core, const KeysPage());
      expect(find.text('Damaged: it cannot be read'), findsOneWidget);
      expect(keyed('key.copy.lost'), findsNothing);
      expect(keyed('key.upload.lost'), findsNothing);
      await t.tap(keyed('key.menu.lost'));
      await t.pumpAndSettle();
      expect(find.text('Delete…'), findsOneWidget);
      expect(find.text('Export…'), findsNothing);
      expect(find.text('Rename…'), findsNothing);
    });
  });

  testWidgets('a saved credential is not gone in one click (DS-128)', (
    t,
  ) async {
    final core = Core();
    await pump(t, core, const StoredCredentials());
    await t.tap(find.byIcon(Icons.delete_outline));
    await t.pumpAndSettle();
    expect(core.calls, isEmpty);
    expect(find.text('Delete “demo@web-1”?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(core.calls, isEmpty);

    await t.tap(find.byIcon(Icons.delete_outline));
    await t.pumpAndSettle();
    await t.tap(keyed('credential.delete.confirm'));
    await t.pumpAndSettle();
    expect(core.calls, ['forget one']);
  });

  testWidgets(
    'a key without passphrase is said to stay in the clear (SG-117)',
    (t) async {
      ProgramKey key(String id, {required bool encrypted}) => ProgramKey(
        id: id,
        label: id,
        algorithm: 'Ed25519',
        saveAs: '~/.ssh/termius-$id',
        usedBy: 1,
        encrypted: encrypted,
      );
      final preview = ProgramPreview(
        program: ProgramKind.termius,
        items: const [],
        identities: 0,
        newIdentities: 0,
        newTunnels: 0,
        newSnippets: 0,
        newKnownHosts: 0,
        knownHosts: const [],
        keys: [key('open', encrypted: false), key('shut', encrypted: true)],
        warnings: const [],
        passwords: 0,
        passphrases: 0,
      );
      await pump(
        t,
        Core(),
        opener((c) => unawaited(showProgramPreview(c, preview))),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.textContaining('will not be encrypted'), findsOneWidget);
      expect(find.textContaining('readable only by you'), findsNothing);

      // Nor is it kept quiet when the system could not keep it private.
      final l = lookupAppLocalizations(const Locale('en'));
      const report = ProgramReport(
        hosts: 1,
        groups: 0,
        identities: 0,
        tunnels: 0,
        snippets: 0,
        knownHosts: 0,
        skipped: 0,
        savedKeys: ['~/.ssh/termius-open'],
        exposedKeys: ['~/.ssh/termius-open'],
        withoutKey: [],
        warnings: [],
      );
      expect(
        reportChecks(l, preview, report).single,
        startsWith('~/.ssh/termius-open'),
      );
    },
  );
}
