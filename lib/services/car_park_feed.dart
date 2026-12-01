import 'package:flutter/foundation.dart';

import '../models/car_park.dart';
import 'car_park_api.dart';

/// The car park data shared by the pages, so that they show the same readings.
/// Listeners are told when a refresh starts.
class CarParkFeed extends ChangeNotifier {
  CarParkFeed(this._api);

  final CarParkApi _api;
  Future<List<CarPark>>? _latest;

  /// The most recent request, making the first one if there has been none.
  Future<List<CarPark>> get latest => _latest ??= _request();

  void refresh() {
    _latest = _request();
    notifyListeners();
  }

  // A failure is shown by the pages, which may not be listening to it yet.
  Future<List<CarPark>> _request() => _api.fetchAll()..ignore();
}
