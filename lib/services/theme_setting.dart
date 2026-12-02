import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the app is light or dark, or follows the phone. The choice is saved
/// on the device.
class ThemeSetting extends ChangeNotifier {
  static const _storageKey = 'theme_mode';

  late final _preferences = SharedPreferencesAsync();

  ThemeMode _mode = ThemeMode.system;

  /// What is known to be saved. Null until it has been read or written.
  ThemeMode? _saved;

  /// Whether the user has chosen, so that a slow [load] must not undo it.
  bool _chosen = false;

  /// The latest save, so that saves finish in the order they were made.
  Future<bool> _lastSave = Future.value(true);

  ThemeMode get mode => _mode;

  /// Reads the saved choice, which is the phone's mode if there is none or it
  /// cannot be read. Never throws.
  Future<void> load() async {
    try {
      final saved = await _preferences.getString(_storageKey);
      final mode = ThemeMode.values.asNameMap()[saved] ?? ThemeMode.system;
      _saved = mode;
      if (!_chosen) _mode = mode;
    } catch (error, stack) {
      if (!_chosen) _mode = ThemeMode.system;
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        context: ErrorDescription('while reading the theme'),
      ));
    }
    notifyListeners();
  }

  /// Switches to [mode] at once. False if the choice could not be saved. A
  /// choice that failed to save is tried again when it is chosen again.
  Future<bool> select(ThemeMode mode) {
    _chosen = true;
    if (mode != _mode) {
      _mode = mode;
      notifyListeners();
    } else if (_saved == mode) {
      return Future.value(true);
    }
    return _lastSave = _lastSave.then((_) => _save(mode));
  }

  /// Never throws.
  Future<bool> _save(ThemeMode mode) async {
    try {
      await _preferences.setString(_storageKey, mode.name);
      _saved = mode;
      return true;
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        context: ErrorDescription('while saving the theme'),
      ));
      return false;
    }
  }
}
