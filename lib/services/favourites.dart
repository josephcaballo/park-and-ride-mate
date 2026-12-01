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

  bool get isLoaded => _ids != null;

  /// Whether the saved favourites could not be read.
  bool get hasFailed => _failed;

  List<String> get ids => List.unmodifiable(_ids ?? const <String>[]);

  bool contains(String id) => _ids?.contains(id) ?? false;

  /// Reads the saved favourites. Never throws.
  Future<void> load() async {
    try {
      _ids = [...?await _preferences.getStringList(_storageKey)];
      _failed = false;
    } catch (error, stack) {
      _failed = true;
      _report(error, stack, 'while reading the favourites');
    }
    if (!_disposed) notifyListeners();
  }

  /// Adds [id] to the end of the favourites, or removes it.
  void toggle(String id) {
    final ids = _ids;
    if (ids == null) return;
    if (!ids.remove(id)) ids.add(id);
    _changed();
  }

  /// Puts the favourites listed in [reordered] into that order. Any others stay
  /// where they are.
  void reorder(List<String> reordered) {
    final ids = _ids;
    if (ids == null) return;
    final moved = reordered.toSet();
    final next = reordered.iterator;
    _ids = [
      for (final id in ids) moved.contains(id) ? (next..moveNext()).current : id,
    ];
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _changed() {
    notifyListeners();
    _save([..._ids!]);
  }

  Future<void> _save(List<String> ids) async {
    try {
      await _preferences.setStringList(_storageKey, ids);
    } catch (error, stack) {
      _report(error, stack, 'while saving the favourites');
    }
  }

  static void _report(Object error, StackTrace stack, String activity) {
    FlutterError.reportError(FlutterErrorDetails(
      exception: error,
      stack: stack,
      context: ErrorDescription(activity),
    ));
  }
}
