import 'package:flutter/material.dart';

import '../brand.dart';

/// A centred message, such as an error, with an optional icon and a button to
/// try again.
class MessageView extends StatelessWidget {
  const MessageView({super.key, required this.message, this.icon, this.onRetry});

  final String message;
  final IconData? icon;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      // Scrolls if large text or a short screen leaves too little height.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon case final icon?) ...[
              Icon(icon, size: 48, color: brandBlueOn(context)),
              const SizedBox(height: 16),
            ],
            Text(message, textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              FilledButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ],
        ),
      ),
    );
  }
}
