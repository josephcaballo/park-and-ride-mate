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
    this.startOn,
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

  /// The car parks to start on in place of all of them, such as those searched
  /// for. They are drawn over the others. If none has a position, the map starts
  /// on all of them.
  final List<CarPark>? startOn;

  final Favourites? favourites;

  /// The colour of a mark, which its white number is read against. The light
  /// theme's in both themes, as the map is always light, but for the orange,
  /// darkened so that small text is clear on it.
  static Color markColour(SpaceLevel level) => level == SpaceLevel.limited
      ? const Color(0xFFB84700)
      : CarParkCard.coloursFor(level, dark: false).$1;

  @override
  State<CarParkMap> createState() => _CarParkMapState();
}

class _CarParkMapState extends State<CarParkMap> {
  /// How far the user must move for the map to follow.
  static const _followMeters = 1000;

  /// The facility id of the car park whose card is shown.
  String? _selected;

  final _controller = MapController();

  /// Whether the user has moved the map, which is then left where they put it.
  bool _moved = false;

  /// Where the user was when the map was last placed around them.
  LatLng? _placedAt;

  @override
  void initState() {
    super.initState();
    _placedAt = widget.origin;
  }

  @override
  void didUpdateWidget(CarParkMap old) {
    super.didUpdateWidget(old);
    final origin = widget.origin;
    if (widget.radiusKm == null || origin == null) return;
    final from = _placedAt;
    if (from != null &&
        const map.Distance().distance(
              map.LatLng(from.lat, from.lng),
              map.LatLng(origin.lat, origin.lng),
            ) <
            _followMeters) {
      return;
    }
    _placedAt = origin;
    // A first position must not take the map from someone already using it.
    if (from == null && (_moved || _selected != null)) {
      _moved = true;
      return;
    }
    _moved = false;
    _afterFrame(_place);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// The map cannot be moved while it is being built or laid out.
  void _afterFrame(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) action();
    });
  }

  List<CarPark> get _marked => [
        for (final c in widget.carParks)
          if (_point(c) != null) c,
      ];

  void _place() {
    final origin = widget.origin;
    final fit = _start(
      _marked,
      origin == null ? null : map.LatLng(origin.lat, origin.lng),
    );
    if (fit != null) _controller.fitCamera(fit);
  }

  /// The map has changed size: as the keyboard closes, say, or a card opens.
  void _resized() {
    final selected = _marked.where((c) => c.facilityId == _selected).firstOrNull;
    if (selected == null) {
      // The start was worked out for the old size.
      if (!_moved) _place();
      return;
    }
    // The card must not push its own mark out of sight.
    final camera = _controller.camera;
    final point = _point(selected)!;
    final at = camera.latLngToScreenOffset(point);
    final room = (Offset.zero & camera.nonRotatedSize).deflate(24);
    if (!room.contains(at)) _controller.move(point, camera.zoom);
  }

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
    var points = [for (final c in widget.startOn ?? marked) ?_point(c)];
    if (points.isEmpty) points = [for (final c in marked) ?_point(c)];
    if (points.isEmpty) return null;
    return CameraFit.coordinates(
      coordinates: points,
      padding: const EdgeInsets.all(40),
      maxZoom: 15,
    );
  }

  @override
  Widget build(BuildContext context) {
    final marked = _marked;
    final selected = marked.where((c) => c.facilityId == _selected).firstOrNull;
    final origin = widget.origin;
    final you = origin == null ? null : map.LatLng(origin.lat, origin.lng);
    final found = {...?widget.startOn?.map((c) => c.facilityId)};
    // Farthest first, as the nearest is listed first.
    final others = marked.reversed.where((c) => c != selected);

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
                    mapController: _controller,
                    options: MapOptions(
                      onPositionChanged: (_, byGesture) {
                        if (byGesture) _moved = true;
                      },
                      onMapEvent: (event) {
                        if (event is MapEventNonRotatedSizeChange) _afterFrame(_resized);
                      },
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
                          // Those searched for are drawn over the rest, nearer
                          // over farther, and the selected one over all.
                          for (final c in [
                            ...others.where((c) => !found.contains(c.facilityId)),
                            ...others.where((c) => found.contains(c.facilityId)),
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
                // Not the page's scrolling, which belongs to the list.
                primary: false,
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
    final colour = CarParkMap.markColour(carPark.spaceLevel);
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
