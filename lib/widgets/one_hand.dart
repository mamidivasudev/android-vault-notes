import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';

/// One-hand mode: true while the screen is moved down. Not saved; the app
/// always opens with the screen up.
class OneHandLoweredNotifier extends Notifier<bool> {
  @override
  bool build() => false;
  @override
  set state(bool value) => super.state = value;
}

final oneHandLoweredProvider =
    NotifierProvider<OneHandLoweredNotifier, bool>(OneHandLoweredNotifier.new);

/// The arrow button that moves the screen down or back up. It sits above the
/// add buttons on the right. Shows nothing while one-hand mode is off or the
/// keyboard is open.
class OneHandButton extends ConsumerWidget {
  const OneHandButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(oneHandModeProvider) ||
        MediaQuery.of(context).viewInsets.bottom > 0) {
      return const SizedBox.shrink();
    }
    final lowered = ref.watch(oneHandLoweredProvider);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SizedBox.square(
        dimension: 38,
        child: FloatingActionButton(
          heroTag: null,
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
          tooltip: lowered
              ? 'Move the screen back up'
              : 'One-hand mode: move the screen down',
          onPressed: () =>
              ref.read(oneHandLoweredProvider.notifier).state = !lowered,
          child: Icon(
            lowered
                ? Icons.keyboard_double_arrow_up
                : Icons.keyboard_double_arrow_down,
            size: 22,
          ),
        ),
      ),
    );
  }
}

/// Puts the one-hand arrow above a screen's own add button.
class WithOneHandButton extends StatelessWidget {
  final Widget child;
  const WithOneHandButton({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [const OneHandButton(), child],
      );
}
