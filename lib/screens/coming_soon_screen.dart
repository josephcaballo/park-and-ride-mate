import 'package:flutter/material.dart';

import '../brand.dart';
import '../widgets/message_view.dart';

/// Stands in for a page that has not been built yet.
class ComingSoonScreen extends StatelessWidget {
  const ComingSoonScreen({
    super.key,
    required this.title,
    required this.icon,
    required this.message,
  });

  final String title;
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: brandBlue,
        foregroundColor: Colors.white,
        title: Text(title),
      ),
      body: MessageView(icon: icon, message: message),
    );
  }
}
