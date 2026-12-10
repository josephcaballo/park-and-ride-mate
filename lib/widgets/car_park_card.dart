import 'dart:async';

import 'package:flutter/material.dart';

import '../brand.dart';
import '../models/car_park.dart';
import '../nsw_time.dart';
import '../services/favourites.dart';
import 'favourites_warning.dart';
import 'warnings.dart';

/// A car park's free spaces and status.
class CarParkCard extends StatelessWidget {
  const CarParkCard({
    super.key,
    required this.carPark,
    this.favourites,
    this.inReorderableList = false,
    this.onTap,
  });

  final CarPark carPark;

  /// If given, the card has a button to mark the car park as a favourite.
  final Favourites? favourites;

  /// Whether the card's description joins the surrounding list item's, so that
  /// screen readers offer the item's move actions with it.
  final bool inReorderableList;

  /// Called when the card is tapped, to show the car park's details.
  final VoidCallback? onTap;

  /// "6:06 PM", with the date too if the reading is not from today.
  static String? updatedAt(BuildContext context, String? messageDate) {
    final date = parseCarParkTime(messageDate ?? '');
    if (date == null) return null;
    final localizations = MaterialLocalizations.of(context);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    // The reading is on the car park's clock, so "today" is NSW's.
    return DateUtils.isSameDay(date, nswTime())
        ? time
        : '${localizations.formatShortMonthDay(date)}, $time';
  }

  /// The moment that the age of a reading is counted from.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// How far ahead of the phone's clock a reading may be and still count as new.
  static const _clockTolerance = Duration(minutes: 5);

  /// "5 minutes ago", counting in hours from an hour and in days from a day.
  /// Null if the time cannot be read, or is so far ahead of [now] that the
  /// phone's clock must be wrong.
  static String? updatedAgo(String? messageDate, DateTime now) {
    final date = parseCarParkTime(messageDate ?? '');
    if (date == null) return null;
    // The reading is on the car park's clock, which shows one hour twice when
    // daylight saving ends: the later one is meant unless it is yet to come.
    final latest = now.add(_clockTolerance);
    final past = nswInstants(date).where((t) => !t.isAfter(latest));
    if (past.isEmpty) return null;
    final age = now.difference(past.last);
    if (age.inMinutes < 1) return 'just now';
    final (count, unit) = age.inHours < 1
        ? (age.inMinutes, 'minute')
        : age.inDays < 1
            ? (age.inHours, 'hour')
            : (age.inDays, 'day');
    return '$count $unit${count == 1 ? '' : 's'} ago';
  }

  /// The count and bar, then the chip's text and background. Each pair is read
  /// against the card in its theme.
  static (Color, Color, Color) coloursFor(SpaceLevel level, {required bool dark}) {
    if (dark) {
      return switch (level) {
        SpaceLevel.plenty => (
            Colors.green.shade300,
            Colors.green.shade100,
            Colors.green.shade900,
          ),
        SpaceLevel.limited => (
            Colors.orange.shade300,
            Colors.orange.shade100,
            const Color(0xFF5A3300),
          ),
        SpaceLevel.scarce => (
            Colors.red.shade300,
            Colors.red.shade100,
            const Color(0xFF7F1D1D),
          ),
        SpaceLevel.unknown => (
            Colors.grey.shade400,
            Colors.grey.shade200,
            Colors.grey.shade800,
          ),
      };
    }
    return switch (level) {
      SpaceLevel.plenty => (
          Colors.green.shade800,
          Colors.green.shade900,
          Colors.green.shade100,
        ),
      SpaceLevel.limited => (
          Colors.orange.shade900,
          const Color(0xFF7A3E00),
          Colors.orange.shade100,
        ),
      SpaceLevel.scarce => (
          Colors.red.shade800,
          Colors.red.shade900,
          Colors.red.shade100,
        ),
      SpaceLevel.unknown => (
          Colors.grey.shade700,
          Colors.grey.shade900,
          Colors.grey.shade300,
        ),
    };
  }

  @override
  Widget build(BuildContext context) => _Ticking(builder: _card);

  Widget _card(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = carPark;
    // One colour band for the count, bar and chip. The accent is used for the
    // count and bar; the chip's text and background are paired for contrast.
    final dark = Theme.brightnessOf(context) == Brightness.dark;
    final (accent, foreground, background) = coloursFor(c.spaceLevel, dark: dark);
    // The red band tells a full car park apart from an almost full one.
    final (label, icon) = switch (c.spaceLevel) {
      SpaceLevel.plenty => ('Available', Icons.check_circle),
      SpaceLevel.limited => ('Filling Up', Icons.timelapse),
      SpaceLevel.scarce when c.availability == Availability.full => ('Full', Icons.cancel),
      SpaceLevel.scarce => ('Almost Full', Icons.warning_rounded),
      SpaceLevel.unknown => ('No Data', Icons.help),
    };
    // Names such as "Hills Showground" do not say which suburb they are in.
    final suburb = c.name.contains(c.suburb) ? null : c.suburb;
    final age = updatedAgo(c.messageDate, clock());
    // Without an age to trust, the time of the reading is given instead.
    final since = age ?? updatedAt(context, c.messageDate);
    final updated = since == null ? null : 'Updated $since';
    final available = c.available;
    // With large text there is no room for the count beside the name.
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(c.name, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        if (suburb != null) Text(suburb, style: text.bodySmall),
        const SizedBox(height: 8),
        _StatusChip(
          label: label,
          icon: icon,
          foreground: foreground,
          background: background,
        ),
      ],
    );
    Widget count(CrossAxisAlignment alignment) => Column(
          crossAxisAlignment: alignment,
          children: [
            Text(
              available == null ? '–' : '$available',
              style: text.headlineLarge?.copyWith(
                color: accent,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              available == null ? '${c.spots} spaces' : 'of ${c.spots} free',
              style: text.bodySmall,
            ),
          ],
        );

    // Keeps the first row clear of the favourite button, which sits over it.
    final buttonSpace = SizedBox(width: favourites == null ? 0 : 40);
    // Read as a single sentence.
    final summary = ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (stacked) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Expanded(child: details), buttonSpace],
              ),
              const SizedBox(height: 8),
              count(CrossAxisAlignment.start),
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: details),
                  const SizedBox(width: 12),
                  count(CrossAxisAlignment.end),
                  buttonSpace,
                ],
              ),
            const SizedBox(height: 12),
            // How full the car park is.
            LinearProgressIndicator(
              // Empty, not animating, when there is nothing to show.
              value: available == null ? 0 : 1 - available / c.spots,
              minHeight: 6,
              borderRadius: BorderRadius.circular(3),
              color: accent,
              backgroundColor: dark
                  ? Theme.of(context).colorScheme.surfaceContainerHighest
                  : Colors.grey.shade300,
            ),
            if (updated != null) ...[
              const SizedBox(height: 8),
              Text(updated, style: text.bodySmall),
            ],
          ],
        ),
      ),
    );

    // The button is announced apart from the card's sentence.
    return Semantics(
      container: !inReorderableList,
      onTapHint: onTap == null ? null : 'Show details',
      label: [
        c.name,
        ?suburb,
        available == null
            ? '${c.spots} spaces, availability unknown'
            : '$available of ${c.spots} spaces available',
        label,
        ?updated,
      ].join(', '),
      child: Card(
        margin: const EdgeInsets.only(bottom: 8),
        semanticContainer: false,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              summary,
              if (favourites case final favourites?)
                Positioned(
                  top: 0,
                  right: 0,
                  child: _FavouriteButton(favourites: favourites, carPark: c),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rebuilds now and then, so that the age of a reading keeps up with the time.
class _Ticking extends StatefulWidget {
  const _Ticking({required this.builder});

  final WidgetBuilder builder;

  @override
  State<_Ticking> createState() => _TickingState();
}

class _TickingState extends State<_Ticking> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class _FavouriteButton extends StatelessWidget {
  const _FavouriteButton({required this.favourites, required this.carPark});

  final Favourites favourites;
  final CarPark carPark;

  Future<void> _press(BuildContext context) async {
    // Found first, as unmarking a favourite can remove this card.
    final messenger = ScaffoldMessenger.of(context);
    final id = carPark.facilityId;
    if (favourites.hasFailed) {
      await favourites.load();
      if (!messenger.mounted) return;
      if (favourites.hasFailed) {
        showWarning(
          messenger,
          WarningTopic.readingFavourites,
          'Could not read your favourites. Tap a heart to try again.',
        );
        return;
      }
      withdrawWarning(messenger, WarningTopic.readingFavourites);
      // The heart looked unmarked, so the aim was to mark it.
      if (favourites.contains(id)) return;
    }
    await warnIfNotSaved(messenger, favourites, favourites.toggle(id));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: favourites,
      builder: (context, _) {
        final isFavourite = favourites.contains(carPark.facilityId);
        // A heart that cannot be used yet can still retry a failed read.
        final enabled = favourites.isLoaded || favourites.hasFailed;
        return IconButton(
          tooltip: isFavourite
              ? 'Remove ${carPark.name} from favourites'
              : 'Add ${carPark.name} to favourites',
          icon: Icon(
            isFavourite ? Icons.favorite : Icons.favorite_border,
            color: brandBlueOn(context),
          ),
          onPressed: enabled ? () => _press(context) : null,
        );
      },
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.label,
    required this.icon,
    required this.foreground,
    required this.background,
  });

  final String label;
  final IconData icon;
  final Color foreground;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: foreground),
          const SizedBox(width: 4),
          Flexible(
            child: Text(label, style: TextStyle(color: foreground, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

/// Whether a page of cards is too short to keep anything but its essentials
/// fixed, as with the keyboard open, in landscape or with large text.
bool isShortPage(BuildContext context, BoxConstraints constraints) {
  final textScale = MediaQuery.textScalerOf(context).scale(10) / 10;
  return constraints.maxHeight < 400 * textScale;
}

/// The caveat shown below a list of cards. On a short page it scrolls with them.
class EstimateDisclaimer extends StatelessWidget {
  const EstimateDisclaimer({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(12),
      child: Text(
        '* Estimated availability; may differ from actual parking.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12),
      ),
    );
  }
}
