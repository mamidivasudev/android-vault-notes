import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vault_notes/widgets/category_chip_bar.dart';

void main() {
  testWidgets('3-dot menu on each category', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    String? done;
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CategoryChipBar(
            categories: const ['General', 'bank', 'A long category name here'],
            selectedCategory: 'General',
            onSelected: (c) => opened = c,
            onAddPressed: () {},
            chipKeys: const {},
            showFavoritesOnly: false,
            onFavoriteToggle: () {},
            itemCount: 3,
            actionsFor: (c) => [
              if (c != 'General') ...[
                CategoryAction(label: 'Edit', icon: Icons.edit, onTap: () => done = 'edit $c'),
                CategoryAction(label: 'Delete', icon: Icons.delete, color: Colors.red, onTap: () => done = 'delete $c'),
              ],
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.settings_rounded), findsNothing);
    await tester.tap(find.text('General'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.more_vert), findsNWidgets(2)); // none on General
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(done, 'delete bank');
    expect(opened, isNull);
    expect(find.text('All Categories'), findsNothing); // the list closed
    expect(tester.takeException(), isNull);
  });
}
