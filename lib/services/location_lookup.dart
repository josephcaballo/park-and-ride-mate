import 'location_service.dart';

/// The result of looking for the phone's position: where it is, or why not.
typedef LocationResult = ({LatLng? origin, String? error});

/// Looks up the phone's position for every page, one request at a time. A
/// second request made while one is running shares its answer, so that the
/// two cannot compete, as two permission requests would.
class LocationLookup {
  LocationLookup(this._service);

  final LocationService _service;
  Future<LocationResult>? _inFlight;

  /// The position, or why it is not available. Never throws.
  Future<LocationResult> find({bool askPermission = true}) =>
      _inFlight ??= _look(askPermission).whenComplete(() => _inFlight = null);

  Future<LocationResult> _look(bool askPermission) async {
    try {
      final origin = await _service.current(askPermission: askPermission);
      return (origin: origin, error: null);
    } on LocationException catch (e) {
      return (origin: null, error: e.message);
    } catch (_) {
      return (origin: null, error: 'Could not find your location.');
    }
  }
}
