/// How many vehicles were in a car park at one moment in the past.
class OccupancyReading {
  const OccupancyReading({required this.time, required this.occupied});

  /// The time at the car park, in New South Wales, as the API gives it.
  final DateTime time;
  final int occupied;
}

/// One past day at a car park, summed by hour: for each hour from midnight, the
/// total of the vehicles counted in its readings and how many readings there
/// were. A day never changes once it is over, so this is kept on the device in
/// place of its (thousand or so) readings.
class DaySummary {
  DaySummary({required this.date, required List<int> sums, required List<int> counts})
      : assert(sums.length == 24 && counts.length == 24),
        sums = List.unmodifiable(sums),
        counts = List.unmodifiable(counts);

  /// The day, as a date with no time of day, in New South Wales.
  final DateTime date;
  final List<int> sums;
  final List<int> counts;

  /// The readings of [date], by the hour of each reading's time.
  factory DaySummary.fromReadings(DateTime date, Iterable<OccupancyReading> readings) {
    final sums = List.filled(24, 0);
    final counts = List.filled(24, 0);
    for (final reading in readings) {
      // Never below none, as BusyTimes.from takes it, and as a saved day is read back.
      sums[reading.time.hour] += reading.occupied < 0 ? 0 : reading.occupied;
      counts[reading.time.hour]++;
    }
    return DaySummary(date: DateTime(date.year, date.month, date.day), sums: sums, counts: counts);
  }

  /// Whether there were no readings at all.
  bool get isEmpty => counts.every((count) => count == 0);

  /// `2024-11-25`, how the day is named when it is saved.
  static String keyOf(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Map<String, Object> toJson() => {'date': keyOf(date), 'sums': sums, 'counts': counts};

  /// The day saved by [toJson], or null if [json] is not one.
  static DaySummary? tryFromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final date = DateTime.tryParse('${json['date']}');
    final sums = json['sums'];
    final counts = json['counts'];
    if (date == null || sums is! List || counts is! List) return null;
    if (sums.length != 24 || counts.length != 24) return null;
    if (sums.any((n) => n is! int || n < 0) || counts.any((n) => n is! int || n < 0)) return null;
    return DaySummary(
      date: DateTime(date.year, date.month, date.day),
      sums: [for (final n in sums) n as int],
      counts: [for (final n in counts) n as int],
    );
  }
}

/// How full a car park was, from past readings: the average share of spaces
/// taken (0 to 1) in each hour of each day of the week. An entry is null where
/// there were no readings.
class BusyTimes {
  const BusyTimes({required this.byWeekdayHour, this.complete = true});

  /// False if some days of history could not be read, so asking again may give
  /// more.
  final bool complete;

  /// 7 rows, from Monday, of 24 entries each, from midnight: how full it is at
  /// each hour of each day of the week.
  final List<List<double?>> byWeekdayHour;

  bool get hasData => byWeekdayHour.any((day) => day.any((v) => v != null));

  factory BusyTimes.from(
    Iterable<OccupancyReading> readings, {
    required int spots,
    bool complete = true,
  }) {
    final cells = _Averages(7 * 24);
    if (spots > 0) {
      for (final reading in readings) {
        final share = (reading.occupied / spots).clamp(0.0, 1.0);
        final day = reading.time.weekday - DateTime.monday;
        cells.add(day * 24 + reading.time.hour, share);
      }
    }
    final all = cells.averages;
    return BusyTimes(
      complete: complete,
      byWeekdayHour: [for (var d = 0; d < 7; d++) all.sublist(d * 24, d * 24 + 24)],
    );
  }

  /// As [BusyTimes.from], from whole days summed by hour. An hour's share is
  /// the average vehicles in it over [spots], so an hour in which some
  /// readings were over the spaces is not capped reading by reading.
  factory BusyTimes.fromDays(
    Iterable<DaySummary> days, {
    required int spots,
    bool complete = true,
  }) {
    final cells = _Averages(7 * 24);
    if (spots > 0) {
      for (final day in days) {
        for (var hour = 0; hour < 24; hour++) {
          final count = day.counts[hour];
          if (count == 0) continue;
          final share = (day.sums[hour] / count / spots).clamp(0.0, 1.0);
          cells.add((day.date.weekday - DateTime.monday) * 24 + hour, share);
        }
      }
    }
    final all = cells.averages;
    return BusyTimes(
      complete: complete,
      byWeekdayHour: [for (var d = 0; d < 7; d++) all.sublist(d * 24, d * 24 + 24)],
    );
  }

  /// The position of the highest value, or null if there are none.
  static int? busiest(List<double?> values) => _extreme(values, (a, b) => a > b);

  /// The position of the lowest value, or null if there are none.
  static int? quietest(List<double?> values) => _extreme(values, (a, b) => a < b);

  static int? _extreme(List<double?> values, bool Function(double, double) better) {
    int? best;
    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      if (value == null) continue;
      if (best == null || better(value, values[best]!)) best = i;
    }
    return best;
  }
}

class _Averages {
  _Averages(int length)
      : _sums = List.filled(length, 0),
        _counts = List.filled(length, 0);

  final List<double> _sums;
  final List<int> _counts;

  void add(int index, double value) {
    _sums[index] += value;
    _counts[index]++;
  }

  List<double?> get averages => [
        for (var i = 0; i < _sums.length; i++) _counts[i] == 0 ? null : _sums[i] / _counts[i],
      ];
}
