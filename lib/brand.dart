import 'package:flutter/material.dart';

/// Colours shared by the app bars, logo and navigation bar.
const brandBlue = Color(0xFF1565C0);
const brandAccent = Color(0xFFFFB300);

/// The brand blue, lightened to stand out on a dark surface.
const brandBlueOnDark = Color(0xFF90CAF9);

/// The brand blue for icons and text on the page, in light or dark.
Color brandBlueOn(BuildContext context) =>
    Theme.brightnessOf(context) == Brightness.dark ? brandBlueOnDark : brandBlue;
