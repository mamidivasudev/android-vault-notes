import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'one_hand.dart';

/// Slides its child (the floating buttons) away while the list is scrolled
/// down, so they don't cover rows, and brings it back on scrolling up.
/// Needs a Scaffold above it, which is where the scroll events come from.
/// While one-hand mode has the screen moved down, the buttons never hide, so
/// the arrow to bring the screen back up can always be reached.
class HideOnScroll extends ConsumerStatefulWidget {
  final Widget child;
  const HideOnScroll({super.key, required this.child});

  @override
  ConsumerState<HideOnScroll> createState() => _HideOnScrollState();
}

class _HideOnScrollState extends ConsumerState<HideOnScroll> {
  ScrollNotificationObserverState? _observer;
  bool _hidden = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _observer?.removeListener(_onScroll);
    _observer = ScrollNotificationObserver.maybeOf(context);
    _observer?.addListener(_onScroll);
  }

  @override
  void dispose() {
    _observer?.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll(ScrollNotification n) {
    // Sideways swipes (tabs, chips) don't count.
    if (n is! UserScrollNotification || n.metrics.axis != Axis.vertical) return;
    if (n.direction == ScrollDirection.idle) return;
    final hide = n.direction == ScrollDirection.reverse && n.metrics.maxScrollExtent > 0;
    if (hide != _hidden) setState(() => _hidden = hide);
  }

  @override
  Widget build(BuildContext context) {
    final hidden = _hidden && !ref.watch(oneHandLoweredProvider);
    return IgnorePointer(
      ignoring: hidden,
      child: AnimatedSlide(
        offset: hidden ? const Offset(0, 2) : Offset.zero,
        duration: const Duration(milliseconds: 200),
        child: AnimatedOpacity(
          opacity: hidden ? 0 : 1,
          duration: const Duration(milliseconds: 200),
          child: widget.child,
        ),
      ),
    );
  }
}
