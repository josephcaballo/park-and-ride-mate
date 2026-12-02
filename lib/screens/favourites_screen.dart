import 'package:flutter/material.dart';

import '../brand.dart';
import '../models/car_park.dart';
import '../services/car_park_feed.dart';
import '../services/favourites.dart';
import '../services/location_lookup.dart';
import '../services/location_service.dart';
import '../widgets/car_park_card.dart';
import '../widgets/car_parks_view.dart';
import '../widgets/favourites_warning.dart';
import '../widgets/message_view.dart';
import '../widgets/sliding_pages.dart';
import 'car_park_detail_screen.dart';

/// The favourite car parks, however far away, in the user's order. Touching and
/// holding a card moves it.
class FavouritesScreen extends StatefulWidget {
  const FavouritesScreen({
    super.key,
    required this.feed,
    required this.favourites,
    this.locationService,
    this.lookup,
    this.openLink,
  });

  final CarParkFeed feed;
  final Favourites favourites;

  /// Injectable for tests.
  final LocationService? locationService;

  /// The position lookup shared with other pages.
  final LocationLookup? lookup;
  final Future<bool> Function(Uri link)? openLink;

  @override
  State<FavouritesScreen> createState() => _FavouritesScreenState();
}

class _FavouritesScreenState extends State<FavouritesScreen> {
  late final LocationLookup _lookup =
      widget.lookup ?? LocationLookup(widget.locationService ?? LocationService());

  /// Whether a card is being held, as opposed to dropped and settling.
  bool _holding = false;

  @override
  Widget build(BuildContext context) {
    final feed = widget.feed;
    final favourites = widget.favourites;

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
    final feed = widget.feed;
    final favourites = widget.favourites;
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
                  onReorderStart: (_) => _holding = true,
                  onReorderEnd: (_) => _holding = false,
                  itemBuilder: (context, index) => ReorderableDelayedDragStartListener(
                    key: ValueKey(shown[index].facilityId),
                    index: index,
                    child: _DropWhenLeft(
                      isHeld: () => _holding,
                      onDropped: () => _holding = false,
                      child: CarParkCard(
                        carPark: shown[index],
                        favourites: favourites,
                        inReorderableList: true,
                        onTap: () => showCarParkDetails(
                          context,
                          feed: feed,
                          lookup: _lookup,
                          carPark: shown[index],
                          openLink: widget.openLink,
                        ),
                      ),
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

/// Puts back a card that is being held when the page is left, so that it is not
/// left floating over the next page and nothing is left unsaved. A card already
/// dropped is allowed to settle.
class _DropWhenLeft extends StatefulWidget {
  const _DropWhenLeft({
    required this.isHeld,
    required this.onDropped,
    required this.child,
  });

  final bool Function() isHeld;
  final VoidCallback onDropped;
  final Widget child;

  @override
  State<_DropWhenLeft> createState() => _DropWhenLeftState();
}

class _DropWhenLeftState extends State<_DropWhenLeft> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (PageShown.of(context) || !widget.isHeld()) return;
    // After the build, as this changes the list.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.isHeld()) return;
      // The copy of the card floating above the list is not in the list.
      final list = SliverReorderableList.maybeOf(context);
      if (list == null) return;
      widget.onDropped();
      list.cancelReorder();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
