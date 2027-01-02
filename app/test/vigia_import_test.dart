import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/hosts/editors.dart' show EditorFrame;
import 'package:vaelik/import/programs.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/programs.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';

import 'vigia_fixtures.dart';

class _Files extends FileSelectorPlatform {
  String? path;
  bool available = true;
  List<XTypeGroup>? groups;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    groups = acceptedTypeGroups;
    if (!available) throw Exception('No picker in this environment');
    return path == null ? null : XFile(path!);
  }
}

class _Data extends Fake implements ProgramData {
  int releases = 0;
  @override
  void dispose() => releases++;
}

class _ImportCore extends VigiaCore {
  final data = _Data();
  final files = <String>[];

  @override
  Future<List<ImportPreview>> previewSshConfig({String? file}) async =>
      const [];

  @override
  Future<List<FoundProgram>> installedPrograms() async => const [
    FoundProgram(program: ProgramKind.tabby, path: '/tmp/demo/config.yaml'),
    FoundProgram(program: ProgramKind.termius, path: '/tmp/demo/Termius'),
  ];

  @override
  Future<ProgramRead> readProgram({
    required String path,
    required bool termiusConfirmed,
  }) async {
    expect(termiusConfirmed, isFalse);
    files.add(path);
    return ProgramRead(data: data);
  }

  @override
  Future<ProgramPreview> previewProgram({required ProgramData data}) async {
    expect(data, same(this.data));
    return ProgramPreview(
      program: ProgramKind.csv,
      items: [
        for (final name in ['Aurora', 'Atlas', 'Sin destino'])
          ProgramItem(
            id: name,
            label: name,
            isGroup: false,
            existing: name == 'Atlas',
            address: name == 'Sin destino'
                ? ''
                : 'ops@${name.toLowerCase()}.example.com',
            unsupported: name == 'Sin destino' ? noAddress : null,
            jumps: const [],
            tunnels: 0,
            tags: const [],
          ),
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
}

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });
  for (final (size, scale, lang) in [
    (const Size(1280, 800), 1.0, Language.es),
    (const Size(1024, 720), 1.5, Language.es),
    (const Size(760, 480), 2.0, Language.en),
  ]) {
    testWidgets(
      'file import, consent, cancellation and review at $size × $scale',
      (tester) async {
        final saved = FileSelectorPlatform.instance;
        final files = _Files();
        FileSelectorPlatform.instance = files;
        addTearDown(() => FileSelectorPlatform.instance = saved);
        final app = _ImportCore();
        final hosts = app.hostList.toList();
        final ref = await vigiaDesktop(
          tester,
          data: app,
          size: size,
          scale: scale,
          language: lang,
        );
        final launch = vigiaKey('start.import');
        await scrollVigiaStart(tester, launch);
        Future<void> press(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await press(launch);
        final pick = vigiaKey('vigia.import.file');
        final guide = vigiaKey('vigia.import.guide');
        final issue = vigiaKey('vigia.import.problem');
        final l = tester.element(pick).l10n;
        expect(find.text(l.vigiaImportFile), findsOneWidget);
        expect(find.text(l.readTermius), findsOneWidget);
        expect(find.text(l.vigiaImportBackups), findsOneWidget);
        if (scale == 1) await captureVigia(tester, 'importar-programas');
        await press(guide);
        final csv = find.text('CSV');
        expect(csv, findsOneWidget);
        await tester.ensureVisible(csv);
        await tester.pumpAndSettle();
        final csvLabel = tester.widget<Text>(csv);
        expect(csvLabel.maxLines, 1);
        final text = tester.renderObject<RenderBox>(csv);
        expect(text.size.height, lessThan(28 * scale));
        if (scale == 1.5) await captureVigia(tester, 'importar-formatos-150');
        await press(guide);
        await press(pick);
        expect(
          files.groups!.first.extensions,
          containsAll([
            'csv',
            'txt',
            'tsv',
            'reg',
            'xml',
            'ini',
            'yaml',
            'yml',
            'mxtsessions',
          ]),
        );
        expect(app.files, isEmpty);
        files.available = false;
        await press(pick);
        expect(tester.widget<Text>(issue).data, l.vigiaImportUnavailable);
        files.available = true;
        files.path = '/tmp/demo.VAELIK';
        await press(pick);
        expect(tester.widget<Text>(issue).data, l.vigiaImportBackups);
        expect(app.files, isEmpty);
        files.path = '/tmp/hosts.csv';
        await press(pick);
        expect(app.files, ['/tmp/hosts.csv']);
        expect(find.byType(EditorFrame), findsOneWidget);
        expect(
          tester.widget<EditorFrame>(find.byType(EditorFrame)).saveEnabled,
          isTrue,
        );
        if (scale == 1) {
          expect(find.text(l.previewNoAddress), findsOneWidget);
          expect(find.text(l.alreadyImported), findsOneWidget);
          await captureVigia(tester, 'importar-csv');
        }
        await press(find.text(l.cancel));
        expect(app.data.releases, 1);
        expect(app.hostList, hosts);
        expect(ref.read(tabsProvider).tabs, isEmpty);
        expect(tester.takeException(), isNull);
        await finishVigia(tester, ref);
      },
    );
  }
}
