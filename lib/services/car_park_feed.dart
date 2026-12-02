import 'package:flutter/foundation.dart';

import '../models/car_park.dart';
import 'car_park_api.dart';

/// The car park data shared by the pages, so that they show the same readings.
/// Listeners are told when a refresh starts.
class CarParkFeed extends ChangeNotifier {
  CarParkFeed(this._api);

  final CarParkApi _api;

  /// For requests about one car park, such as its history.
  CarParkApi get api => _api;

  Future<List<CarPark>>? _latest;
  List<CarPark>? _lastData;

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
    request.then(
      (carParks) {
        if (identical(request, _latest)) _lastData = carParks;
      },
      onError: (_) {},
    );
    return request;
  }
}
