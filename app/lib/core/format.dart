// Lengths and ages of time, in a few words.

import '../l10n/l10n.dart';

/// How long, in a few words: «menos de 1 min», «38 min», «2 h 14 min».
String durationText(AppLocalizations l, Duration d) {
  if (d.inMinutes < 1) return l.durationUnderMinute;
  if (d.inHours < 1) return l.durationMinutes(d.inMinutes);
  return l.durationHours(d.inHours, d.inMinutes % 60);
}

/// How long ago, in a few words: «ahora», «hace 5 min», «hace 3 h»,
/// «hace 2 d».
String agoText(AppLocalizations l, Duration d) {
  if (d.inMinutes < 1) return l.agoNow;
  if (d.inHours < 1) return l.agoMinutes(d.inMinutes);
  if (d.inDays < 1) return l.agoHours(d.inHours);
  return l.agoDays(d.inDays);
}
