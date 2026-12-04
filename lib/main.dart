import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'brand.dart';
import 'screens/main_screen.dart';
import 'services/theme_setting.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(isOptional: true);
  // Before the first frame, so that Flutter does not draw the wrong theme.
  final themeSetting = ThemeSetting();
  await themeSetting.load();
  runApp(MyApp(themeSetting: themeSetting));
}

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.home, this.themeSetting});

  /// Overridable for tests.
  final Widget? home;

  /// The choice of light, dark or the phone's mode. Without one, the phone's.
  final ThemeSetting? themeSetting;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final ThemeSetting _themeSetting = widget.themeSetting ?? ThemeSetting();

  @override
  void dispose() {
    if (widget.themeSetting == null) _themeSetting.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeSetting,
      builder: (context, _) => MaterialApp(
        title: appName,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: _themeSetting.mode,
        home: widget.home ?? MainScreen(themeSetting: _themeSetting),
      ),
    );
  }
}
