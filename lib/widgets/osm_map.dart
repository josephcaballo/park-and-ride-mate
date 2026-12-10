import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../brand.dart';
import '../screens/settings_screen.dart' show feedbackEmail;

/// OpenStreetMap's tiles, for a [FlutterMap].
class OsmTileLayer extends StatefulWidget {
  const OsmTileLayer({super.key});

  @override
  State<OsmTileLayer> createState() => _OsmTileLayerState();
}

class _OsmTileLayerState extends State<OsmTileLayer> {
  // Made once for as long as the map is shown: a new provider on each rebuild
  // would reload the tiles. The tile layer disposes it. OpenStreetMap asks for
  // a User-Agent that says who is asking, and how to reach them.
  late final _tiles = NetworkTileProvider(
    headers: {'User-Agent': '$userAgentName ($feedbackEmail)'},
  );

  @override
  Widget build(BuildContext context) => TileLayer(
        urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
        tileProvider: _tiles,
      );
}

/// The credit that OpenStreetMap requires, in a map's bottom right corner.
class OsmAttribution extends StatelessWidget {
  const OsmAttribution({super.key});

  @override
  Widget build(BuildContext context) => Positioned(
        right: 0,
        bottom: 0,
        child: ColoredBox(
          color: Colors.white70,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            child: Text(
              '© OpenStreetMap contributors',
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: Colors.black87),
            ),
          ),
        ),
      );
}
