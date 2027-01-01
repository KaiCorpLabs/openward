// Dates, hours and numbers as the system's region writes them, whatever the
// language of the app.

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/l10n/formats.dart';
import 'package:vaelik/logs/logs.dart';
import 'package:vaelik/sftp/format.dart';
import 'package:vaelik/src/rust/api/logs.dart';

LogEntry _log(DateTime start, {DateTime? end}) => LogEntry(
  id: 'a',
  place: LogPlace.host,
  label: 'web-1',
  address: 'web-1.example.com',
  startedMs: start.millisecondsSinceEpoch,
  endedMs: end?.millisecondsSinceEpoch,
  end: end == null ? LogEnd.open : LogEnd.closed,
  tmux: false,
  recorded: true,
  bytes: BigInt.zero,
  commands: 0,
  saved: false,
  note: '',
);

void main() {
  final es = lookupAppLocalizations(const Locale('es'));
  final en = lookupAppLocalizations(const Locale('en'));

  // The data that the app itself has, which is less than intl's.
  setUpAll(() => GlobalMaterialLocalizations.delegate.load(const Locale('en')));

  /// What the system says of itself.
  void system(
    WidgetTester tester,
    List<Locale> locales, {
    bool hours24 = false,
  }) {
    final platform = tester.platformDispatcher
      ..localesTestValue = locales
      ..alwaysUse24HourFormatTestValue = hours24;
    debugFormatsPlatform = platform;
    addTearDown(() {
      debugFormatsPlatform = null;
      platform
        ..clearLocalesTestValue()
        ..clearAlwaysUse24HourTestValue();
    });
  }

  const us = Locale('en', 'US');
  const gb = Locale('en', 'GB');
  const spain = Locale('es', 'ES');
  const mexico = Locale('es', 'MX');

  testWidgets('the region is that of the language of the app', (tester) async {
    for (final (locales, l, expected) in [
      ([us], en, 'en_US'),
      ([gb, us], en, 'en_GB'),
      ([spain, gb], en, 'en_GB'),
      ([mexico], es, 'es_MX'),
      // No data of its own: the language's.
      ([spain], es, 'es'),
      ([us], es, 'es'),
      // English where it is not spoken: the day first, as they have it.
      ([const Locale('en', 'ES')], en, 'en_GB'),
      ([spain], en, 'en_GB'),
      ([const Locale('de', 'DE')], en, 'en_GB'),
      ([const Locale('en'), spain], en, 'en_GB'),
      ([const Locale('es', 'US')], en, 'en_US'),
      // The month first there too.
      ([const Locale('en', 'PH')], en, 'en'),
      ([const Locale('en')], en, 'en'),
      (<Locale>[], en, 'en'),
    ]) {
      system(tester, locales);
      expect(formatLocale(l), expected, reason: '$locales');
    }
  });

  testWidgets('the date of a file is as the region writes it', (tester) async {
    final now = DateTime(2026, 10, 15, 12);
    String date(AppLocalizations l, DateTime t) =>
        formatDate(l, t.millisecondsSinceEpoch ~/ 1000, now: now);
    final yesterday = DateTime(2026, 10, 14, 18, 40);
    final month = DateTime(2026, 10, 2);

    system(tester, [us]);
    // The space before PM is a narrow one that does not break.
    expect(date(en, yesterday), matches(RegExp(r'^yesterday 6:40\sPM$')));
    expect(date(en, month), 'Oct 2');
    expect(date(en, DateTime(2024, 10, 2)), 'Oct 2, 2024');
    system(tester, [us], hours24: true);
    expect(date(en, yesterday), 'yesterday 18:40');
    system(tester, [gb]);
    expect(date(en, yesterday), 'yesterday 18:40');
    expect(date(en, month), '2 Oct');
    system(tester, [const Locale('en', 'ES')]);
    expect(date(en, yesterday), 'yesterday 18:40');
    expect(date(en, month), '2 Oct');
    system(tester, [spain]);
    expect(date(es, yesterday), 'ayer 18:40');
    expect(date(es, month), '2 oct');
  });

  testWidgets('the days of the logs are in the order of the region', (
    tester,
  ) async {
    final now = DateTime(2026, 10, 28, 12);
    String title(AppLocalizations l, DateTime day) =>
        dayTitle(l, day, now: now);

    system(tester, [spain]);
    expect(title(es, DateTime(2026, 10, 28)), 'Hoy · miércoles, 28 de octubre');
    expect(title(es, DateTime(2026, 10, 27)), 'Ayer · martes, 27 de octubre');
    expect(title(es, DateTime(2026, 10, 26)), 'lunes, 26 de octubre');
    expect(title(es, DateTime(2025, 10, 28)), 'martes, 28 de octubre de 2025');
    system(tester, [us]);
    expect(title(en, DateTime(2026, 10, 28)), 'Today · Wednesday, October 28');
  });

  testWidgets('when a log began goes on from a sentence', (tester) async {
    final now = DateTime(2026, 10, 28, 12);
    String when(AppLocalizations l, DateTime at) =>
        whenText(l, _log(at), now: now);

    system(tester, [spain]);
    expect(when(es, DateTime(2026, 10, 28, 10, 5)), 'hoy 10:05');
    expect(when(es, DateTime(2026, 10, 27, 18, 10)), 'ayer 18:10');
    expect(when(es, DateTime(2026, 10, 26, 11, 5)), '26 oct, 11:05');
    system(tester, [us]);
    expect(
      when(en, DateTime(2026, 10, 26, 11, 5)),
      matches(RegExp(r'^Oct 26, 11:05\sAM$')),
    );
    expect(
      timeRange(
        en,
        _log(DateTime(2026, 10, 28, 10, 5), end: DateTime(2026, 10, 28, 13, 2)),
      ),
      matches(RegExp(r'^10:05\sAM – 1:02\sPM$')),
    );
  });

  testWidgets('decimals are the region\'s', (tester) async {
    final bytes = (2.1 * 1024 * 1024).round();
    system(tester, [spain]);
    expect(formatSize(es, bytes), '2,1 MB');
    system(tester, [mexico]);
    expect(formatSize(es, bytes), '2.1 MB');
  });
}
