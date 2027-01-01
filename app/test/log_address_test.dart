// Going again where a log says it went.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/errors.dart' show appMessenger;
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/logs/log_viewer.dart';
import 'package:vaelik/logs/logs.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/vault.dart' show ProtocolKind;
import 'package:vaelik/tabs/tabs.dart';

import 'address_fake.dart';
import 'fakes.dart';

LogEntry _log(
  String address, {
  String label = '',
  LogPlace place = LogPlace.address,
}) => LogEntry(
  id: address,
  place: place,
  hostId: place == LogPlace.host ? 'gone' : null,
  label: label,
  address: address,
  startedMs: 0,
  endedMs: 1000,
  end: LogEnd.closed,
  tmux: false,
  recorded: true,
  bytes: BigInt.one,
  commands: 0,
  saved: false,
  note: '',
);

void main() {
  setUpAll(initAddresses);

  (String, int?)? read(LogEntry e) {
    final t = logTarget(e);
    return t == null ? null : (t.address, t.port);
  }

  test('the address of a log is read as it is written', () {
    expect(read(_log('ops@web.example')), ('web.example', null));
    expect(read(_log('ops@web.example:2222')), ('web.example', 2222));
    expect(read(_log('ops@[2001:db8::1]')), ('2001:db8::1', null));
    expect(read(_log('ops@[2001:db8::1]:2222')), ('2001:db8::1', 2222));
    expect(read(_log('ops@[::1]:2222', label: 'web', place: LogPlace.host)), (
      '::1',
      2222,
    ));
    final gateway = logTarget(_log('admin:web@warpgate:2222'))!;
    expect((gateway.user, gateway.address), ('admin:web', 'warpgate'));
    const port = '/dev/by-path/pci-0000:00:14.0-usb-0';
    final serial = logTarget(_log('serial://$port', label: 'usb'))!;
    expect(serial.address, port);
    expect(serial.protocol, ProtocolKind.serial);
  });

  test('an older IPv6 address without brackets, only with its label', () {
    const label = '2001:db8::1';
    expect(read(_log('ops@2001:db8::1:2222', label: label)), (label, 2222));
    expect(read(_log('ops@2001:db8::1', label: label)), (label, null));
    final telnet = logTarget(_log('telnet://::1:2323', label: '::1'))!;
    expect((telnet.address, telnet.port), ('::1', 2323));
    expect(telnet.protocol, ProtocolKind.telnet);

    // A saved host's label is a name, whatever it looks like.
    for (final name in ['db', label]) {
      expect(
        logTarget(
          _log('ops@2001:db8::1:2222', label: name, place: LogPlace.host),
        ),
        isNull,
      );
    }
    expect(logTarget(_log('ops@2001:db8::1:2222')), isNull);
    expect(logTarget(_log('ops@2001:db8::12', label: label)), isNull);
  });

  test('a recent connection finds its log, with brackets or without', () {
    final bare = _log('root@[::1]', label: '::1');
    expect(latestLog([bare], 'address:root@[::1]'), same(bare));
    expect(latestLog([bare], 'address:[::1]'), same(bare));
    final port = _log('ops@[::1]:2222', label: '::1');
    expect(latestLog([port], 'address:ops@[::1]:2222'), same(port));

    const label = '2001:db8::1';
    final older = _log('ops@$label', label: label);
    expect(latestLog([older], 'address:ops@[$label]'), same(older));
    final olderPort = _log('ops@$label:2222', label: label);
    expect(
      latestLog([olderPort], 'address:ops@[$label]:2222'),
      same(olderPort),
    );
    expect(latestLog([olderPort], 'address:ops@[$label]'), isNull);

    final name = _log('root@web', label: 'web');
    expect(latestLog([name], 'address:web'), same(name));
    expect(latestLog([name], 'address:db'), isNull);
  });

  testWidgets('connecting again goes there, or says that the log does not '
      'tell where', (tester) async {
    final app = FakeVaelik();
    final container = fakeContainer(app);
    late WidgetRef ref;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          scaffoldMessengerKey: appMessenger,
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (_, r, _) {
              ref = r;
              return const Scaffold();
            },
          ),
        ),
      ),
    );
    final l = lookupAppLocalizations(const Locale('es'));

    connectAgain(ref, _log('ops@2001:db8::1:2222', label: '2001:db8::1'));
    await tester.pumpAndSettle();
    expect(app.calls, ['connect 2001:db8::1']);
    final target = container.read(tabsProvider).sessions.single.target!;
    expect((target.user, target.port), ('ops', 2222));
    expect(find.text(l.logAddressUnclear), findsNothing);

    connectAgain(
      ref,
      _log('ops@2001:db8::1:2222', label: 'db', place: LogPlace.host),
    );
    await tester.pumpAndSettle();
    expect(app.calls, hasLength(1));
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text(l.logAddressUnclear), findsOneWidget);
  });
}
