/// How many vehicles were in a car park at one moment in the past.
class OccupancyReading {
  const OccupancyReading({required this.time, required this.occupied});

  /// The time at the car park, in New South Wales, as the API gives it.
  final DateTime time;
  final int occupied;
}

/// How full a car park usually is, from past readings: the average share of
/// spaces taken (0 to 1) in each hour of the day and on each day of the week.
/// An entry is null where there were no readings.
class BusyTimes {
  const BusyTimes({
    required this.byHour,
    required this.byWeekday,
    this.byWeekdayHour = const [],
  });

  /// 24 entries, from midnight.
  final List<double?> byHour;

  /// 7 entries, from Monday.
  final List<double?> byWeekday;

  /// 7 rows, from Monday, of 24 entries each, from midnight: how full it is at
  /// each hour of each day of the week.
  final List<List<double?>> byWeekdayHour;

  bool get hasData => byHour.any((v) => v != null);

  factory BusyTimes.from(Iterable<OccupancyReading> readings, {required int spots}) {
    final hours = _Averages(24);
    final days = _Averages(7);
    final cells = _Averages(7 * 24);
    if (spots > 0) {
      for (final reading in readings) {
        final share = (reading.occupied / spots).clamp(0.0, 1.0);
        hours.add(reading.time.hour, share);
        final day = reading.time.weekday - DateTime.monday;
        days.add(day, share);
        cells.add(day * 24 + reading.time.hour, share);
      }
    }
    final all = cells.averages;
    return BusyTimes(
      byHour: hours.averages,
      byWeekday: days.averages,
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
