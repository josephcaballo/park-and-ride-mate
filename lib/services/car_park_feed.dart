import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/busy_times.dart';
import '../models/car_park.dart';
import '../nsw_time.dart';
import 'car_park_api.dart';
import 'history_store.dart';

/// The car park data shared by the pages, so that they show the same readings.
/// Listeners are told when a refresh starts.
class CarParkFeed extends ChangeNotifier {
  /// [clock] is the time in New South Wales, which tests may set.
  CarParkFeed(this._api, {HistoryStore? history, DateTime Function()? clock})
      : _history = history ?? HistoryStore(),
        _clock = clock ?? nswTime;

  final DateTime Function() _clock;

  final CarParkApi _api;

  /// Past days of history, kept on the device.
  final HistoryStore _history;
  bool _forgotOldDays = false;

  /// How long after a day ends it is still taken as possibly incomplete, if the
  /// service is slow to report it. A day is saved only after this, so that a
  /// partial day is never kept for a week.
  static const _settleTime = Duration(hours: 2);

  Future<List<CarPark>>? _latest;
  List<CarPark>? _lastData;
  final _loading = ValueNotifier<bool>(false);

  /// Whether the most recent request is still waiting for its answer. Changes
  /// are told to its listeners, which [CarParkFeed]'s own are not: they hear
  /// only that a refresh has started.
  ValueListenable<bool> get loading => _loading;

  static const _busyTimesLife = Duration(minutes: 30);

  final _busyTimes = <String, ({DateTime fetched, BusyTimes times})>{};

  final _busyTimesRunning =
      <String, ({Future<BusyTimes> future, List<bool Function()?> wanted})>{};

  /// How busy [carPark] usually is, from the past 7 days. A recent answer is
  /// kept, and a failure is not. Each past day is kept on the device once it
  /// has been read, so only the days not kept yet are asked for: a first visit
  /// takes up to 7 requests, and one after that, a day later, takes one. An
  /// answer with days missing is not kept in memory, so that asking again can
  /// fill them in. A request already running for the car park is shared, not
  /// repeated. [isCancelled] stops the requests once nobody wants the answer.
  Future<BusyTimes> busyTimes(CarPark carPark, {bool Function()? isCancelled}) {
    final kept = _busyTimes[carPark.facilityId];
    if (kept != null && DateTime.now().difference(kept.fetched) < _busyTimesLife) {
      return Future.value(kept.times);
    }
    final running = _busyTimesRunning[carPark.facilityId];
    if (running != null) {
      running.wanted.add(isCancelled);
      return running.future;
    }
    final wanted = <bool Function()?>[isCancelled];
    final future = _fetchBusyTimes(
      carPark,
      () => wanted.every((cancelled) => cancelled?.call() ?? false),
    );
    _busyTimesRunning[carPark.facilityId] = (future: future, wanted: wanted);
    return future;
  }

  Future<BusyTimes> _fetchBusyTimes(CarPark carPark, bool Function() isCancelled) async {
    try {
      var complete = true;
      final now = _clock();
      final days = CarParkApi.pastDays(7, now);
      if (!_forgotOldDays) {
        // Once a run, beside the rest, as nothing waits for it. The store
        // does not throw, and a cleanup that fails is tried again next run.
        _forgotOldDays = true;
        unawaited(_history.forgetBefore(days.last));
      }
      final summaries = await _history.load(carPark.facilityId, days);
      final missing = [for (final day in days) if (!summaries.containsKey(day)) day];
      if (missing.isNotEmpty) {
        final Map<DateTime, List<OccupancyReading>> fetched;
        try {
          fetched = await _api.fetchHistoryDays(
            carPark.facilityId,
            missing,
            isCancelled: isCancelled,
            onIncomplete: () => complete = false,
          );
        } on CarParkApiException {
          // With some days kept, those are shown while the rest cannot be
          // read, and asking again tries the rest. With none, there is nothing.
          if (summaries.isEmpty || isCancelled()) rethrow;
          complete = false;
          return _timesOf(carPark, summaries.values, complete);
        }
        final saves = <Future<void>>[];
        for (final MapEntry(key: day, value: readings) in fetched.entries) {
          final summary = DaySummary.fromReadings(day, readings);
          if (summary.isEmpty) continue;
          summaries[day] = summary;
          // Shown now, but saved only once it has settled: a day just ended may
          // be reported in part, and a saved day is never asked for again.
          final settled = now.difference(DateTime(day.year, day.month, day.day + 1)) >= _settleTime;
          if (settled) saves.add(_history.save(carPark.facilityId, summary));
        }
        // Together, so that they take one write's time, not one after another.
        await Future.wait(saves);
      }
      if (summaries.isEmpty) {
        throw CarParkApiException('No history was returned for this car park.');
      }
      final times = _timesOf(carPark, summaries.values, complete);
      if (complete) {
        _busyTimes[carPark.facilityId] = (fetched: DateTime.now(), times: times);
      }
      return times;
    } finally {
      _busyTimesRunning.remove(carPark.facilityId);
    }
  }

  static BusyTimes _timesOf(CarPark carPark, Iterable<DaySummary> days, bool complete) =>
      BusyTimes.fromDays(days, spots: carPark.spots, complete: complete);

  /// The most recent request, making the first one if there has been none.
  Future<List<CarPark>> get latest => _latest ??= _request();

  /// The data from the last successful request that was not overtaken by a
  /// newer one, kept for the pages to show if a refresh fails.
  List<CarPark>? get lastData => _lastData;

  void refresh() {
    _latest = _request();
    notifyListeners();
  }

  Future<List<CarPark>> _request() {
    // A failure is shown by the pages, which may not be listening to it yet.
    final request = _api.fetchAll()..ignore();
    _loading.value = true;
    request.then(
      (carParks) {
        if (!identical(request, _latest)) return;
        // The data first, so that a listener to [loading] sees it.
        _lastData = carParks;
        _loading.value = false;
      },
      onError: (_) {
        if (identical(request, _latest)) _loading.value = false;
      },
    );
    return request;
  }
}
