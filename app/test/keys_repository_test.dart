// What changes a key: each one asks the core for that and nothing else, and
// has the keys read again. The vault says nothing of a file of ~/.ssh, so
// whoever wrote the change would have to remember it.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/identities/identities.dart';
import 'package:vaelik/keys/keys.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'fakes.dart';
import 'key_fakes.dart' show sshKey;

class _Core extends FakeVaelik {
  _Core() {
    security = securityView(VaultPhase.unlocked);
  }

  final asked = <String>[];

  /// The vault is told of the next change, as with a key that it keeps.
  bool tells = false;

  /// What the next change ends with, made or not.
  VaultError? fails;

  /// What the changes answer.
  final made = SshKeyResult(key: sshKey('~/.ssh/new', 'new'));
  static const refused = SshKeyFailure(
    kind: SshKeyFailureKind.wrongPassphrase,
    message: 'x',
  );

  /// Goes up with each change, and the key is called after it.
  int version = 0;

  T _changed<T>(String what, T answer) {
    asked.add(what);
    version++;
    if (tells) tellChange();
    if (fails case final failure?) throw failure;
    return answer;
  }

  @override
  Future<List<SshKey>> keys() async {
    count('keys');
    return [sshKey('~/.ssh/k', '$version')];
  }

  @override
  Future<List<IdentityView>> identities() async {
    count('identities');
    return const [];
  }

  @override
  Future<SshKeyResult> generateKey({
    required String name,
    required SshKeyType kind,
    required String comment,
    String? passphrase,
  }) async => _changed('file $name ${kind.name} $comment $passphrase', made);

  @override
  Future<SshKeyResult> generateVaultKey({
    required String name,
    required SshKeyType kind,
    required String comment,
    String? passphrase,
  }) async => _changed('vault $name ${kind.name} $comment $passphrase', made);

  @override
  Future<SshKeyResult> generateEnclaveKey({
    required String name,
    required String comment,
  }) async => _changed('enclave $name $comment', made);

  @override
  Future<SshKeyResult> generateSecurityKey({
    required String name,
    required SecurityKeyType kind,
    required String comment,
    String? pin,
    required bool verify,
  }) async =>
      _changed('security key $name ${kind.name} $comment $pin $verify', made);

  @override
  Future<SshKeyResult> importKey({
    required String name,
    required String text,
  }) async => _changed('import $name $text', made);

  @override
  Future<SshKeyResult> importVaultKey({
    required String name,
    required String text,
    String? passphrase,
  }) async => _changed('import to vault $name $text $passphrase', made);

  @override
  Future<SshKeyResult> importVaultKeyFile({
    required String name,
    required String path,
    String? passphrase,
  }) async => _changed('import file $name $path $passphrase', made);

  @override
  Future<SshKeyResult> storeKeyFile({
    required String path,
    required bool removeSource,
    String? passphrase,
  }) async => _changed('store $path $removeSource $passphrase', made);

  @override
  Future<SshKeyResult> renameKey({
    required String path,
    required String name,
  }) async => _changed('rename $path $name', made);

  @override
  Future<SshKeyFailure?> changeKeyPassphrase({
    required String path,
    String? old,
    String? new_,
  }) async => _changed('passphrase $path $old $new_', refused);

  @override
  Future<SshKeyFailure?> deleteKey({required String path}) async =>
      _changed('delete $path', null);

  @override
  Future<bool> exportKey({
    required String path,
    required String to,
    required bool replace,
  }) async {
    asked.add('export $path $to $replace');
    return false;
  }

  @override
  Future<String?> publicKeyLine({required String path}) async => 'line $path';

  @override
  String keyFilePath({required String path}) => 'file $path';

  @override
  String keyComment() => 'ana@laptop';

  @override
  Future<KeyView> keyInfo({
    required String path,
    required List<String> certificateFiles,
  }) async {
    asked.add('info $path $certificateFiles');
    return KeyView(path: path, state: KeyStateKind.found);
  }
}

void main() {
  late _Core core;
  late ProviderContainer container;
  late KeysRepository keys;
  setUp(() {
    core = _Core();
    container = fakeContainer(core);
    keys = container.read(keysRepositoryProvider);
  });

  /// By what the core is asked.
  final changes = <String, Future<Object?> Function()>{
    'file n rsa c p': () => keys.generate(
      name: 'n',
      kind: SshKeyType.rsa,
      comment: 'c',
      passphrase: 'p',
    ),
    'vault n ed25519 c p': () => keys.generateInVault(
      name: 'n',
      kind: SshKeyType.ed25519,
      comment: 'c',
      passphrase: 'p',
    ),
    'enclave n c': () => keys.generateInEnclave(name: 'n', comment: 'c'),
    'security key n ecdsa c 1234 true': () => keys.generateOnSecurityKey(
      name: 'n',
      kind: SecurityKeyType.ecdsa,
      comment: 'c',
      pin: '1234',
      verify: true,
    ),
    'import n t': () => keys.import(name: 'n', text: 't'),
    'import to vault n t p': () =>
        keys.importToVault(name: 'n', text: 't', passphrase: 'p'),
    'import file n /f p': () =>
        keys.importFileToVault(name: 'n', path: '/f', passphrase: 'p'),
    'store k true p': () =>
        keys.store('k', removeSource: true, passphrase: 'p'),
    'rename k n': () => keys.rename('k', 'n'),
    'passphrase k before after': () =>
        keys.changePassphrase('k', old: 'before', next: 'after'),
    'delete k': () => keys.delete('k'),
  };

  /// As pages that stay open.
  Future<void> watch() async {
    container
      ..listen(keysProvider, (_, _) {})
      ..listen(identitiesProvider, (_, _) {});
    await container.read(keysProvider.future);
    await container.read(identitiesProvider.future);
    core.counts.clear();
  }

  /// What the page has now: the name of its key is how many changes it saw.
  Future<String> shown() async {
    await container.read(identitiesProvider.future);
    return (await container.read(keysProvider.future)).single.name;
  }

  for (final MapEntry(key: what, value: change) in changes.entries) {
    test('$what: done, and the files read', () async {
      await watch();
      final answer = await change();
      expect(
        answer,
        what.startsWith('delete')
            ? isNull
            : same(what.startsWith('passphrase') ? _Core.refused : core.made),
      );
      expect(core.asked, [what]);
      expect(await shown(), '1');
      expect(core.counts['keys'], 1);
      expect(core.counts['identities'], 1);
    });

    test('$what: what failed is said, and the files read too', () async {
      await watch();
      const failure = VaultError(kind: VaultErrorKind.locked, message: 'x');
      core.fails = failure;
      await expectLater(change(), throwsA(same(failure)));
      expect(await shown(), '1', reason: 'it may be made');
    });
  }

  test('one that the vault tells of too is read once', () async {
    await watch();
    core.tells = true;
    await keys.delete('k');
    expect(await shown(), '1');
    expect(core.counts['keys'], 1);
    expect(core.counts['identities'], 1);
  });

  test('what changes no key has none read again', () async {
    await watch();
    expect(await keys.export('k', to: '/to', replace: true), isFalse);
    expect((await keys.info('k', ['cert'])).path, 'k');
    expect(await keys.publicLine('k'), 'line k');
    expect(keys.filePath('k'), 'file k');
    expect(keys.comment(), 'ana@laptop');
    expect(core.asked, ['export k /to true', 'info k [cert]']);
    await shown();
    expect(core.counts['keys'], isNull);
  });

  test('asking for it does not read the keys', () {
    expect(core.counts['keys'], isNull);
  });
}
