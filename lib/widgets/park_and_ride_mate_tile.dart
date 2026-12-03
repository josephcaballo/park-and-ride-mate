import 'package:flutter/material.dart';

/// The Park&Ride Mate picture in full: the two mates over the name, on a blue
/// tile with rounded corners.
class ParkAndRideMateTile extends StatelessWidget {
  const ParkAndRideMateTile({super.key, this.size = 128});

  final double size;

  @override
  Widget build(BuildContext context) {
    // The picture has white corners outside its rounded tile; the clip, a
    // little rounder than the tile, hides them.
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.16),
      child: Image.asset(
        'assets/images/park_and_ride_mate.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        semanticLabel: 'Park&Ride Mate',
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}
