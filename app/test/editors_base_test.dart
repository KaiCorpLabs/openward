// The group and the snippet editors, over one that changes while they are
// open: what they save says what they were opened with, and the core puts
// both changes together from that.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/hosts/editors.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/snippets/snippet_editor.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';

import 'lock_fakes.dart';
import 'phone.dart';

class _Api extends PhoneApi {
  @override
  SnippetVariables crateApiSnippetsSnippetVariables({required String script}) =>
      const SnippetVariables(asked: [], builtins: []);
}

GroupDetail _group(String user) => GroupDetail(
  id: 'prod',
  rev: BigInt.from(4),
  spec: GroupSpec(
    name: 'Producción',
    settings: SettingsSpec(user: user),
  ),
);

SnippetView _snippet(String script) => SnippetView(
  id: 's1',
  rev: BigInt.from(4),
  spec: SnippetSpec(label: 'Espacio', script: script),
  variables: const SnippetVariables(asked: [], builtins: []),
  requiresReview: false,
);

class _Core extends LockCore {
  GroupDetail detail = _group('deploy');

  /// What the last save wrote, and what it said it had read.
  (String, BigInt, Object)? written;
  Object? read;

  @override
  GroupDetail group({required String id}) => detail;

  @override
  Future<BigInt> updateGroup({
    required String id,
    required BigInt rev,
    required GroupSpec spec,
    GroupSpec? base,
  }) async {
    written = (id, rev, spec.name);
    read = base;
    tellChange();
    return rev + BigInt.one;
  }

  @override
  Future<BigInt> updateSnippet({
    required String id,
    required BigInt rev,
    required SnippetSpec spec,
    SnippetSpec? base,
  }) async {
    written = (id, rev, spec.label);
    read = base;
    tellChange();
    return rev + BigInt.one;
  }
}

void main() {
  setUpAll(() => RustLib.initMock(api: _Api()));

  /// Opens an editor with `show`, in a window tall enough for all of it.
  Future<void> open(
    WidgetTester tester,
    _Core core,
    Future<bool> Function(BuildContext, WidgetRef) show,
  ) async {
    Device.debugMobile = false;
    late BuildContext root;
    late WidgetRef ref;
    await startPhone(
      tester,
      phoneContainer(core),
      size: const Size(1280, 4000),
      home: Scaffold(
        body: Consumer(
          builder: (context, r, _) {
            root = context;
            ref = r;
            return const SizedBox();
          },
        ),
      ),
    );
    unawaited(show(root, ref));
    await tester.pumpAndSettle();
  }

  Future<void> rename(WidgetTester tester, String key, String name) async {
    await tester.enterText(find.byKey(ValueKey(key)), name);
    await tester.tap(
      find.widgetWithText(FilledButton, AppLocalizationsEs().save),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a group is saved over the one its editor was opened with', (
    tester,
  ) async {
    final core = _Core();
    final opened = core.detail.spec;
    await open(tester, core, (c, ref) => showGroupEditor(c, ref, id: 'prod'));
    core
      ..detail = _group('ops')
      ..tellChange();
    await tester.pumpAndSettle();
    await rename(tester, 'group.name', 'Servidores');
    expect(core.written, ('prod', BigInt.from(4), 'Servidores'));
    expect(core.read, same(opened));
    await endPhone(tester);
  });

  testWidgets('a snippet is saved over the one its editor was opened with', (
    tester,
  ) async {
    final opened = _snippet('df -h');
    final core = _Core()..snippetList = [opened];
    await open(
      tester,
      core,
      (c, ref) => showSnippetEditor(c, ref, snippet: opened),
    );
    core
      ..snippetList = [_snippet('df -i')]
      ..tellChange();
    await tester.pumpAndSettle();
    await rename(tester, 'snippet.label', 'Disco');
    expect(core.written, ('s1', BigInt.from(4), 'Disco'));
    expect(core.read, same(opened.spec));
    await endPhone(tester);
  });
}
