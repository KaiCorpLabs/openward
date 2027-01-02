// What is done to a key from its row: another name, another passphrase, a
// copy in the vault. And what is said when the vault locks in the middle.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/keys/keys_page.dart';
import 'package:vaelik/src/rust/api/keychain.dart';

import 'key_fakes.dart';

const _taken = SshKeyFailure(kind: SshKeyFailureKind.exists, message: 'x');

/// The page with [key] alone, and [action] of its menu open.
Future<Core> _open(
  WidgetTester t,
  String action, {
  SshKey? key,
  bool locks = false,
}) async {
  final k = key ?? sshKey('~/.ssh/id_demo', 'id_demo');
  final core = Core()..saved = [k];
  await pump(t, core, const KeysPage(), locks: locks);
  await t.tap(keyed('key.menu.${k.name}'));
  await t.pumpAndSettle();
  await t.tap(find.text(action));
  await t.pumpAndSettle();
  return core;
}

Future<void> _tap(WidgetTester t, String key) async {
  await t.tap(keyed(key));
  await t.pumpAndSettle();
}

/// Under the field of the name.
Finder _saidOfName(String text) => find.descendant(
  of: keyed('key.rename.name'),
  matching: find.textContaining(text),
);

/// Locks, opens it again, and only then lets what waits for [wait] end.
Future<void> _lockAndFinish(
  WidgetTester t,
  Core core,
  Completer<void> wait,
) async {
  await core.lockVault();
  await frames(t);
  await core.unlockVault(password: '');
  await frames(t);
  wait.complete();
  await frames(t);
}

void main() {
  group('rename', () {
    testWidgets('the core gets the key and its name, and the page has it', (
      t,
    ) async {
      final core = await _open(t, 'Rename…');
      await t.enterText(keyed('key.rename.name'), ' deploy ');
      await _tap(t, 'key.rename.save');
      expect(core.calls, ['rename ~/.ssh/id_demo deploy']);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('~/.ssh/deploy'), findsOneWidget);
      expect(find.text('~/.ssh/id_demo'), findsNothing);
    });

    testWidgets('with the name it had, there is nothing to ask', (t) async {
      final core = await _open(t, 'Rename…');
      await _tap(t, 'key.rename.save');
      expect(core.calls, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
    });

    for (final (path, said) in [
      ('~/.ssh/id_demo', 'a file named taken in ~/.ssh'),
      (storedPath, 'a stored key named taken'),
    ]) {
      testWidgets('a taken name is said, and another can be tried: $said', (
        t,
      ) async {
        final core = await _open(t, 'Rename…', key: sshKey(path, 'id_demo'))
          ..refuse = _taken;
        await t.enterText(keyed('key.rename.name'), 'taken');
        await _tap(t, 'key.rename.save');
        expect(_saidOfName(said), findsOneWidget);
        expect(enabled(t, 'key.rename.save'), isTrue);

        core.refuse = null;
        await t.enterText(keyed('key.rename.name'), 'free');
        await _tap(t, 'key.rename.save');
        expect(core.calls, ['rename $path taken', 'rename $path free']);
        expect(find.byType(AlertDialog), findsNothing);
        expect(keyed('key.free'), findsOneWidget);
      });
    }

    testWidgets('Enter does not ask twice while it waits', (t) async {
      final core = await _open(t, 'Rename…');
      final wait = core.renaming = Completer();
      await t.enterText(keyed('key.rename.name'), 'deploy');
      await t.tap(keyed('key.rename.save'));
      await t.pump();
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(core.calls, hasLength(1));
      wait.complete();
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    // The core renames it and refuses the answer. With the vault open again
    // by then, nothing else would read the keys.
    for (final late in [false, true]) {
      testWidgets(
        'the vault locks meanwhile and it ends ${late ? 'once open' : 'locked'}',
        (t) async {
          final core = await _open(t, 'Rename…', locks: true);
          final wait = core.renaming = Completer();
          await t.enterText(keyed('key.rename.name'), 'deploy');
          await t.tap(keyed('key.rename.save'));
          await t.pump();
          expect(enabled(t, 'key.rename.save'), isFalse);

          await core.lockVault();
          await frames(t);
          expect(keyed('vault.password'), findsOneWidget);
          expect(keyed('key.rename.name'), findsNothing);
          if (!late) {
            wait.complete();
            await frames(t);
          }
          await core.unlockVault(password: '');
          await frames(t);
          if (late) {
            expect(enabled(t, 'key.rename.save'), isFalse);
            wait.complete();
            await frames(t);
          }

          expect(_saidOfName(lockedMeanwhile), findsOneWidget);
          expect(enabled(t, 'key.rename.save'), isTrue);
          expect(find.text('~/.ssh/deploy'), findsOneWidget);
          await t.pumpWidget(const SizedBox());
        },
      );
    }

    testWidgets('given up while it waits, the page has the new name', (
      t,
    ) async {
      final core = await _open(t, 'Rename…');
      final wait = core.renaming = Completer();
      await t.enterText(keyed('key.rename.name'), 'deploy');
      await t.tap(keyed('key.rename.save'));
      await t.pump();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('~/.ssh/id_demo'), findsOneWidget);
      wait.complete();
      await t.pumpAndSettle();
      expect(find.text('~/.ssh/deploy'), findsOneWidget);
    });

    testWidgets('given up, the window says that it failed', (t) async {
      final core = await _open(t, 'Rename…')
        ..refuse = _taken;
      final wait = core.renaming = Completer();
      await t.enterText(keyed('key.rename.name'), 'taken');
      await t.tap(keyed('key.rename.save'));
      await t.pump();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      wait.complete();
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.textContaining('a file named taken'),
        ),
        findsOneWidget,
      );
    });
  });

  group('passphrase', () {
    const action = 'Change the passphrase…';

    Future<void> type(WidgetTester t, String phrase, String again) async {
      await t.enterText(keyed('key.passphrase.new'), phrase);
      await t.enterText(keyed('key.passphrase.again'), again);
    }

    testWidgets('two that differ change nothing', (t) async {
      final core = await _open(t, action);
      await type(t, 'one phrase', 'other phrase');
      await _tap(t, 'key.passphrase.save');
      expect(core.calls, isEmpty);
      expect(find.text('The two passphrases differ.'), findsOneWidget);
    });

    testWidgets('a key without one is not asked for it', (t) async {
      final core = await _open(t, action);
      expect(find.text('No passphrase'), findsOneWidget);
      expect(keyed('key.passphrase.old'), findsNothing);
      await type(t, 'new phrase', 'new phrase');
      await _tap(t, 'key.passphrase.save');
      expect(core.calls, ['passphrase ~/.ssh/id_demo old:null new:new phrase']);
      expect(find.text('No passphrase'), findsNothing);
      expect(
        find.text('The passphrase of id_demo has changed.'),
        findsOneWidget,
      );
    });

    testWidgets('a wrong one is said and can be typed again; empty takes it '
        'away', (t) async {
      final core = await _open(
        t,
        action,
        key: sshKey('~/.ssh/id_demo', 'id_demo', encrypted: true),
      );
      await t.enterText(keyed('key.passphrase.old'), 'wrong');
      await _tap(t, 'key.passphrase.save');
      expect(find.text('Wrong passphrase.'), findsOneWidget);
      expect(enabled(t, 'key.passphrase.save'), isTrue);

      await t.enterText(keyed('key.passphrase.old'), Core.phrase);
      await _tap(t, 'key.passphrase.save');
      expect(core.calls, [
        'passphrase ~/.ssh/id_demo old:wrong new:null',
        'passphrase ~/.ssh/id_demo old:${Core.phrase} new:null',
      ]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('No passphrase'), findsOneWidget);
    });

    testWidgets('given up while it waits, the page knows that it has one', (
      t,
    ) async {
      final core = await _open(t, action);
      final wait = core.changing = Completer();
      await type(t, 'new phrase', 'new phrase');
      await t.tap(keyed('key.passphrase.save'));
      await t.pump();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.text('No passphrase'), findsOneWidget);
      wait.complete();
      await t.pumpAndSettle();
      expect(find.text('No passphrase'), findsNothing);
    });
  });

  testWidgets('the vault locks while it changes the passphrase: it is said', (
    t,
  ) async {
    final core = await _open(t, 'Change the passphrase…', locks: true);
    final wait = core.changing = Completer();
    await t.enterText(keyed('key.passphrase.new'), 'new phrase');
    await t.enterText(keyed('key.passphrase.again'), 'new phrase');
    await t.tap(keyed('key.passphrase.save'));
    await t.pump();
    await _lockAndFinish(t, core, wait);
    expect(find.text(lockedMeanwhile), findsOneWidget);
    expect(find.text('No passphrase'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the vault locks while it deletes: it is said', (t) async {
    final core = await _open(t, 'Delete…', locks: true);
    final wait = core.deleting = Completer();
    await _tap(t, 'key.delete.confirm');
    await _lockAndFinish(t, core, wait);
    expect(find.text(lockedMeanwhile), findsOneWidget);
    expect(find.text('~/.ssh/id_demo'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  group('store in the vault', () {
    const action = 'Store in vault';

    testWidgets('cancelled, nothing is stored', (t) async {
      final core = await _open(t, action);
      await _tap(t, 'key.store.remove');
      // Last, for the field to have the keyboard as it closes.
      await t.enterText(keyed('key.store.passphrase'), 'a phrase');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(core.calls, isEmpty);
    });

    testWidgets('the file stays unless it is asked', (t) async {
      final core = await _open(t, action);
      await _tap(t, 'key.store.save');
      expect(core.calls, ['store ~/.ssh/id_demo remove:false passphrase:null']);
      // Both are listed, with one name: each row is its own.
      expect(t.takeException(), isNull);
      expect(find.text('~/.ssh/id_demo'), findsOneWidget);
      expect(find.text('Private key in vault'), findsOneWidget);
      expect(keyed('key.id_demo'), findsOneWidget);
      await _tap(t, 'key.menu.id_demo $storedPath');
      await t.tap(find.text('Delete…'));
      await t.pumpAndSettle();
      await _tap(t, 'key.delete.confirm');
      expect(core.calls.last, 'delete $storedPath');
      expect(find.text('~/.ssh/id_demo'), findsOneWidget);
      expect(find.text('Private key in vault'), findsNothing);
    });

    testWidgets('asked, the file goes and the page has the stored one', (
      t,
    ) async {
      final core = await _open(t, action);
      await _tap(t, 'key.store.remove');
      await t.enterText(keyed('key.store.passphrase'), 'a phrase');
      await _tap(t, 'key.store.save');
      expect(core.calls, [
        'store ~/.ssh/id_demo remove:true passphrase:a phrase',
      ]);
      expect(find.text('~/.ssh/id_demo'), findsNothing);
      expect(find.text('Private key in vault'), findsOneWidget);
    });

    testWidgets('the vault locks meanwhile: it is said', (t) async {
      final core = await _open(t, action, locks: true);
      final wait = core.storing = Completer();
      await _tap(t, 'key.store.remove');
      await _tap(t, 'key.store.save');
      await core.lockVault();
      await frames(t);
      await core.unlockVault(password: '');
      await frames(t);
      wait.complete();
      await frames(t);
      expect(find.text(lockedMeanwhile), findsOneWidget);
      expect(find.text('Private key in vault'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });
}
