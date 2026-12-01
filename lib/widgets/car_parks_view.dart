import 'package:flutter/material.dart';

import '../models/car_park.dart';
import '../services/car_park_feed.dart';
import 'message_view.dart';

/// Builds a page from the car park data. The last data stays on screen while it
/// is refreshed, and if the refresh fails, so that the page keeps its place.
class CarParksView extends StatelessWidget {
  const CarParksView({
    super.key,
    required this.feed,
    required this.future,
    required this.onRetry,
    required this.builder,
  });

  final CarParkFeed feed;

  /// The page's view of the feed's latest request.
  final Future<List<CarPark>> future;

  /// Offered when there is no data to show.
  final VoidCallback onRetry;
  final Widget Function(List<CarPark> carParks) builder;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<CarPark>>(
      future: future,
      builder: (context, snapshot) {
        final refreshing = snapshot.connectionState != ConnectionState.done;
        if (snapshot.data ?? feed.lastData case final carParks?) {
          return Stack(
            fit: StackFit.expand,
            children: [
              builder(carParks),
              if (refreshing)
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(semanticsLabel: 'Refreshing'),
                ),
            ],
          );
        }
        if (refreshing) return const Center(child: CircularProgressIndicator());
        return MessageView(message: '${snapshot.error}', onRetry: onRetry);
      },
    );
  }
}
