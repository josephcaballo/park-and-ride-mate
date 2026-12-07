import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/busy_times.dart';

/// Past days of history for each car park, saved on the device. A day never
/// changes once it is over, so it is asked for once and then kept, which makes
/// the busy times load at once and saves the service a request a day per car
/// park. Only days summed by hour are kept ([DaySummary]), a few hundred bytes
/// each.
///
/// Nothing here throws: a day that cannot be read is simply not found, and one
/// that cannot be saved is asked for again next time.
class HistoryStore {
  static const _prefix = 'history.';

  /// A saved day's key: `history.<facility>.<yyyy-MM-dd>`.
  static final _dayKey = RegExp(r'^history\..+\.(\d{4}-\d{2}-\d{2})$');

  late final _preferences = SharedPreferencesAsync();

  static String _key(String facilityId, DateTime day) =>
      '$_prefix$facilityId.${DaySummary.keyOf(day)}';

  /// Those of [days] that are saved for the car park, by day.
  Future<Map<DateTime, DaySummary>> load(String facilityId, Iterable<DateTime> days) async {
    final found = <DateTime, DaySummary>{};
    for (final day in days) {
      try {
        final raw = await _preferences.getString(_key(facilityId, day));
        if (raw == null) continue;
        final saved = DaySummary.tryFromJson(jsonDecode(raw));
        // Checked against the day asked for, in case a key and its content
        // part ways.
        if (saved != null && saved.date == day && !saved.isEmpty) found[day] = saved;
      } catch (_) {
        // Not found, as if it had not been saved.
      }
    }
    return found;
  }

  /// Saves [day] for the car park, unless there was nothing in it, so that a
  /// day the service had no readings for is asked for again.
  Future<void> save(String facilityId, DaySummary day) async {
    if (day.isEmpty) return;
    try {
      await _preferences.setString(_key(facilityId, day.date), jsonEncode(day.toJson()));
    } catch (_) {
      // Asked for again next time.
    }
  }

  /// Deletes the days before [oldest], for every car park.
  Future<void> forgetBefore(DateTime oldest) async {
    try {
      final limit = DaySummary.keyOf(oldest);
      final keys = await _preferences.getKeys();
      for (final key in keys) {
        // Only a saved day: anything else under the prefix is left alone.
        final day = _dayKey.firstMatch(key)?.group(1);
        if (day != null && day.compareTo(limit) < 0) await _preferences.remove(key);
      }
    } catch (_) {
      // Left for next time.
    }
  }
}
