import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/car_park.dart';
import 'car_park_card.dart';

/// A bar chart of how full a car park is. Each value is the share of spaces
/// taken (0 to 1), or null where there is no information. The bar colours use
/// the same bands as the cards.
class BusyBars extends StatelessWidget {
  const BusyBars({
    super.key,
    required this.values,
    required this.labels,
    required this.description,
  });

  final List<double?> values;

  /// Under each bar; null for none.
  final List<String?> labels;

  /// What a screen reader says in place of the bars.
  final String description;

  static const _height = 120.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = Theme.brightnessOf(context) == Brightness.dark;
    final track = theme.colorScheme.surfaceContainerHighest;

    return Semantics(
      container: true,
      label: description,
      child: ExcludeSemantics(
        child: Column(
          children: [
            SizedBox(
              height: _height,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < values.length; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1.5),
                        child: _Bar(
                          value: values[i],
                          track: track,
                          colour: switch (values[i]) {
                            final v? => CarParkCard.coloursFor(CarPark.levelForFull(v), dark: dark).$1,
                            null => null,
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                for (final label in labels)
                  Expanded(
                    child: SizedBox(
                      height: 16,
                      child: OverflowBox(
                        minWidth: 0,
                        maxWidth: 48,
                        child: label == null
                            ? null
                            : Text(
                                label,
                                maxLines: 1,
                                softWrap: false,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.labelSmall,
                              ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.value,
    required this.track,
    required this.colour,
  });

  final double? value;
  final Color track;
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final value = this.value;
        final colour = this.colour;
        return Stack(
          alignment: Alignment.bottomCenter,
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: track,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            if (value != null && colour != null)
              Container(
                // Never so short that a quiet hour disappears.
                height: math.max(3, value * constraints.maxHeight),
                decoration: BoxDecoration(
                  color: colour,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
          ],
        );
      },
    );
  }
}
