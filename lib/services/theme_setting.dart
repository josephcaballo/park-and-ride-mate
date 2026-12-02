import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the app is light or dark, or follows the phone. The choice is saved
/// on the device.
class ThemeSetting extends ChangeNotifier {
  static const _storageKey = 'theme_mode';

  late final _preferences = SharedPreferencesAsync();

  ThemeMode _mode = ThemeMode.system;

  ThemeMode get mode => _mode;

  /// Reads the saved choice, which is the phone's mode if there is none or it
  /// cannot be read. Never throws.
  Future<void> load() async {
    try {
      final saved = await _preferences.getString(_storageKey);
      _mode = ThemeMode.values.asNameMap()[saved] ?? ThemeMode.system;
    } catch (error, stack) {
      _mode = ThemeMode.system;
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        context: ErrorDescription('while reading the theme'),
      ));
    }
    notifyListeners();
  }

  /// Switches to [mode] at once. False if the choice could not be saved.
  Future<bool> select(ThemeMode mode) async {
    if (mode == _mode) return true;
    _mode = mode;
    notifyListeners();
    try {
      await _preferences.setString(_storageKey, mode.name);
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
