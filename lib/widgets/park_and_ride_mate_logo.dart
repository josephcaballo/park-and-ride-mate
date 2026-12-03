import 'package:flutter/material.dart';

/// The two mates of Park&Ride Mate, one with an arm round the other. The
/// picture is on the brand blue (`brandBlue`), so it sits on the app bar with
/// no tile of its own. It is for the people beside the title, so a screen
/// reader skips it.
class ParkAndRideMateLogo extends StatelessWidget {
  const ParkAndRideMateLogo({super.key, this.height = 38});

  final double height;

  /// The picture's proportions, 492 by 280.
  static const _aspect = 492 / 280;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/images/park_and_ride_mate_icon.png',
      width: height * _aspect,
      height: height,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      filterQuality: FilterQuality.medium,
    );
  }
}
