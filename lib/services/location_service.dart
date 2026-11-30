import 'dart:async';

import 'package:geolocator/geolocator.dart';

typedef LatLng = ({double lat, double lng});

class LocationException implements Exception {
  LocationException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Resolves the device's current position.
class LocationService {
  /// Requests permission if it is needed and [askPermission] is true.
  Future<LatLng> current({bool askPermission = true}) async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw LocationException('Location services are turned off.');
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && askPermission) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      throw LocationException('Location permission was denied.');
    }
    if (permission == LocationPermission.deniedForever) {
      throw LocationException(
        'Location permission is blocked. Enable it in the phone settings.',
      );
    }

    final Position position;
    try {
      // Give up eventually: nothing can be shown until a position arrives.
      position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(timeLimit: Duration(seconds: 15)),
      );
    } on TimeoutException {
      throw LocationException('Could not find your location. Please try again.');
    }
    return (lat: position.latitude, lng: position.longitude);
  }
}
