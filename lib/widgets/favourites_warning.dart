import 'package:flutter/material.dart';

import '../services/favourites.dart';
import 'warnings.dart';

/// Warns if the favourites could not be saved, offering to try again, and
/// withdraws the warning once they are.
Future<void> warnIfNotSaved(
  ScaffoldMessengerState messenger,
  Favourites favourites,
  Future<bool> saving,
) async {
  final saved = await saving;
  if (!messenger.mounted) return;
  if (saved) {
    withdrawWarning(messenger, WarningTopic.savingFavourites);
    return;
  }
  showWarning(
    messenger,
    WarningTopic.savingFavourites,
    'Could not save your favourites. This change may be lost when the app closes.',
    onRetry: () => warnIfNotSaved(messenger, favourites, favourites.save()),
  );
}
