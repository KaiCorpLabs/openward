import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/ui/widgets.dart' show Pill;
import 'package:vaelik/welcome/whats_new.dart';

import 'phone.dart';

final _l = lookupAppLocalizations(const Locale('es'));

/// The news on a desktop, for who last saw those of `seen`.
Future<ProviderContainer> _open(WidgetTester tester, String seen) async {
  Device.debugMobile = false;
  final container = phoneContainer(PhoneCore());
  container
      .read(settingsProvider.notifier)
      .update((s) => s.copyWith(seenNews: seen));
  await startPhone(
    tester,
    container,
    size: tablet,
    home: Scaffold(
      body: Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => showWhatsNew(context, ref),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await _press(tester, find.text('open'));
  expect(find.text(_l.whatsNew), findsOneWidget);
  return container;
}

Future<void> _press(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

final _all = find.byKey(const ValueKey('news.all'));

/// The titles on screen, and how many are marked as new.
(Set<String>, int) _shown(WidgetTester tester) => (
  {
    for (final item in newsItems(_l))
      if (find.text(item.title).evaluate().isNotEmpty) item.title,
  },
  find.byType(Pill).evaluate().length,
);

/// The titles that this device has of some `editions`.
Set<String> _of(Set<String> editions) => {
  for (final item in newsItems(_l))
    if (item.here && editions.contains(item.edition)) item.title,
};

void main() {
  setUpAll(initPhone);

  testWidgets(
    'who skipped some releases sees as new what came in all of them',
    (tester) async {
      final container = await _open(tester, '0.4.0-beta.8');
      final (titles, marked) = _shown(tester);
      expect(
        titles,
        _of(newsEditions.skip(newsEditions.indexOf('0.4.0-beta.9')).toSet()),
      );
      expect(titles, contains(_l.newsNoWaitTitle));
      expect(titles, contains(_l.newsTunnelRoomTitle));
      expect(titles, contains(_l.newsNameTitle));
      expect(titles, isNot(contains(_l.newsReturnTitle)));
      expect(marked, titles.length);
      expect(container.read(settingsProvider).seenNews, newsVersion);

      // The rest, when asked for, and not as new.
      await tester.ensureVisible(_all);
      await tester.pump();
      await _press(tester, _all);
      expect(_all, findsNothing);
      final (every, stillMarked) = _shown(tester);
      expect(every, _of(newsEditions.toSet()));
      expect(stillMarked, marked);
      await endPhone(tester);
    },
  );

  testWidgets('opened again, it shows the last edition, none of it as new', (
    tester,
  ) async {
    await _open(tester, newsVersion);
    final (titles, marked) = _shown(tester);
    expect(titles, _of({newsVersion}));
    expect(titles, isNotEmpty);
    expect(marked, 0);
    expect(_all, findsOneWidget);
    // Over two entries that are not about it, nor seen only once.
    expect(find.textContaining('cliente anterior'), findsNothing);
    expect(find.textContaining('una vez'), findsNothing);
    await _press(tester, find.byKey(const ValueKey('news.start')));
    expect(find.text(_l.whatsNew), findsNothing);
    await endPhone(tester);
  });

  testWidgets('who never saw any sees them all', (tester) async {
    await _open(tester, '');
    final (titles, marked) = _shown(tester);
    expect(titles, _of(newsEditions.toSet()));
    expect(marked, titles.length);
    expect(_all, findsNothing);
    await endPhone(tester);
  });

  testWidgets('after an edition it does not know, only the last is new', (
    tester,
  ) async {
    await _open(tester, '9.0.0');
    final (titles, marked) = _shown(tester);
    expect(titles, _of({newsVersion}));
    expect(marked, titles.length);
    await endPhone(tester);
  });

  test('every entry is of a known edition, the newest first', () {
    expect(newsEditions.last, newsVersion);
    expect(newsEditions.toSet(), hasLength(newsEditions.length));
    final order = [
      for (final item in newsItems(_l)) newsEditions.indexOf(item.edition),
    ];
    expect(order, isNot(contains(-1)));
    expect(order, [...order]..sort((a, b) => b.compareTo(a)));
  });
}
