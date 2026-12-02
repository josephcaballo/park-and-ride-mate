import 'package:flutter/material.dart';

import '../brand.dart';

/// White "P" tile with an amber train, drawn from built-in icons.
class ParkAndRideLogo extends StatelessWidget {
  const ParkAndRideLogo({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scale = size / 40;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10 * scale),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.local_parking, color: brandBlue, size: 30 * scale),
          Positioned(
            right: 2 * scale,
            bottom: 2 * scale,
            child: Icon(Icons.train, color: brandAccent, size: 15 * scale),
          ),
        ],
      ),
    );
  }
}
