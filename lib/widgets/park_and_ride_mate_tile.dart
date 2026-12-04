import 'package:flutter/material.dart';

/// The Park&Ride Mate picture in full: the two mates over the name, on a blue
/// tile with rounded corners.
class ParkAndRideMateTile extends StatelessWidget {
  const ParkAndRideMateTile({super.key, this.size = 128});

  final double size;

  /// The clip's corner radius as a share of [size]. The picture's own tile is
  /// less round, so its white corners fall outside this.
  static const cornerRadiusShare = 0.16;

  /// The asset, which is square.
  static const asset = 'assets/images/park_and_ride_mate.png';

  /// Said by a screen reader, as on the Home title.
  static const label = 'Park and Ride Mate';

  @override
  Widget build(BuildContext context) {
    // The picture has white corners outside its rounded tile; the clip, a
    // little rounder than the tile, hides them.
    // A heading, as the app's title was before it became a picture.
    return Semantics(
      container: true,
      header: true,
      image: true,
      label: label,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * cornerRadiusShare),
        child: Image.asset(
          asset,
          width: size,
          height: size,
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );
  }
}
