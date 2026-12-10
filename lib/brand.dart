import 'package:flutter/material.dart';

/// The app's name, as people see it: the title in the app switcher and the
/// subject of a feedback email. The Android and iOS names
/// (`AndroidManifest.xml`, `Info.plist`) and the README say the same.
const appName = 'Park&Ride Mate';

/// [appName] as a token for a User-Agent, which holds no space or "&":
/// "ParkAndRideMate/1.0".
final userAgentName = '${appName.replaceAll('&', 'And').replaceAll(' ', '')}/1.0';

/// Colours shared by the app bars, logo and navigation bar.
const brandBlue = Color(0xFF1565C0);
const brandAccent = Color(0xFFFFB300);

/// A dark navy, which stands out around a selected mark on the map.
const brandNavy = Color(0xFF074574);

/// The brand blue, lightened to stand out on a dark surface.
const brandBlueOnDark = Color(0xFF90CAF9);

/// The brand blue for icons and text on the page, in light or dark.
Color brandBlueOn(BuildContext context) =>
    Theme.brightnessOf(context) == Brightness.dark ? brandBlueOnDark : brandBlue;
