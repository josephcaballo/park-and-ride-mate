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
  bool _mayPrompt = false;

  /// The position, or why it is not available. Never throws. A request that
  /// may [askPermission] does not share one that may not, which would leave it
  /// without the prompt; it follows that one instead.
  Future<LocationResult> find({bool askPermission = true}) {
    final running = _inFlight;
    if (running == null) {
      _mayPrompt = askPermission;
      return _inFlight = _look(askPermission).whenComplete(() => _inFlight = null);
    }
    if (_mayPrompt || !askPermission) return running;
    return running.then((_) => find(askPermission: true));
  }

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
