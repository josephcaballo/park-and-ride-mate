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

/// A time from the car park service, as the wall-clock time at the car park: a
/// zone, if there is one, is dropped. Null if it cannot be read.
DateTime? parseCarParkTime(String text) => DateTime.tryParse(
      text.trim().replaceFirst(
        // After a time, so that the day in a date is not taken for a zone.
        RegExp(
          r'(?<=:\d\d(?:\.\d+)?)\s*(?:Z|[+-]\d\d(?::?\d\d)?)$',
          caseSensitive: false,
        ),
        '',
      ),
    );

/// The instants at which a clock in New South Wales shows [wall], earliest
/// first: two in the hour that is repeated when daylight saving ends, otherwise
/// one. A time skipped when it starts is read as standard time.
List<DateTime> nswInstants(DateTime wall) {
  final written = DateTime.utc(wall.year, wall.month, wall.day, wall.hour, wall.minute, wall.second);
  bool shows(DateTime instant) {
    final t = nswTime(instant);
    return t.day == wall.day && t.hour == wall.hour;
  }

  final standard = written.subtract(const Duration(hours: 10));
  final instants = [
    for (final instant in [written.subtract(const Duration(hours: 11)), standard])
      if (shows(instant)) instant,
  ];
  return instants.isEmpty ? [standard] : instants;
}
