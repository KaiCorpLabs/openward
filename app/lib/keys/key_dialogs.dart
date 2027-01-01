// Making a key, bringing one in, and putting a public key on a server.

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart';
import '../core/errors.dart';
import '../core/match.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../hosts/host_actions.dart' show overSsh;
import '../l10n/l10n.dart';
import '../src/rust/api/keychain.dart';
import '../src/rust/api/security.dart';
import '../security/lock_routes.dart';
import '../security/state.dart';
import '../src/rust/api/vault.dart';
import '../tabs/connection_panels.dart';
import '../tabs/messages.dart';
import '../tabs/prompt_card.dart';
import '../ui/list_focus.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'keys.dart';

Widget _labelled(BuildContext context, String text, Widget field) {
  final c = context.ow.colors;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(text, style: TextStyle(color: c.textMuted)),
      const SizedBox(height: 6),
      field,
    ],
  );
}

/// "Nueva clave": the key made, or null.
Future<SshKey?> showNewKeyDialog(BuildContext context) async {
  try {
    await ProviderScope.containerOf(context).read(keysProvider.future);
    if (!context.mounted) return null;
    return await showDialog<SshKey>(
      context: context,
      builder: (_) => const _NewKey(),
    );
  } catch (error) {
    if (context.mounted) await showErrorDetails(context, error);
    return null;
  }
}

class _NewKey extends ConsumerStatefulWidget {
  const _NewKey();

  @override
  ConsumerState<_NewKey> createState() => _NewKeyState();
}

class _NewKeyState extends ConsumerState<_NewKey> {
  SshKeyType _type = SshKeyType.ed25519;

  /// Made on a security key: the file holds no secret.
  bool _onKey = false;
  bool _inVault = false;
  bool _enclave = false;

  /// With [_onKey]: its PIN at every use (`verify-required`).
  bool _verify = false;
  final _pin = TextEditingController();
  late final _name = TextEditingController(text: _freeName());
  late final _comment = TextEditingController(
    text: ref.read(vaelikProvider).keyComment(),
  );
  final _passphrase = TextEditingController();
  final _again = TextEditingController();
  bool _nameTouched = false;
  bool _busy = false;
  String? _error;

  /// The core's failure behind [_error], for «Detalles».
  SshKeyFailure? _cause;

  SshKeyFailure? get _details => switch (_cause) {
    final f?
        when f.kind == SshKeyFailureKind.io ||
            f.kind == SshKeyFailureKind.make =>
      f,
    _ => null,
  };

  @override
  void dispose() {
    _name.dispose();
    _comment.dispose();
    _passphrase.dispose();
    _again.dispose();
    _pin.dispose();
    super.dispose();
  }

  String _freeName() => freeKeyName(
    _type,
    (ref.read(keysProvider).value ?? const <SshKey>[]).map((k) => k.name),
    securityKey: _onKey,
    enclaveKey: _enclave,
  );

  /// On a security key: it waits for the touch.
  Future<void> _makeOnKey() async {
    final l = context.l10n;
    final name = _name.text.trim();
    // The key would refuse it: say so before anyone has to touch it.
    if (_verify && _pin.text.isEmpty) {
      setState(() {
        _error = l.securityKeyPinMissing;
        _cause = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _cause = null;
    });
    final r = await ref
        .read(vaelikProvider)
        .generateSecurityKey(
          name: name,
          kind: _type == SshKeyType.ecdsa
              ? SecurityKeyType.ecdsa
              : SecurityKeyType.ed25519,
          comment: _comment.text.trim(),
          pin: _pin.text.isEmpty ? null : _pin.text,
          verify: _verify,
        );
    if (!mounted) return;
    _pin.clear();
    if (r.failure != null) {
      setState(() {
        _busy = false;
        _error = keyFailureText(l, r.failure!, name);
        _cause = r.failure;
      });
      return;
    }
    ref.read(keysProvider.notifier).refresh();
    Navigator.pop(context, r.key);
  }

  Future<void> _makeEnclave() async {
    final l = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
      _cause = null;
    });
    try {
      final result = await ref
          .read(vaelikProvider)
          .generateEnclaveKey(
            name: _name.text.trim(),
            comment: _comment.text.trim(),
          );
      if (!mounted) return;
      if (result.failure case final failure?) {
        setState(() {
          _busy = false;
          _error = keyFailureText(l, failure, _name.text.trim());
          _cause = failure;
        });
        return;
      }
      ref.read(keysProvider.notifier).refresh();
      Navigator.pop(context, result.key);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = l.keyFailed;
      });
      await showErrorDetails(context, e);
    }
  }

  Future<void> _make() async {
    if (_enclave) return _makeEnclave();
    if (_onKey) return _makeOnKey();
    final l = context.l10n;
    final name = _name.text.trim();
    if (_passphrase.text != _again.text) {
      setState(() {
        _error = l.passphrasesDiffer;
        _cause = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _cause = null;
    });
    final app = ref.read(vaelikProvider);
    final make = _inVault ? app.generateVaultKey : app.generateKey;
    final r = await make(
      name: name,
      kind: _type,
      comment: _comment.text.trim(),
      passphrase: _passphrase.text.isEmpty ? null : _passphrase.text,
    );
    if (!mounted) return;
    _passphrase.clear();
    _again.clear();
    if (r.failure != null) {
      setState(() {
        _busy = false;
        _error = keyFailureText(l, r.failure!, name);
        _cause = r.failure;
      });
      return;
    }
    ref.read(keysProvider.notifier).refresh();
    Navigator.pop(context, r.key);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final mono = monoStyle(context, size: 13, color: c.text);
    final name = _name.text.trim().isEmpty ? 'id_ed25519' : _name.text.trim();
    return AlertDialog(
      // A small window scrolls it.
      scrollable: true,
      title: Text(l.newKey),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (ref.watch(securityProvider).phase == VaultPhase.unlocked &&
                !_onKey &&
                !_enclave)
              SwitchListTile(
                key: const ValueKey('newKey.inVault'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.vaultStoreKey),
                value: _inVault,
                onChanged: _busy ? null : (v) => setState(() => _inVault = v),
              ),

            if (Device.supportsSecureEnclaveFor(Theme.of(context).platform) &&
                ref.watch(securityProvider).phase == VaultPhase.unlocked)
              SwitchListTile(
                key: const ValueKey('newKey.enclave'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.enclaveCreate),
                value: _enclave,
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                        _enclave = value;
                        _error = null;
                        _cause = null;
                        if (value) {
                          _type = SshKeyType.ecdsa;
                          _onKey = false;
                          _inVault = false;
                        }
                        _passphrase.clear();
                        _again.clear();
                        _pin.clear();
                        if (!_nameTouched) _name.text = _freeName();
                      }),
              ),
            if (Device.securityKeys)
              SwitchListTile(
                key: const ValueKey('newKey.onKey'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.onSecurityKey),
                value: _onKey,
                onChanged: _busy
                    ? null
                    : (on) => setState(() {
                        _onKey = on;
                        _error = null;
                        _cause = null;
                        if (on) {
                          _inVault = false;
                          _enclave = false;
                        }
                        // No RSA on security keys.
                        if (on && _type == SshKeyType.rsa) {
                          _type = SshKeyType.ed25519;
                        }
                        if (!_nameTouched) _name.text = _freeName();
                      }),
              ),
            const SizedBox(height: 8),
            _labelled(
              context,
              l.keyType,
              SegmentedButton<SshKeyType>(
                key: const ValueKey('newKey.type'),
                showSelectedIcon: false,
                segments: [
                  for (final t in SshKeyType.values)
                    if (_enclave
                        ? t == SshKeyType.ecdsa
                        : (!_onKey || t != SshKeyType.rsa))
                      ButtonSegment(value: t, label: Text(keyTypeLabel(t))),
                ],
                selected: {_type},
                onSelectionChanged: _busy
                    ? null
                    : (s) => setState(() {
                        _type = s.first;
                        if (!_nameTouched) _name.text = _freeName();
                      }),
              ),
            ),
            const SizedBox(height: 6),
            Text(switch ((_type, _onKey)) {
              (SshKeyType.ed25519, true) => l.keyTypeSecurityEd25519,
              (SshKeyType.ecdsa, true) => l.keyTypeSecurityEcdsa,
              (SshKeyType.ed25519, false) => l.keyTypeEd25519,
              (SshKeyType.ecdsa, false) => l.keyTypeEcdsa,
              (SshKeyType.rsa, _) => l.keyTypeRsa,
            }, style: TextStyle(fontSize: OwText.small, color: c.textMuted)),
            const SizedBox(height: 16),
            _labelled(
              context,
              _enclave || _inVault ? l.enclaveName : l.fileName,
              TextField(
                key: const ValueKey('newKey.name'),
                controller: _name,
                enabled: !_busy,
                style: mono,
                onChanged: (_) => setState(() => _nameTouched = true),
                decoration: InputDecoration(
                  prefixText: _enclave || _inVault ? null : '~/.ssh/',
                ),
              ),
            ),
            const SizedBox(height: 16),
            _labelled(
              context,
              l.keyCommentLabel,
              TextField(
                key: const ValueKey('newKey.comment'),
                controller: _comment,
                enabled: !_busy,
                style: mono,
              ),
            ),
            const SizedBox(height: 16),
            if (_enclave)
              Text(
                _busy ? l.enclaveBusy : l.enclaveNote,
                key: const ValueKey('newKey.enclave.note'),
                style: TextStyle(
                  fontSize: OwText.small,
                  color: _busy ? c.accentText : c.textMuted,
                ),
              )
            else if (_onKey) ...[
              _labelled(
                context,
                _verify ? l.securityKeyPinTitle : l.securityKeyPinOptional,
                TextField(
                  key: const ValueKey('newKey.pin'),
                  controller: _pin,
                  enabled: !_busy,
                  obscureText: true,
                  onSubmitted: (_) => _make(),
                ),
              ),
              CheckboxListTile(
                key: const ValueKey('newKey.verify'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(l.verifyRequired),
                subtitle: _verify
                    ? Text(
                        l.verifyRequiredNote,
                        key: const ValueKey('newKey.verify.note'),
                        style: TextStyle(
                          fontSize: OwText.small,
                          color: c.textMuted,
                        ),
                      )
                    : null,
                value: _verify,
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                        _verify = v ?? false;
                        // What was wrong may have been this.
                        _error = null;
                        _cause = null;
                      }),
              ),
              Text(
                _busy ? l.touchKeyNow : l.onSecurityKeyNote,
                key: const ValueKey('newKey.touch'),
                style: TextStyle(
                  fontSize: OwText.small,
                  color: _busy ? c.accentText : c.textMuted,
                ),
              ),
            ] else
              Row(
                children: [
                  Expanded(
                    child: _labelled(
                      context,
                      l.passphraseOptional,
                      TextField(
                        key: const ValueKey('newKey.passphrase'),
                        controller: _passphrase,
                        enabled: !_busy,
                        obscureText: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _labelled(
                      context,
                      l.repeatPassphrase,
                      TextField(
                        key: const ValueKey('newKey.again'),
                        controller: _again,
                        enabled: !_busy,
                        obscureText: true,
                        onSubmitted: (_) => _make(),
                      ),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            Text(
              _enclave
                  ? l.enclaveStored
                  : _inVault
                  ? l.vaultStoredKey
                  : l.newKeyWhere('~/.ssh/$name', '~/.ssh/$name.pub'),
              style: TextStyle(fontSize: OwText.small, color: c.textMuted),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: c.danger)),
              if (_details case final e?)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DetailsButton(e),
                ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          key: const ValueKey('newKey.make'),
          onPressed: _busy || _name.text.trim().isEmpty ? null : _make,
          child: _busy
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Text(l.makingKey),
                  ],
                )
              : Text(l.makeKey),
        ),
      ],
    );
  }
}

/// "Importar clave": the key saved, or null.
Future<SshKey?> showImportKeyDialog(BuildContext context) => showDialog<SshKey>(
  context: context,
  // The key is there in plain sight, pasted.
  builder: (_) => const ClosesOnLock(child: _ImportKey()),
);

class _ImportKey extends ConsumerStatefulWidget {
  const _ImportKey();

  @override
  ConsumerState<_ImportKey> createState() => _ImportKeyState();
}

class _ImportKeyState extends ConsumerState<_ImportKey> {
  bool _inVault = false;

  /// The file chosen for the vault: the core reads it, not this dialog.
  XFile? _file;
  final _unlockPhrase = TextEditingController();

  final _name = TextEditingController();
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;

  /// The core's failure behind [_error], for «Detalles».
  SshKeyFailure? _cause;

  SshKeyFailure? get _details => switch (_cause) {
    final f?
        when f.kind == SshKeyFailureKind.io ||
            f.kind == SshKeyFailureKind.make =>
      f,
    _ => null,
  };

  @override
  void dispose() {
    _unlockPhrase.clear();
    _unlockPhrase.dispose();

    _name.dispose();
    // Dart cannot wipe strings; at least the field lets go of it now.
    _text.clear();
    _text.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final file = await openFile();
    if (file == null || !mounted) return;
    try {
      final text = _inVault ? '' : await readKeyFile(file.path);
      if (!mounted) return;
      if (text == null) {
        setState(() {
          _error = context.l10n.keyFileTooBig;
          _cause = null;
        });
        return;
      }
      final taken = (await ref.read(keysProvider.future))
          .map((k) => k.name)
          .toSet();
      if (!mounted) return;
      setState(() {
        _text.text = text;
        _file = _inVault ? file : null;
        if (_name.text.trim().isEmpty) {
          var name = file.name.replaceAll(RegExp(r'[^A-Za-z0-9._@-]'), '_');
          if (name.endsWith('.pem') || name.endsWith('.ppk')) {
            name = name.substring(0, name.length - 4);
          }
          var n = name;
          for (var i = 2; taken.contains(n); i++) {
            n = '${name}_$i';
          }
          _name.text = n;
        }
        _error = null;
        _cause = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = context.l10n.keyNotReadable;
        _cause = null;
      });
    }
  }

  Future<void> _import() async {
    final l = context.l10n;
    final name = _name.text.trim();
    setState(() {
      _busy = true;
      _error = null;
      _cause = null;
    });
    final app = ref.read(vaelikProvider);
    final phrase = _unlockPhrase.text.isEmpty ? null : _unlockPhrase.text;
    final r = _inVault
        ? _file != null
              ? await app.importVaultKeyFile(
                  name: name,
                  path: _file!.path,
                  passphrase: phrase,
                )
              : await app.importVaultKey(
                  name: name,
                  text: _text.text,
                  passphrase: phrase,
                )
        : await app.importKey(name: name, text: _text.text);
    if (mounted) _unlockPhrase.clear();
    if (!mounted) return;
    if (r.failure != null) {
      setState(() {
        _busy = false;
        _error = keyFailureText(l, r.failure!, name, stored: _inVault);
        _cause = r.failure;
      });
      return;
    }
    ref.read(keysProvider.notifier).refresh();
    Navigator.pop(context, r.key);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final mono = monoStyle(context, size: 12, color: c.text);
    final file = _file;
    final ready =
        _name.text.trim().isNotEmpty &&
        (file != null || _text.text.trim().isNotEmpty);
    return AlertDialog(
      scrollable: true,
      title: Text(l.importKey),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (ref.watch(securityProvider).phase == VaultPhase.unlocked)
              SwitchListTile(
                key: const ValueKey('importKey.inVault'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.vaultStoreKey),
                value: _inVault,
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                        _inVault = v;
                        _file = null;
                        _text.clear();
                      }),
              ),
            if (_inVault)
              TextField(
                controller: _unlockPhrase,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(labelText: l.vaultImportPassphrase),
              ),

            Text(
              _inVault ? l.importKeyVaultIntro : l.importKeyIntro,
              style: TextStyle(color: c.textMuted),
            ),
            const SizedBox(height: 16),
            _labelled(
              context,
              l.privateKey,
              file != null
                  ? Row(
                      children: [
                        Icon(Icons.key_outlined, size: 16, color: c.textMuted),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            file.name,
                            overflow: TextOverflow.ellipsis,
                            style: mono,
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('importKey.clearFile'),
                          onPressed: _busy
                              ? null
                              : () => setState(() => _file = null),
                          child: Text(l.remove),
                        ),
                      ],
                    )
                  : TextField(
                      key: const ValueKey('importKey.text'),
                      controller: _text,
                      enabled: !_busy,
                      minLines: 6,
                      maxLines: 10,
                      // A secret, though it is shown: no keyboard is to
                      // learn it, correct it or curl its dashes.
                      autocorrect: false,
                      enableSuggestions: false,
                      enableIMEPersonalizedLearning: false,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      style: mono.copyWith(height: 1.4),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: '-----BEGIN OPENSSH PRIVATE KEY-----',
                        hintStyle: monoStyle(
                          context,
                          size: 12,
                          color: c.textSubtle,
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _busy ? null : _choose,
                icon: const Icon(Icons.folder_open_outlined, size: 16),
                label: Text(l.chooseFile),
              ),
            ),
            const SizedBox(height: 8),
            _labelled(
              context,
              _inVault ? l.enclaveName : l.saveAs,
              TextField(
                key: const ValueKey('importKey.name'),
                controller: _name,
                enabled: !_busy,
                style: monoStyle(context, size: 13, color: c.text),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  prefixText: _inVault ? null : '~/.ssh/',
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: c.danger)),
              if (_details case final e?)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DetailsButton(e),
                ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          key: const ValueKey('importKey.save'),
          onPressed: _busy || !ready ? null : _import,
          child: Text(l.importAction),
        ),
      ],
    );
  }
}

/// "Subir a un servidor": picks a saved host (or an address) and puts the
/// key's public half in its `~/.ssh/authorized_keys`.
Future<void> showInstallKeyDialog(
  BuildContext context,
  SshKey key,
  String line,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _InstallKey(sshKey: key, line: line),
);

class _InstallKey extends ConsumerStatefulWidget {
  const _InstallKey({required this.sshKey, required this.line});

  final SshKey sshKey;
  final String line;

  @override
  ConsumerState<_InstallKey> createState() => _InstallKeyState();
}

class _InstallKeyState extends ConsumerState<_InstallKey> {
  final _query = TextEditingController();
  KeyInstall? _install;
  int _selected = 0;

  /// The chosen row, wherever it is.
  final _row = GlobalKey();

  /// Keeps it in view, once it is laid out.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_row.currentContext case final row?) revealRow(row);
  });

  @override
  void dispose() {
    _query.dispose();
    _install?.removeListener(_changed);
    _install?.cancel();
    _install?.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  List<HostView> _hosts(HostMatcher matcher) {
    // A key goes over SSH.
    final hosts = matcher.library.hosts.where(overSsh).toList();
    return matcher.isEmpty ? hosts : matcher.filter(hosts);
  }

  void _start({HostView? host, QuickTarget? target}) {
    final install = startKeyInstall(
      ref.read(vaelikProvider),
      widget.line,
      hostId: host?.id,
      target: target,
      label: host?.label ?? target!.address,
    );
    install.addListener(_changed);
    setState(() => _install = install);
  }

  void _again() {
    _install?.removeListener(_changed);
    _install?.dispose();
    setState(() => _install = null);
  }

  @override
  Widget build(BuildContext context) {
    final install = _install;
    final Widget body;
    if (install == null) {
      body = _pick(context);
    } else if (install.prompts.isNotEmpty) {
      final prompt = install.prompts.first;
      body = PromptCard(
        key: ObjectKey(prompt),
        controller: install,
        prompt: prompt,
      );
    } else {
      body = switch (install.step) {
        InstallStep.connecting => ConnectingCard(controller: install),
        InstallStep.installing => _working(context, install),
        InstallStep.done || InstallStep.failed => _result(context, install),
      };
    }
    return Padding(
      padding: MediaQuery.viewInsetsOf(context),
      child: Center(
        child: SingleChildScrollView(
          // The card's shadow.
          clipBehavior: Clip.none,
          child: Material(type: MaterialType.transparency, child: body),
        ),
      ),
    );
  }

  Widget _pick(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final matcher = HostMatcher(_query.text, ref.read(libraryProvider));
    final hosts = _hosts(matcher);
    // A key goes over SSH.
    final typed = switch (QuickTarget.parse(_query.text)) {
      final t? when t.protocol == ProtocolKind.ssh => t,
      _ => null,
    };
    // Before the hosts: 10.0.0.5 is not to end up on 10.0.0.50.
    final offered =
        typed != null && (hosts.isEmpty || typedFirst(typed, hosts, matcher))
        ? typed
        : null;
    final before = offered == null ? 0 : 1;
    final count = before + hosts.length;
    final selected = count == 0 ? -1 : _selected.clamp(0, count - 1);
    final nothing = switch (QuickTarget.problemOf(_query.text)) {
      TargetProblem.password => l.addressWithPassword,
      TargetProblem.port => l.portRange,
      _ => l.installKeyNoHosts,
    };
    void go() {
      if (count == 0) return;
      selected < before
          ? _start(target: offered)
          : _start(host: hosts[selected - before]);
    }

    void move(int by) {
      if (count == 0) return;
      setState(() => _selected = (selected + by) % count);
      _reveal();
    }

    return OverlayPanel(
      width: 480,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.pop(context),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => move(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => move(-1),
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l.installKeyTitle(widget.sshKey.name),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(l.installKeyIntro, style: TextStyle(color: c.textMuted)),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('installKey.query'),
              controller: _query,
              autofocus: true,
              onChanged: (_) {
                setState(() => _selected = 0);
                _reveal();
              },
              onSubmitted: (_) => go(),
              decoration: InputDecoration(
                isDense: OwSize.dense,
                hintText: l.installKeySearch,
                prefixIcon: Icon(Icons.search, size: 16, color: c.textSubtle),
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              // All the rows built: the arrows go round from one end to the
              // other.
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (offered != null)
                      // Its ink needs a Material above the panel's colour.
                      Material(
                        key: selected == 0 ? _row : null,
                        color: selected == 0 ? c.selected : Colors.transparent,
                        borderRadius: BorderRadius.circular(
                          context.ow.shape.radius,
                        ),
                        child: ListTile(
                          key: const ValueKey('installKey.typed'),
                          dense: true,
                          leading: const Icon(Icons.lan_outlined, size: 18),
                          title: Text(l.installKeyToAddress(offered.label)),
                          onTap: () => _start(target: offered),
                        ),
                      ),
                    for (final (i, h) in hosts.indexed)
                      Material(
                        key: i + before == selected ? _row : null,
                        color: i + before == selected
                            ? c.selected
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(
                          context.ow.shape.radius,
                        ),
                        child: InkWell(
                          key: ValueKey('installKey.host.${h.label}'),
                          borderRadius: BorderRadius.circular(
                            context.ow.shape.radius,
                          ),
                          onTap: () => _start(host: h),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: OwSpace.s5,
                              vertical: OwSpace.s3,
                            ),
                            child: Row(
                              children: [
                                Expanded(child: Text(h.label)),
                                Text(
                                  '${h.user.isEmpty ? '' : '${h.user}@'}'
                                  '${h.address}${h.port == 22 ? '' : ':${h.port}'}',
                                  style: monoStyle(
                                    context,
                                    size: 12,
                                    color: c.textSubtle,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (count == 0)
                      Padding(
                        padding: const EdgeInsets.all(OwSpace.s5),
                        child: Text(
                          nothing,
                          style: TextStyle(color: c.textMuted),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l.cancel),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _working(BuildContext context, KeyInstall install) {
    final l = context.l10n;
    return OverlayPanel(
      width: 420,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): install.cancel,
        },
        // Not on the button: an Enter meant for the passphrase would
        // press it.
        child: Focus(
          autofocus: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(l.installingKey(install.label))),
                ],
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  key: const ValueKey('installKey.cancel'),
                  onPressed: install.cancel,
                  child: Text(l.cancel),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _result(BuildContext context, KeyInstall install) {
    final l = context.l10n;
    final c = context.ow.colors;
    final ok = install.step == InstallStep.done;
    final failure = install.closed?.failure;
    final why = install.cancelledWriting
        ? l.installKeyCancelled
        : install.writeError != null
        ? l.installKeyWriteFailed(errorReason(l, install.writeError!))
        : failure != null
        ? failureText(l, failure)
        : install.errorCause != null
        ? l.statusError(errorReason(l, install.errorCause!))
        : install.cancelled
        ? l.cancelled
        : '';
    final details = install.writeError ?? failure ?? install.errorCause;
    return OverlayPanel(
      width: 460,
      child: Column(
        key: ValueKey(ok ? 'installKey.done' : 'installKey.failed'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                ok ? Icons.check_circle_outline : Icons.error_outline,
                size: 20,
                color: ok ? c.accentText : c.danger,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  ok
                      ? (install.added
                            ? l.installKeyAdded(install.label)
                            : l.installKeyWasThere(install.label))
                      : l.installKeyFailed(install.label),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            ok ? l.installKeyNext : why,
            style: TextStyle(color: c.textMuted),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (!ok && details != null) ...[
                DetailsButton(details),
                const Spacer(),
              ],
              if (!ok) ...[
                OutlinedButton(onPressed: _again, child: Text(l.tryAnother)),
                const SizedBox(width: 8),
              ],
              FilledButton(
                key: const ValueKey('installKey.close'),
                onPressed: () => Navigator.pop(context),
                child: Text(l.close),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
