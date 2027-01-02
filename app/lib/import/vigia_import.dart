part of 'import_dialog.dart';

/// A single file entry point. The importer's reader, including its existing
/// consent check for Termius, recognizes what was supplied. Never select a
/// reader from an extension and never import on drop alone.
class _ExportedFile extends StatefulWidget {
  const _ExportedFile();

  @override
  State<_ExportedFile> createState() => _ExportedFileState();
}

class _ExportedFileState extends State<_ExportedFile> {
  bool _choosing = false;
  bool _guide = false;
  bool _over = false;
  _PickIssue? _issue;

  void _review(List<XFile> files) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    if (files.length != 1) {
      setState(() => _issue = _PickIssue.many);
    } else if (files.single.path.toLowerCase().endsWith('.vaelik')) {
      setState(() => _issue = _PickIssue.backup);
    } else {
      Navigator.pop(context, ProgramSource(files.single.path));
    }
  }

  Future<void> _choose() async {
    if (_choosing) return;
    setState(() {
      _choosing = true;
      _issue = null;
    });
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(
            label: context.l10n.fromExportedFile,
            extensions: const [
              'csv',
              'tsv',
              'txt',
              'reg',
              'mxtsessions',
              'ini',
              'xml',
              'yaml',
              'yml',
            ],
          ),
          const XTypeGroup(label: '*'),
        ],
      );
      if (file != null && mounted) _review([file]);
    } on Exception {
      if (mounted) setState(() => _issue = _PickIssue.system);
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final sub = TextStyle(
      color: c.textMuted,
      fontSize: OwText.body,
      height: 1.4,
    );
    final error = switch (_issue) {
      null => null,
      _PickIssue.backup => l.vigiaImportBackups,
      _PickIssue.many => l.vigiaImportOne,
      _PickIssue.system => l.vigiaImportUnavailable,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropTarget(
          onDragEntered: (_) => setState(() => _over = true),
          onDragExited: (_) => setState(() => _over = false),
          onDragDone: (drop) {
            setState(() => _over = false);
            if (!_choosing) _review(drop.files);
          },
          child: Container(
            padding: const EdgeInsets.all(OwSpace.s8),
            decoration: BoxDecoration(
              color: _over ? c.accentSoft : c.sunken,
              borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
              border: Border.all(color: _over ? c.accent : c.control),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, box) {
                    final action = VigiaButton(
                      l.vigiaImportFile,
                      key: const ValueKey('vigia.import.file'),
                      tone: VigiaTone.primary,
                      icon: Glyph.folderOpen,
                      onPressed: _choosing ? null : _choose,
                      wrap: true,
                    );
                    final formats = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l.fromExportedFile,
                          style: const TextStyle(
                            fontWeight: OwWeight.strong,
                            fontSize: OwText.lead,
                          ),
                        ),
                        const SizedBox(height: OwSpace.s2),
                        Text(l.vigiaImportFormats, style: sub),
                      ],
                    );
                    if (box.maxWidth <
                        MediaQuery.textScalerOf(context).scale(492)) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          formats,
                          const SizedBox(height: OwSpace.s6),
                          action,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: formats),
                        const SizedBox(width: OwSpace.s4),
                        action,
                      ],
                    );
                  },
                ),
                const SizedBox(height: OwSpace.s6),
                Text(l.vigiaImportDrop, style: sub),
                if (error != null) ...[
                  const SizedBox(height: OwSpace.s5),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error,
                      key: const ValueKey('vigia.import.problem'),
                      style: sub.copyWith(color: c.warn),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: OwSpace.s2),
        Align(
          alignment: Alignment.centerLeft,
          child: VigiaButton(
            l.vigiaImportGuide,
            key: const ValueKey('vigia.import.guide'),
            icon: _guide ? Glyph.chevronUp : Glyph.chevronDown,
            tone: VigiaTone.link,
            wrap: true,
            onPressed: () => setState(() => _guide = !_guide),
          ),
        ),
        if (_guide)
          for (final (tile, program, details) in [
            ('CSV', l.csvSpreadsheet, l.howCsv),
            ('P', 'PuTTY · KiTTY', l.howPutty),
            ('M', 'MobaXterm', l.howMobaXterm),
            ('S', 'SecureCRT', l.howSecureCrt),
            ('Ta', 'Tabby', l.howTabby),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: OwSpace.s5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ProgramTile(tile),
                  const SizedBox(width: OwSpace.s7),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          program,
                          style: const TextStyle(fontWeight: OwWeight.strong),
                        ),
                        const SizedBox(height: OwSpace.s2),
                        Text(details, style: sub),
                      ],
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

enum _PickIssue { backup, many, system }
