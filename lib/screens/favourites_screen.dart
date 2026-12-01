import 'package:flutter/material.dart';

import '../brand.dart';
import '../models/car_park.dart';
import '../services/car_park_feed.dart';
import '../services/favourites.dart';
import '../widgets/car_park_card.dart';
import '../widgets/car_parks_view.dart';
import '../widgets/favourites_warning.dart';
import '../widgets/message_view.dart';

/// The favourite car parks, however far away, in the user's order. Touching and
/// holding a card moves it.
class FavouritesScreen extends StatelessWidget {
  const FavouritesScreen({super.key, required this.feed, required this.favourites});

  final CarParkFeed feed;
  final Favourites favourites;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: brandBlue,
        foregroundColor: Colors.white,
        title: const Text('Favourites'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: feed.refresh,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([feed, favourites]),
        builder: (context, _) {
          if (favourites.hasFailed) {
            return MessageView(
              message: 'Could not read your favourites.',
              onRetry: favourites.load,
            );
          }
          if (!favourites.isLoaded) {
            return const Center(child: CircularProgressIndicator());
          }
          if (favourites.ids.isEmpty) {
            return const MessageView(
              icon: Icons.favorite_border,
              message: 'No favourites added. Tap the heart on a car park to add it here.',
            );
          }
          return CarParksView(
            feed: feed,
            future: feed.latest,
            onRetry: feed.refresh,
            builder: _buildList,
          );
        },
      ),
    );
  }

  Widget _buildList(List<CarPark> carParks) {
    final byId = {for (final c in carParks) c.facilityId: c};
    // A favourite missing from the data is kept, to show again if it returns.
    final shown = [for (final id in favourites.ids) ?byId[id]];
    if (shown.isEmpty) {
      return MessageView(
        message: 'Your favourite car parks are not in the latest data.',
        onRetry: feed.refresh,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // As on Home, the footnote stays at the bottom unless height is short.
        final compact = isShortPage(context, constraints);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  feed.refresh();
                  // A failure is shown by the FutureBuilder.
                  await feed.latest.then<void>((_) {}, onError: (_) {});
                },
                child: ReorderableListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  // The whole card is the handle.
                  buildDefaultDragHandles: false,
                  // Lifts the card alone, without a panel behind it.
                  proxyDecorator: (child, _, animation) => ScaleTransition(
                    scale: animation.drive(Tween(begin: 1, end: 1.03)),
                    child: Material(type: MaterialType.transparency, child: child),
                  ),
                  itemCount: shown.length,
                  itemBuilder: (context, index) => ReorderableDelayedDragStartListener(
                    key: ValueKey(shown[index].facilityId),
                    index: index,
                    child: CarParkCard(
                      carPark: shown[index],
                      favourites: favourites,
                      inReorderableList: true,
                    ),
                  ),
                  onReorderItem: (from, to) {
                    final ids = [for (final c in shown) c.facilityId];
                    ids.insert(to, ids.removeAt(from));
                    warnIfNotSaved(
                      ScaffoldMessenger.of(context),
                      favourites,
                      favourites.reorder(ids),
                    );
                  },
                  footer: compact ? const EstimateDisclaimer() : null,
                ),
              ),
            ),
            if (!compact) const EstimateDisclaimer(),
          ],
        );
      },
    );
  }
}
