import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as map;

import '../brand.dart';
import '../models/car_park.dart';
import '../services/favourites.dart';
import '../services/location_service.dart';
import 'car_park_card.dart';
import 'osm_map.dart';

/// Car parks on a map, each marked with its free spaces. Tapping a mark shows
/// the car park's card below the map.
class CarParkMap extends StatefulWidget {
  const CarParkMap({
    super.key,
    required this.carParks,
    required this.onOpen,
    this.origin,
    this.radiusKm,
    this.favourites,
  });

  /// The car parks to mark. Those without a position are left out.
  final List<CarPark> carParks;

  /// Called when a car park's card is tapped.
  final void Function(CarPark carPark) onOpen;

  /// Where the user is, if known.
  final LatLng? origin;

  /// If given, and [origin] is known, the map starts on the circle of this
  /// radius around the user. Otherwise it starts on the car parks.
  final double? radiusKm;

  final Favourites? favourites;

  @override
  State<CarParkMap> createState() => _CarParkMapState();
}

class _CarParkMapState extends State<CarParkMap> {
  /// The facility id of the car park whose card is shown.
  String? _selected;

  static map.LatLng? _point(CarPark carPark) {
    final lat = carPark.latitude;
    final lng = carPark.longitude;
    return lat == null || lng == null ? null : map.LatLng(lat, lng);
  }

  /// Where the map starts; the user then moves it.
  CameraFit? _start(List<CarPark> marked, map.LatLng? you) {
    final radius = widget.radiusKm;
    if (radius != null && you != null) {
      const distance = map.Distance();
      return CameraFit.coordinates(
        // The circle's northern, eastern, southern and western points.
        coordinates: [
          for (final bearing in const [0, 90, 180, 270])
            distance.offset(you, radius * 1000, bearing),
        ],
        // Room for a mark at the edge of the circle.
        padding: const EdgeInsets.all(28),
      );
    }
    if (marked.isEmpty) return null;
    return CameraFit.coordinates(
      coordinates: [for (final c in marked) _point(c)!],
      padding: const EdgeInsets.all(40),
      maxZoom: 15,
    );
  }

  @override
  Widget build(BuildContext context) {
    final marked = [
      for (final c in widget.carParks)
        if (_point(c) != null) c,
    ];
    final selected = marked.where((c) => c.facilityId == _selected).firstOrNull;
    final origin = widget.origin;
    final you = origin == null ? null : map.LatLng(origin.lat, origin.lng);

    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            // Tiles and marks stay inside the space given to the map.
            child: ClipRect(
              child: Stack(
                children: [
                  FlutterMap(
                    options: MapOptions(
                      initialCameraFit: _start(marked, you),
                      // North stays up.
                      interactionOptions: const InteractionOptions(
                        flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                      ),
                      onTap: (_, _) => setState(() => _selected = null),
                    ),
                    children: [
                      const OsmTileLayer(),
                      MarkerLayer(
                        markers: [
                          // The selected one last, so that it is on top.
                          for (final c in [
                            ...marked.where((c) => c != selected),
                            ?selected,
                          ])
                            Marker(
                              point: _point(c)!,
                              width: 56,
                              height: 48,
                              child: _Mark(
                                carPark: c,
                                selected: c == selected,
                                onTap: () => setState(() => _selected = c.facilityId),
                              ),
                            ),
                          // Over the marks, so as not to be lost among them,
                          // but letting taps through to them.
                          if (you != null)
                            Marker(
                              point: you,
                              width: 22,
                              height: 22,
                              child: const IgnorePointer(child: _You()),
                            ),
                        ],
                      ),
                    ],
                  ),
                  const OsmAttribution(),
                ],
              ),
            ),
          ),
          if (selected != null)
            // Scrolls if it would take more than 60% of the space.
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.6),
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: CarParkCard(
                    key: ValueKey(selected.facilityId),
                    carPark: selected,
                    favourites: widget.favourites,
                    onTap: () => widget.onOpen(selected),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A car park on the map: its free spaces, in the colour of its card.
class _Mark extends StatelessWidget {
  const _Mark({required this.carPark, required this.selected, required this.onTap});

  final CarPark carPark;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final available = carPark.available;
    // The light theme's colour in both themes, as the map is always light.
    final colour = CarParkCard.coloursFor(carPark.spaceLevel, dark: false).$1;
    return Semantics(
      button: true,
      selected: selected,
      label: available == null
          ? '${carPark.name}, availability unknown'
          : '${carPark.name}, $available of ${carPark.spots} spaces available',
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Center(
            child: Container(
              constraints: const BoxConstraints(minWidth: 36),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: colour,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected ? brandNavy : Colors.white,
                  width: selected ? 3 : 2,
                ),
              ),
              // Shrinks rather than spill out of the mark with large text.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  available == null ? '–' : '$available',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the user is.
class _You extends StatelessWidget {
  const _You();

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Your location',
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: brandBlue,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black38)],
          ),
        ),
      );
}
