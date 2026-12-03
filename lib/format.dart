/// A distance for people: "850 m" or "12.3 km".
String formatDistance(double meters) {
  // Rounded first, so that 999.7 m is not "1000 m".
  final rounded = meters.round();
  return rounded < 1000 ? '$rounded m' : '${(meters / 1000).toStringAsFixed(1)} km';
}
