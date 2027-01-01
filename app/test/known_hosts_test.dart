import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/known_hosts/known_hosts_page.dart';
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

void main() {
  setUpAll(initPhone);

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
