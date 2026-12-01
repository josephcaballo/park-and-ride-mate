import 'package:flutter/material.dart';

import '../services/favourites.dart';

/// Warns that the favourites could not be saved, and offers to try again.
Future<void> warnIfNotSaved(
  ScaffoldMessengerState messenger,
  Favourites favourites,
  Future<bool> saving,
) async {
  if (await saving || !messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: const Text(
        'Could not save your favourites. This change may be lost when the app closes.',
      ),
      action: SnackBarAction(
        label: 'Retry',
        onPressed: () => warnIfNotSaved(messenger, favourites, favourites.save()),
      ),
    ));
}
