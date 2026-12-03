import 'package:flutter/foundation.dart';

import '../models/busy_times.dart';
import '../models/car_park.dart';
import 'car_park_api.dart';

/// The car park data shared by the pages, so that they show the same readings.
/// Listeners are told when a refresh starts.
class CarParkFeed extends ChangeNotifier {
  CarParkFeed(this._api);

  final CarParkApi _api;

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

  /// How busy [carPark] usually is. A recent answer is kept, as it takes
  /// several requests, and a failure is not kept. An answer with days missing
  /// is not kept either, so that asking again can fill them in. A request
  /// already running for the car park is shared, not repeated. [isCancelled]
  /// stops the requests once nobody wants the answer.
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
      final readings = await _api.fetchRecentHistory(
        carPark.facilityId,
        isCancelled: isCancelled,
        onIncomplete: () => complete = false,
      );
      final times = BusyTimes.from(readings, spots: carPark.spots, complete: complete);
      if (complete) {
        _busyTimes[carPark.facilityId] = (fetched: DateTime.now(), times: times);
      }
      return times;
    } finally {
      _busyTimesRunning.remove(carPark.facilityId);
    }
  }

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
