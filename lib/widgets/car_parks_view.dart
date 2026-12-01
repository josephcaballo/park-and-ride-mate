import 'package:flutter/material.dart';

import '../models/car_park.dart';
import 'message_view.dart';

/// Builds a page from the car park data. The last data stays on screen while it
/// is refreshed, so that the page keeps its place.
class CarParksView extends StatelessWidget {
  const CarParksView({
    super.key,
    required this.future,
    required this.onRetry,
    required this.builder,
  });

  final Future<List<CarPark>> future;
  final VoidCallback onRetry;
  final Widget Function(List<CarPark> carParks) builder;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<CarPark>>(
      future: future,
      builder: (context, snapshot) {
        final refreshing = snapshot.connectionState != ConnectionState.done;
        if (snapshot.data case final carParks?) {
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
