// What is asked before the copies of remote files go.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/errors.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/sftp/remote_edit.dart';
import 'package:vaelik/sftp/unsaved_edits.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/widgets.dart';

class _Edit extends Fake implements RemoteEdit {
  @override
  String get name => 'notes.txt';
  @override
  bool get busy => false;
  @override
  bool get conflict => false;
  @override
  bool get unsaved => true;
  @override
  Object? get failure => null;
}

/// A tab with a file whose changes are not on the server.
class _Edits extends ChangeNotifier implements RemoteEdits {
  @override
  final List<RemoteEdit> unsaved = [_Edit()];
  @override
  Future<void> flush() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('keeping them elsewhere says that it is at it', (tester) async {
    final semantics = tester.ensureSemantics();
    final folder = Completer<String?>();
    final picker = pickFolder;
    addTearDown(() => pickFolder = picker);
    pickFolder = () => folder.future;
    final edits = _Edits();
    addTearDown(edits.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appNavigator,
        theme: materialTheme(OwThemes.grafito),
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(),
      ),
    );
    final l = lookupAppLocalizations(const Locale('es'));
    bool? settled;
    unawaited(settleEdits([edits]).then((v) => settled = v));
    await tester.pump();
    await tester.pumpAndSettle();
    final keep = find.text(l.unsavedEditsKeep);
    expect(
      tester.getSemantics(keep),
      isSemantics(
        label: l.unsavedEditsKeep,
        isButton: true,
        isEnabled: true,
        isLiveRegion: false,
      ),
    );

    await tester.tap(keep);
    // Its wheel turns: nothing settles.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(OwSpinner), findsOneWidget);
    expect(
      tester.getSemantics(keep),
      isSemantics(
        label: l.unsavedEditsKeep,
        isButton: true,
        isEnabled: false,
        isLiveRegion: true,
      ),
    );

    // No folder chosen: the question is still there.
    folder.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(OwSpinner), findsNothing);
    await tester.tap(find.text(l.cancel));
    await tester.pumpAndSettle();
    expect(settled, isFalse);
    semantics.dispose();
  });
}
