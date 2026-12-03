/// The time in New South Wales, as a wall-clock [DateTime] (its fields are what
/// a clock there shows), whatever zone the phone is set to. Daylight saving
/// runs from 2 am on the first Sunday in October to 3 am (daylight time) on the
/// first Sunday in April.
DateTime nswTime([DateTime? now]) {
  final standard = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 10));
  final year = standard.year;
  DateTime firstSunday(int month) {
    final first = DateTime.utc(year, month);
    return DateTime.utc(year, month, 1 + (DateTime.sunday - first.weekday) % 7, 2);
  }

  // Compared as standard time, in which both changes happen at 2 am.
  final saving = standard.isBefore(firstSunday(DateTime.april)) ||
      !standard.isBefore(firstSunday(DateTime.october));
  final t = saving ? standard.add(const Duration(hours: 1)) : standard;
  return DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second, t.millisecond);
}
