import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/platform.dart';
import 'package:openward/core/settings.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/tabs/tabs.dart';

import 'fakes.dart';
import 'sftp_fakes.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: LocalSideApi()));

  // Its client ends as the app quits, by a signal: a tab that closes for it
  // would end the session, and what runs there with it.
  for (final onExit in OnExit.values) {
    testWidgets(
      'quitting leaves a persistent local session, with the tabs '
      'closing $onExit',
      skip: !Device.persistentLocal,
      (tester) async {
        final core = FakeOpenWard();
        final container = fakeContainer(core);
        container
            .read(settingsProvider.notifier)
            .update((s) => s.copyWith(persistentLocal: true, onExit: onExit));
        final tabs = container.read(tabsProvider.notifier)..openLocal();
        expect(core.calls.last, 'persistent local');
        core.lastEvents.add(event(SessionEventKind.started));
        await tester.pump();

        await tabs.finishTerminalClosures();
        expect(core.sessions.last.detached, isTrue);
        core.lastEvents.add(
          event(
            SessionEventKind.closed,
            closed: const ClosedView(signal: 'HUP'),
          ),
        );
        await tester.pump();
        tester.binding.scheduleFrame();
        await tester.pump();
        await tester.pump();
        expect(core.sessions.last.endedLocal, isFalse);
      },
    );
  }
}
