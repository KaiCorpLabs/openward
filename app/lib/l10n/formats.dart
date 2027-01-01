// Dates, hours and numbers as the system's region writes them. The app's two
// languages carry no region, so «en» alone would read as American.

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:intl/intl.dart';

import 'app_localizations.dart';

/// What a test says of the system, as its binding's dispatcher is another
/// than the engine's.
@visibleForTesting
PlatformDispatcher? debugFormatsPlatform;

PlatformDispatcher get _platform =>
    debugFormatsPlatform ?? PlatformDispatcher.instance;

/// Where English puts the month first and there is no data for it. The United
/// States have their own.
const _monthFirst = {'AS', 'GU', 'MH', 'MP', 'PH', 'PR', 'UM', 'VI'};

/// The locale to write dates and numbers in: the app's language with the
/// region the system gives that language, `en_GB`, or the language alone when
/// it gives none or there is no data for it. English alone is American, so
/// it takes the region of whatever the system speaks, and the United
/// Kingdom's ways where that has none of its own (`en_ES`, `de_DE`).
String formatLocale(AppLocalizations l) {
  final language = l.localeName;
  for (final locale in _platform.locales) {
    final country = locale.countryCode;
    if (locale.languageCode != language || country == null) continue;
    if (_exists('${language}_$country')) return '${language}_$country';
  }
  if (language != 'en') return language;
  final country = _platform.locales
      .map((locale) => locale.countryCode)
      .nonNulls
      .where((country) => country.isNotEmpty)
      .firstOrNull;
  if (country == null || _monthFirst.contains(country)) return language;
  return _exists('en_$country') ? 'en_$country' : 'en_GB';
}

bool _exists(String name) =>
    NumberFormat.localeExists(name) && DateFormat.localeExists(name);

/// `18:40` or `6:40 PM`: with 24 hours where the system asks for them, else
/// as the region does.
DateFormat timeFormat(AppLocalizations l) {
  final locale = formatLocale(l);
  return _platform.alwaysUse24HourFormat
      ? DateFormat.Hm(locale)
      : DateFormat.jm(locale);
}

/// `12 oct` or `Oct 12`, with the year if `year`.
String shortDate(AppLocalizations l, DateTime t, {bool year = false}) {
  final locale = formatLocale(l);
  final format = year ? DateFormat.yMMMd(locale) : DateFormat.MMMd(locale);
  return format.format(t).replaceAll('.', '');
}

/// `miércoles, 28 de octubre` or `Wednesday, October 28`, with the year if
/// `year`.
String longDay(AppLocalizations l, DateTime t, {bool year = false}) {
  final locale = formatLocale(l);
  return (year ? DateFormat.yMMMMEEEEd(locale) : DateFormat.MMMMEEEEd(locale))
      .format(t);
}

/// `4,5` or `4.5`, always with `digits` decimals.
String formatDecimal(AppLocalizations l, double value, int digits) =>
    NumberFormat.decimalPatternDigits(
      locale: formatLocale(l),
      decimalDigits: digits,
    ).format(value);
