import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The ids of the car parks marked as favourite, in the user's order. They are
/// saved on the device.
class Favourites extends ChangeNotifier {
  static const _storageKey = 'favourite_car_parks';

  late final _preferences = SharedPreferencesAsync();

  /// Null until the saved favourites have been read, so that they cannot be
  /// overwritten before then.
  List<String>? _ids;
  bool _failed = false;
  bool _disposed = false;
  Future<void>? _loading;

  bool get isLoaded => _ids != null;

  /// Whether the saved favourites could not be read.
  bool get hasFailed => _failed;

  List<String> get ids => List.unmodifiable(_ids ?? const <String>[]);

  bool contains(String id) => _ids?.contains(id) ?? false;

  /// Reads the saved favourites, unless that has been done. Calls made while
  /// they are being read share the one attempt. Never throws.
  Future<void> load() {
    if (isLoaded) return Future.value();
    return _loading ??= _read().whenComplete(() => _loading = null);
  }

  Future<void> _read() async {
    try {
      _ids = [...?await _preferences.getStringList(_storageKey)];
      _failed = false;
    } catch (error, stack) {
      _failed = true;
      _report(error, stack, 'while reading the favourites');
    }
    if (!_disposed) notifyListeners();
  }

  /// Adds [id] to the end of the favourites, or removes it. False if the change
  /// could not be saved.
  Future<bool> toggle(String id) async {
    final ids = _ids;
    if (ids == null) return false;
    if (!ids.remove(id)) ids.add(id);
    return _changed();
  }

  /// Puts the favourites listed in [reordered] into that order. Any others stay
  /// where they are. False if the change could not be saved.
  Future<bool> reorder(List<String> reordered) async {
    final ids = _ids;
    if (ids == null) return false;
    final moved = reordered.toSet();
    final next = reordered.iterator;
    _ids = [
      for (final id in ids) moved.contains(id) ? (next..moveNext()).current : id,
    ];
    return _changed();
  }

  /// Writes the favourites to the device. False if that failed.
  Future<bool> save() async {
    final ids = _ids;
    if (ids == null) return false;
    try {
      await _preferences.setStringList(_storageKey, [...ids]);
      return true;
    } catch (error, stack) {
      _report(error, stack, 'while saving the favourites');
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<bool> _changed() {
    notifyListeners();
    return save();
  }

  static void _report(Object error, StackTrace stack, String activity) {
    FlutterError.reportError(FlutterErrorDetails(
      exception: error,
      stack: stack,
      context: ErrorDescription(activity),
    ));
  }
}
