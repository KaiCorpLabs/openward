import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/known_hosts/known_hosts_page.dart';
import 'package:vaelik/l10n/formats.dart';
import 'package:vaelik/src/rust/api/known_hosts.dart';

import 'phone.dart';

/// One key in the system's file, wherever that is.
class _Core extends PhoneCore {
  _Core(this.path);

  final String path;

  @override
  String knownHostsFile() => path;

  @override
  Future<List<KnownHostRow>> knownHostRows({required String query}) async =>
      const [
        KnownHostRow(
          source: KnownSourceKind.file,
          id: '',
          line: 1,
          text: '',
          hosts: '10.0.0.1',
          algorithm: 'ssh-ed25519',
          fingerprint: 'SHA256:abcdefgh',
          saved: [],
        ),
      ];
}

/// One key that Vaelik trusted, years ago.
class _Trusted extends _Core {
  _Trusted() : super('/srv/known_hosts');

  @override
  Future<List<KnownHostRow>> knownHostRows({required String query}) async => [
    KnownHostRow(
      source: KnownSourceKind.vaelik,
      id: 'k1',
      line: 0,
      addedMs: DateTime(2020, 10, 14).millisecondsSinceEpoch,
      text: '',
      hosts: '10.0.0.1',
      algorithm: 'ssh-ed25519',
      fingerprint: 'SHA256:abcdefgh',
      saved: const [],
    ),
  ];
}

void main() {
  setUpAll(initPhone);

  testWidgets('the day a key was trusted is as the region writes it', (
    tester,
  ) async {
    Device.debugMobile = false;
    final platform = tester.platformDispatcher
      ..localesTestValue = const [Locale('en', 'US')];
    debugFormatsPlatform = platform;
    addTearDown(() {
      debugFormatsPlatform = null;
      platform.clearLocalesTestValue();
    });
    await startPhone(
      tester,
      phoneContainer(_Trusted()),
      size: tablet,
      home: Builder(
        builder: (context) => Localizations.override(
          context: context,
          locale: const Locale('en'),
          child: const Scaffold(body: KnownHostsPage()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('trusted on Oct 14, 2020'), findsOneWidget);
    await endPhone(tester);
  });

  testWidgets('a long path of the file does not make the filter any taller', (
    tester,
  ) async {
    final filter = find.byWidgetPredicate((w) => w is SegmentedButton);
    Future<double> height(String path) async {
      Device.debugMobile = false;
      await startPhone(
        tester,
        phoneContainer(_Core(path)),
        size: tablet,
        home: const Scaffold(body: KnownHostsPage()),
      );
      await tester.pump();
      // Its name and how many keys it has; the whole path is a hover away.
      expect(
        find.descendant(of: filter, matching: find.text('known_hosts · 1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: filter, matching: find.byTooltip(path)),
        findsOneWidget,
      );
      final height = tester.getSize(filter).height;
      await endPhone(tester);
      return height;
    }

    final short = await height('/srv/known_hosts');
    expect(await height('/srv/${'carpeta/' * 10}.ssh/known_hosts'), short);
    // As Windows writes it.
    expect(await height(r'D:\ssh\known_hosts'), short);
  });
}
