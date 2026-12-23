import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vault_notes/widgets/hide_on_scroll.dart';

void main() {
  double opacity(WidgetTester t) => t.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;

  testWidgets('buttons hide while scrolling down and return on scrolling up', (t) async {
    // HideOnScroll reads the one-hand mode state, so it needs a ProviderScope.
    await t.pumpWidget(ProviderScope(child: MaterialApp(
      home: Scaffold(
        body: Column(children: [
          Expanded(child: ListView(children: [for (var i = 0; i < 60; i++) ListTile(title: Text('$i'))])),
        ]),
        floatingActionButton: HideOnScroll(child: FloatingActionButton(onPressed: () {})),
      ),
    )));
    expect(opacity(t), 1);
    await t.drag(find.byType(ListView), const Offset(0, -300));
    await t.pumpAndSettle();
    expect(opacity(t), 0);
    await t.drag(find.byType(ListView), const Offset(0, 100));
    await t.pumpAndSettle();
    expect(opacity(t), 1);
  });
}
