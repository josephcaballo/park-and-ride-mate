import 'package:flutter/material.dart';

/// What a warning is about, so that it can be withdrawn once that succeeds.
enum WarningTopic {
  refresh,
  readingFavourites,
  savingFavourites,
  feedback,
  privacyPolicy,
  savingTheme,
  openingMap,
}

/// The warning on screen for each messenger.
final _shown = Expando<
    (WarningTopic, ScaffoldFeatureController<SnackBar, SnackBarClosedReason>)>();

/// Shows a warning at the bottom of the page, in place of any other.
void showWarning(
  ScaffoldMessengerState messenger,
  WarningTopic topic,
  String message, {
  VoidCallback? onRetry,
}) {
  // At once, so that the new one is the only one and can be withdrawn.
  messenger.removeCurrentSnackBar();
  final controller = messenger.showSnackBar(SnackBar(
    content: Text(message),
    showCloseIcon: true,
    action: onRetry == null ? null : SnackBarAction(label: 'Retry', onPressed: onRetry),
  ));
  _shown[messenger] = (topic, controller);
  controller.closed.whenComplete(() {
    if (identical(_shown[messenger]?.$2, controller)) _shown[messenger] = null;
  });
}

/// Removes the warning about [topic], if it is the one on screen.
void withdrawWarning(ScaffoldMessengerState messenger, WarningTopic topic) {
  if (_shown[messenger] case (final shown, final controller) when shown == topic) {
    _shown[messenger] = null;
    controller.close();
  }
}
