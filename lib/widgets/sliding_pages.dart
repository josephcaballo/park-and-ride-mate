import 'package:flutter/material.dart';

/// Pages side by side, sliding across to the one chosen. All are kept alive.
class SlidingPages extends StatefulWidget {
  const SlidingPages({super.key, required this.index, required this.children});

  static const duration = Duration(milliseconds: 300);

  /// The page to show.
  final int index;

  /// At least two pages, from first to last.
  final List<Widget> children;

  @override
  State<SlidingPages> createState() => _SlidingPagesState();
}

class _SlidingPagesState extends State<SlidingPages>
    with SingleTickerProviderStateMixin {
  /// Which page is in view; between two numbers while sliding.
  late final _position = AnimationController(
    vsync: this,
    value: widget.index.toDouble(),
    upperBound: widget.children.length - 1,
  );

  @override
  void didUpdateWidget(SlidingPages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    // Some people feel unwell when a screen moves, so change pages at once.
    if (WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.reduceMotion) {
      _position.value = widget.index.toDouble();
      return;
    }
    // Starts from wherever an unfinished slide has got to.
    _position.animateTo(
      widget.index.toDouble(),
      duration: SlidingPages.duration,
      curve: Curves.easeInOutCubic,
    );
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Later pages are to the left in right-to-left languages.
    final direction = Directionality.of(context) == TextDirection.ltr ? 1 : -1;

    return AnimatedBuilder(
      animation: _position,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: [
          for (final (index, page) in widget.children.indexed)
            _place(
              page,
              offset: index - _position.value,
              shown: index == widget.index,
              direction: direction,
            ),
        ],
      ),
    );
  }

  /// [offset] is how many page widths [page] is from view.
  Widget _place(
    Widget page, {
    required double offset,
    required bool shown,
    required int direction,
  }) {
    // The same widgets whatever the values, so that the page keeps its state.
    return Visibility(
      // Pages out of view are not painted, and do not animate.
      visible: shown || offset.abs() < 1,
      maintainState: true,
      child: FractionalTranslation(
        translation: Offset(offset * direction, 0),
        // A page being left can still be seen, but no longer used.
        child: IgnorePointer(
          ignoring: !shown,
          child: ExcludeSemantics(
            excluding: !shown,
            child: ExcludeFocus(
              excluding: !shown,
              child: PageShown(shown: shown, child: page),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tells a page whether it is the one chosen. It stops being so as soon as it is
/// left, while it is still sliding out of view.
class PageShown extends InheritedWidget {
  const PageShown({super.key, required this.shown, required super.child});

  final bool shown;

  /// True outside [SlidingPages].
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageShown>()?.shown ?? true;

  @override
  bool updateShouldNotify(PageShown oldWidget) => shown != oldWidget.shown;
}
