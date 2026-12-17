import 'dart:convert';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../models.dart';
import '../providers.dart';
import '../utils/grocery_catalog.dart';
import '../main_helpers.dart' show addGroceryList, groceryCategoryActions, manageGroceryListsDialog;
import '../utils/undo_helpers.dart';
import '../widgets/category_chip_bar.dart';
import '../widgets/top_toast.dart';
import '../widgets/voice_mic.dart';
import '../widgets/voice_note_grocery.dart';

const _infoBlue = Color(0xFF3B6FD8);
const _removeRed = Color(0xFFD9534F);
const _green = Color(0xFF16A34A);

/// Shopping list: one list grouped by category, quick add with catalog
/// suggestions, "Buy again" from history and a collapsible "Bought" section.
class GroceryView extends ConsumerStatefulWidget {
  const GroceryView({super.key});

  @override
  ConsumerState<GroceryView> createState() => _GroceryViewState();
}

const _flyDuration = Duration(milliseconds: 320);

/// "₹1,250" or "₹49.50".
String groceryRupees(double amount) => '₹${NumberFormat('#,##0.##').format(amount)}';

/// The list as a neat plain-text document, to-buy items first.
String groceryListText(List<GroceryItem> items, DateTime when) {
  const width = 36;
  final line = '-' * width;
  final out = StringBuffer()
    ..writeln('GROCERY LIST')
    ..writeln('Saved: ${DateFormat('dd MMM yyyy, h:mm a').format(when)}')
    ..writeln('=' * width);

  void section(String title, String mark, List<GroceryItem> list) {
    if (list.isEmpty) return;
    out
      ..writeln()
      ..writeln('$title (${list.length})')
      ..writeln(line);
    for (final i in list) {
      final name = '$mark ${i.name}';
      final details = [
        if (i.quantityLabel.isNotEmpty) i.quantityLabel,
        if (i.price != null) groceryRupees(i.price!),
      ].join('  ');
      out.writeln(details.isEmpty ? name : '${name.padRight(width - 10)}  $details');
    }
  }

  section('TO BUY', '[ ]', items.where((i) => !i.isPurchased).toList());
  final bought = items.where((i) => i.isPurchased).toList();
  section('BOUGHT', '[x]', bought);
  if (bought.any((i) => i.price != null)) {
    out
      ..writeln(line)
      ..writeln('TOTAL: ${groceryRupees(bought.fold<double>(0, (sum, i) => sum + (i.price ?? 0)))}');
  }
  return out.toString();
}

class _GroceryViewState extends ConsumerState<GroceryView> {
  final _input = TextEditingController();
  final Map<String, GlobalKey> _listChipKeys = {};
  bool _boughtTab = false; // false = To buy, true = Bought
  bool _boughtSectionExpanded = true;
  final _pages = PageController(keepPage: false);
  final Set<String> _flying = {}; // cards sliding over to the other tab
  final Set<String> _ticking = {}; // tick shown filled for a moment before the price popup
  final Set<String> _quickAddOpenCategories = {};
  bool _askingPrice = false;

  Future<void> _stepItemQuantity(GroceryItem item, double delta) async {
    final nextQty = stepQuantity(item.quantity.trim(), delta);
    await ref.read(groceryProvider.notifier).updateItem(item.copyWith(quantity: nextQty));
    HapticFeedback.selectionClick();
  }

  @override
  void dispose() {
    _pages.dispose();
    _input.dispose();
    super.dispose();
  }

  void _openQuickAddSheet() {
    _input.clear();
    String? selectedCategory;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF131D16) : Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheetContext) => Consumer(
        builder: (sheetContext, sheetRef, _) {
          final isDark = Theme.of(sheetContext).brightness == Brightness.dark;
          final lists = sheetRef.watch(groceryListsProvider);
          var viewing = sheetRef.watch(selectedGroceryListProvider);
          if (viewing != kAllGroceryLists && !lists.contains(viewing)) viewing = kAllGroceryLists;
          final everything = sheetRef.watch(groceryProvider);
          final items = viewing == kAllGroceryLists ? everything : everything.where((i) => i.listName == viewing).toList();
          final catalog = sheetRef.watch(groceryCatalogItemsProvider);
          final categories = kGroceryCategoryOrder.where((c) => catalog.any((i) => i.category == c)).toList();
          final hasText = _input.text.trim().isNotEmpty;

          final media = MediaQuery.of(sheetContext);
          final available = (media.size.height - media.viewInsets.bottom - media.viewPadding.top - 16).clamp(240.0, media.size.height);
          final sheetHeight = (media.size.height * 0.86).clamp(240.0, available);

          return Padding(
            padding: EdgeInsets.only(
              bottom: media.viewInsets.bottom + media.viewPadding.bottom + 8,
            ),
            child: SizedBox(
              height: sheetHeight,
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                    child: Row(
                      children: [
                        const Expanded(child: Text('Add to list', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
                        IconButton(
                          tooltip: 'Close',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: () => Navigator.pop(sheetContext),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _input,
                            autofocus: true,
                            textCapitalization: TextCapitalization.sentences,
                            textInputAction: TextInputAction.done,
                            onChanged: (_) => (sheetContext as Element).markNeedsBuild(),
                            onSubmitted: (_) => _addTyped(),
                            decoration: InputDecoration(
                              hintText: 'Search or add',
                              prefixIcon: const Icon(Icons.search, size: 20),
                              suffixIcon: !hasText
                                  ? null
                                  : IconButton(
                                      icon: const Icon(Icons.close, size: 18),
                                      onPressed: () {
                                        _input.clear();
                                        (sheetContext as Element).markNeedsBuild();
                                      },
                                    ),
                              filled: true,
                              fillColor: isDark ? const Color(0xFF152019) : const Color(0xFFF3F5F2),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(vertical: 11),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                            ),
                          ),
                        ),
                        if (hasText) ...[
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: _green,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                            ),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Add', style: TextStyle(fontWeight: FontWeight.w700)),
                            onPressed: _addTyped,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (categories.isNotEmpty)
                    SizedBox(
                      height: 42,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: const Text('All'),
                              selected: selectedCategory == null,
                              onSelected: (_) {
                                selectedCategory = null;
                                (sheetContext as Element).markNeedsBuild();
                              },
                            ),
                          ),
                          for (final c in categories)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(c),
                                selected: selectedCategory == c,
                                onSelected: (v) {
                                  selectedCategory = v ? c : null;
                                  (sheetContext as Element).markNeedsBuild();
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: _buildSuggestions(
                      items,
                      selectedCategory: selectedCategory,
                      onToggleCategory: () => (sheetContext as Element).markNeedsBuild(),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ── Adding ────────────────────────────────────────────────────────────────

  /// Quantity the user already typed ("tomato 1 kg" → "1 kg").
  String _typedQuantity() {
    final parsed = parseGroceryInput(_input.text);
    return [parsed.quantity, parsed.unit].where((p) => p.isNotEmpty).join(' ');
  }

  /// Adds the typed text. Items not found in the catalog can be saved to it.
  Future<void> _addTyped() async {
    final parsed = parseGroceryInput(_input.text);
    if (parsed.name.isEmpty) return;
    final match = findCatalogItem(ref.read(groceryCatalogItemsProvider), parsed.name);
    await _pickQuantityAndAdd(
      match?.name ?? _capitalise(parsed.name),
      category: match?.category ?? '',
      localName: match?.localName ?? '',
      offerSave: match == null,
    );
  }

  Future<void> _addCatalog(CatalogItem item) =>
      _pickQuantityAndAdd(item.name, category: item.category, localName: item.localName, offerSave: false);

  /// Asks for a free-text quantity, then adds the item.
  Future<void> _pickQuantityAndAdd(
    String name, {
    required String category,
    required String localName,
    required bool offerSave,
  }) async {
    final already = ref.read(groceryProvider).any((i) => !i.isPurchased && i.name.toLowerCase() == name.toLowerCase());
    if (already) {
      _input.clear();
      showGroceryToast(context, '$name is already on your list', icon: Icons.info, color: _infoBlue);
      return;
    }
    final answer = await askGroceryQuantity(
      context,
      name,
      initialQuantity: _typedQuantity(),
      localName: localName,
      category: category,
      offerSave: offerSave,
    );
    if (answer == null || !mounted) return;
    if (answer.saveToCatalog) {
      await ref.read(groceryCatalogProvider.notifier).addCustomItem(name, '', '', category: 'Other');
    }
    await _add(name, quantity: answer.quantity, category: category, localName: localName);
  }

  Future<void> _add(
    String name, {
    String quantity = '',
    String category = '',
    String localName = '',
  }) async {
    final result = await ref.read(groceryProvider.notifier).addItem(
          name,
          quantity: quantity,
          category: category,
          localName: localName,
        );
    if (!mounted) return;
    HapticFeedback.selectionClick();
    if (result == GroceryAddResult.added) {
      showGroceryAddedToast(context, quantity.isEmpty ? name : '$name · $quantity');
    }
    _input.clear();
    final message = switch (result) {
      GroceryAddResult.added => null, // the item appearing is feedback enough
      GroceryAddResult.alreadyOnList => '$name is already on your list',
      GroceryAddResult.movedBack => '$name moved back to your list',
      GroceryAddResult.ignored => null,
    };
    if (message != null) showGroceryToast(context, message, icon: Icons.info, color: _infoBlue);
  }

  static String _capitalise(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// Opens Browse products; leaves selection mode first so the list is
  /// back to normal on return.
  void _openBrowse() {
    ref.read(selectedGroceryProvider.notifier).clear();
    ref.read(isSelectionModeProvider.notifier).setState(false);
    Navigator.push(context, MaterialPageRoute(builder: (_) => const GroceryMasterListView()));
  }

  // ── List actions ──────────────────────────────────────────────────────────

  void _share(List<GroceryItem> items) {
    final toBuy = items.where((i) => !i.isPurchased).toList();
    if (toBuy.isEmpty) {
      showGroceryToast(context, 'Nothing to buy — the list is empty', icon: Icons.info, color: _infoBlue);
      return;
    }
    final buffer = StringBuffer('🛒 Shopping list (${toBuy.length})\n');
    buffer.writeln();
    for (final i in toBuy) {
      buffer.writeln('☐ ${i.name}${i.quantityLabel.isNotEmpty ? ' — ${i.quantityLabel}' : ''}');
    }
    Share.share(buffer.toString().trim());
  }

  /// Lets the user pick where to save the list as a neat .txt file.
  Future<void> _saveAsText(List<GroceryItem> items) async {
    if (items.isEmpty) {
      showGroceryToast(context, 'Nothing to save — the list is empty', icon: Icons.info, color: _infoBlue);
      return;
    }
    final now = DateTime.now();
    try {
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Save grocery list',
        fileName: 'Grocery_List_${DateFormat('yyyy-MM-dd').format(now)}.txt',
        type: FileType.custom,
        allowedExtensions: const ['txt'],
        bytes: Uint8List.fromList(utf8.encode(groceryListText(items, now))),
      );
      if (saved != null && mounted) showGroceryToast(context, 'List saved', icon: Icons.save_alt);
    } catch (e) {
      if (mounted) showGroceryToast(context, 'Could not save the list', icon: Icons.error, color: _removeRed);
    }
  }

  /// Yes / No question; runs [run] only on Yes.
  Future<void> _confirm(String title, String message, Future<void> Function() run) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(title.startsWith('Mark') ? 'Mark bought' : title.startsWith('Shop') ? 'Move' : 'Clear')),
        ],
      ),
    );
    if (ok == true && mounted) await run();
  }

  void _clearBought(List<GroceryItem> items) {
    final ids = items.where((i) => i.isPurchased).map((i) => i.id).toSet();
    if (ids.isEmpty) return;
    _confirm(
      'Clear bought items?',
      'Remove ${ids.length} bought item${ids.length == 1 ? '' : 's'} from the list?',
      () async => deleteGroceryWithUndo(context, ref, ids, confirm: false),
    );
  }

  void _onMenu(String value, List<GroceryItem> items) {
    switch (value) {
      case 'share':
        _share(items);
        break;
      case 'clearBought':
        _clearBought(items);
        break;
      case 'clearAll':
        if (items.isEmpty) return;
        _confirm(
          'Clear items list?',
          'Remove all ${items.length} item${items.length == 1 ? '' : 's'}?',
          () async => deleteGroceryWithUndo(context, ref, items.map((i) => i.id).toSet(), confirm: false),
        );
        break;
      case 'saveTxt':
        _saveAsText(items);
        break;
      case 'catalog':
        _openBrowse();
        break;
      case 'markAllBought':
        final toBuyIds = items.where((i) => !i.isPurchased).map((i) => i.id).toSet();
        if (toBuyIds.isEmpty) return;
        _confirm(
          'Mark all bought?',
          'Mark all ${toBuyIds.length} item${toBuyIds.length == 1 ? '' : 's'} as bought?',
          () async => ref.read(groceryProvider.notifier).markItemsBought(toBuyIds),
        );
        break;
      case 'toggleAskPrice':
        final next = !ref.read(askPriceOnBoughtProvider);
        ref.read(askPriceOnBoughtProvider.notifier).setEnabled(next);
        showGroceryToast(
          context,
          next ? 'Ask price when marking bought: ON' : 'Instant 1-tap check-off: ON',
          icon: Icons.currency_rupee_rounded,
          color: _green,
        );
        break;
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final lists = ref.watch(groceryListsProvider);
    var viewing = ref.watch(selectedGroceryListProvider);
    if (viewing != kAllGroceryLists && !lists.contains(viewing)) viewing = kAllGroceryLists;
    final everything = ref.watch(groceryProvider);
    // Only the category being viewed; "All" shows every item.
    final items = viewing == kAllGroceryLists ? everything : everything.where((i) => i.listName == viewing).toList();
    final toBuy = items.where((i) => !i.isPurchased).toList();
    final bought = items.where((i) => i.isPurchased).toList()
      ..sort((a, b) => (b.purchasedAt ?? b.createdAt).compareTo(a.purchasedAt ?? a.createdAt));
    final selecting = ref.watch(selectedGroceryProvider).isNotEmpty || ref.watch(isSelectionModeProvider);
    final showAdd = !selecting; // always there, except while ticking items

    return Stack(
      children: [
        Column(
          children: [
            // Own categories (Weekend, Pooja…) like Notes; "All" first.
            CategoryChipBar(
              showFavoriteButton: false,
              categories: [kAllGroceryLists, ...lists],
              selectedCategory: viewing,
              onSelected: (c) => ref.read(selectedGroceryListProvider.notifier).state = c,
              onAddPressed: () => addGroceryList(context, ref),
              onManagePressed: () => _openGrocerySettings(items, bought),
              actionsFor: (c) => groceryCategoryActions(context, ref, c),
              chipKeys: _listChipKeys,
              showFavoritesOnly: false,
              onFavoriteToggle: () {},
              itemCount: toBuy.length,
            ),
            _buildHeader(items, toBuy, bought),
            Expanded(
              child: _buildList(items, toBuy, bought),
            ),
          ],
        ),
        // "+" button opens the quick-add search sheet.
        if (showAdd)
          Positioned(
            right: 16,
            bottom: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Say several items at once.
                VoiceFab(heroTag: 'voice_grocery', onPressed: () => showVoiceGrocery(context)),
                const SizedBox(height: 12),
                FloatingActionButton(
                  heroTag: 'grocery_add_item',
                  tooltip: 'Add item',
                  elevation: 4,
                  backgroundColor: const Color(0xFF1D63D2),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  onPressed: _openQuickAddSheet,
                  child: const Icon(Icons.add, size: 30),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Thin progress bar; the counts are on the To buy / Bought tabs.
  Widget _buildHeader(List<GroceryItem> items, List<GroceryItem> toBuy, List<GroceryItem> bought) {
    if (items.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LinearProgressIndicator(
          value: bought.length / items.length,
          minHeight: 4,
          backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
          valueColor: const AlwaysStoppedAnimation(_green),
        ),
      ),
    );
  }

  void _openGrocerySettings(List<GroceryItem> items, List<GroceryItem> bought) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheetCtx) => Consumer(
        builder: (sheetCtx, sheetRef, _) {
          final askPrice = sheetRef.watch(askPriceOnBoughtProvider);
          final hasToBuy = items.any((i) => !i.isPurchased);
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Theme.of(sheetCtx).colorScheme.onSurface.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Icon(Icons.settings_rounded, color: _green),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text('Grocery settings', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () => Navigator.pop(sheetCtx),
                      ),
                    ],
                  ),
                  const Divider(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeTrackColor: _green,
                    title: const Text('Ask price when marking bought', style: TextStyle(fontWeight: FontWeight.w600)),
                    value: askPrice,
                    onChanged: (_) => _onMenu('toggleAskPrice', items),
                  ),
                  const Divider(height: 8),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.storefront_rounded, color: _green),
                    title: const Text('Browse products', style: TextStyle(fontWeight: FontWeight.w600)),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _openBrowse();
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.category_outlined, color: _green),
                    title: const Text('Manage categories', style: TextStyle(fontWeight: FontWeight.w600)),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      manageGroceryListsDialog(context, ref);
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.share_outlined, color: _green),
                    title: const Text('Share list', style: TextStyle(fontWeight: FontWeight.w600)),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _share(items);
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.save_alt, color: _green),
                    title: const Text('Save list', style: TextStyle(fontWeight: FontWeight.w600)),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _saveAsText(items);
                    },
                  ),
                  if (hasToBuy)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.done_all_rounded, color: _green),
                      title: const Text('Mark all bought', style: TextStyle(fontWeight: FontWeight.w600)),
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        _onMenu('markAllBought', items);
                      },
                    ),
                  if (bought.isNotEmpty)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.playlist_remove),
                      title: const Text('Clear bought', style: TextStyle(fontWeight: FontWeight.w600)),
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        _clearBought(items);
                      },
                    ),
                  if (items.isNotEmpty)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.delete_sweep_outlined, color: Colors.red),
                      title: const Text('Clear items list', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.red)),
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        _onMenu('clearAll', items);
                      },
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ── Suggestions while typing ──────────────────────────────────────────────

  Widget _buildSuggestions(List<GroceryItem> items, {String? selectedCategory, VoidCallback? onToggleCategory}) {
    final catalog = ref.watch(groceryCatalogItemsProvider);
    final parsed = parseGroceryInput(_input.text);
    final onList = {for (final i in items) i.name.toLowerCase(): i};

    if (parsed.name.isEmpty) {
      if (catalog.isEmpty) {
        return const Center(child: CircularProgressIndicator());
      }
      if (selectedCategory != null) {
        final catItems = catalog
            .where((i) => (i.category.isEmpty ? 'Other' : i.category) == selectedCategory)
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _SectionHeader(title: selectedCategory, count: catItems.length),
            for (final m in catItems)
              _SuggestionTile(
                item: m,
                existing: onList[m.name.toLowerCase()],
                onTap: () => _addCatalog(m),
                onRemove: (id) => ref.read(groceryProvider.notifier).deleteMultiple({id}),
              ),
          ],
        );
      }
      final byCategory = <String, List<CatalogItem>>{};
      for (final item in catalog) {
        final cat = item.category.isEmpty ? 'Other' : item.category;
        byCategory.putIfAbsent(cat, () => []).add(item);
      }
      final cats = byCategory.keys.toList()
        ..sort((a, b) => groceryCategoryRank(a).compareTo(groceryCategoryRank(b)));
      return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          for (final cat in cats) ...[
            _SectionHeader(
              title: cat,
              count: byCategory[cat]!.length,
            ),
            for (final m in byCategory[cat]!)
              _SuggestionTile(
                item: m,
                existing: onList[m.name.toLowerCase()],
                onTap: () => _addCatalog(m),
                onRemove: (id) => ref.read(groceryProvider.notifier).deleteMultiple({id}),
              ),
          ],
        ],
      );
    }

    var matches = searchCatalog(catalog, parsed.name);
    if (selectedCategory != null) {
      matches = matches.where((i) => (i.category.isEmpty ? 'Other' : i.category) == selectedCategory).toList();
    }
    final exact = matches.any((m) => m.name.toLowerCase() == parsed.name.toLowerCase());
    final typedLabel = [parsed.quantity, parsed.unit].where((p) => p.isNotEmpty).join(' ');

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (!exact)
          ListTile(
            leading: const CircleAvatar(backgroundColor: _green, child: Icon(Icons.add, color: Colors.white)),
            title: Text('Add "${_capitalise(parsed.name)}"', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(matches.isEmpty
                ? 'Not found — you can save it to your items for next time'
                : 'Add exactly what you typed'),
            onTap: _addTyped,
          ),
        for (final m in matches)
          _SuggestionTile(
            item: m,
            existing: onList[m.name.toLowerCase()],
            quantityHint: typedLabel.isNotEmpty ? typedLabel : null,
            onTap: () => _addCatalog(m),
            onRemove: (id) => ref.read(groceryProvider.notifier).deleteMultiple({id}),
          ),
        if (matches.isEmpty && catalog.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
      ],
    );
  }

  // ── The list ──────────────────────────────────────────────────────────────

  Widget _buildList(List<GroceryItem> items, List<GroceryItem> toBuy, List<GroceryItem> bought) {
    final selected = ref.watch(selectedGroceryProvider);
    final selecting = selected.isNotEmpty || ref.watch(isSelectionModeProvider);

    if (items.isEmpty) {
      _boughtTab = false; // the tabs are rebuilt on To buy next time
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 64),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.shopping_cart_outlined, size: 72, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.25)),
              const SizedBox(height: 12),
              const Text('Nothing on your list', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(
                'Tap + below to add items, or browse products.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6)),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                icon: const Icon(Icons.storefront_rounded),
                label: const Text('Browse products'),
                onPressed: () => _openBrowse(),
              ),
            ],
          ),
        ),
      );
    }

    Widget row(GroceryItem item) => _GroceryRow(
          key: ValueKey(item.id),
          item: item,
          selecting: selecting,
          selected: selected.contains(item.id),
          flying: _flying.contains(item.id),
          ticking: _ticking.contains(item.id),
          onToggle: () async {
            if (selecting) {
              ref.read(selectedGroceryProvider.notifier).toggle(item.id);
            } else {
              if (_flying.contains(item.id) || _askingPrice) return; // already on its way
              double? price;
              if (!item.isPurchased) {
                if (ref.read(askPriceOnBoughtProvider)) {
                  _askingPrice = true;
                  HapticFeedback.selectionClick();
                  setState(() => _ticking.add(item.id));
                  await Future.delayed(const Duration(milliseconds: 750));
                  if (!mounted) return;
                  final answer = await askGroceryPrice(context, item.name);
                  _askingPrice = false;
                  if (mounted) setState(() => _ticking.remove(item.id));
                  if (!mounted || answer == null) return; // Cancel: stays in To buy, tick empty again
                  price = answer.price;
                  setState(() => _flying.add(item.id));
                  await Future.delayed(_flyDuration);
                  if (!mounted) return;
                  setState(() => _flying.remove(item.id));
                } else {
                  HapticFeedback.selectionClick();
                  setState(() => _ticking.add(item.id));
                  await Future.delayed(const Duration(milliseconds: 750));
                  if (!mounted) return;
                  setState(() {
                    _ticking.remove(item.id);
                    _flying.add(item.id);
                  });
                  await Future.delayed(_flyDuration);
                  if (!mounted) return;
                  setState(() => _flying.remove(item.id));
                }
              } else {
                _askingPrice = true;
                final ok = await confirmYesNo(
                  context,
                  'Move to To buy?',
                  'Move ${item.name} back to To buy?${item.price != null ? ' Its price will be removed.' : ''}',
                );
                _askingPrice = false;
                if (!ok || !mounted) return;
              }
              HapticFeedback.lightImpact();
              final notifier = ref.read(groceryProvider.notifier);
              if (_boughtTab) {
                // Leaves the Bought list: let the card slide away first.
                _flying.add(item.id);
                setState(() {});
                Future.delayed(_flyDuration, () async {
                  await notifier.toggleItem(item.id, price: price);
                  if (mounted) setState(() => _flying.remove(item.id));
                });
              } else {
                // On To buy it stays, crossed out (or back to normal).
                await notifier.toggleItem(item.id, price: price);
                if (!mounted) return;
              }
              // Toast with UNDO, so a wrong tap is easy to put right.
              if (item.isPurchased) {
                final oldPrice = item.price;
                showTopToast(context, '${item.name} back on the list',
                    icon: Icons.undo,
                    color: _infoBlue,
                    actionLabel: 'UNDO',
                    onAction: () => notifier.toggleItem(item.id, price: oldPrice));
              } else {
                showTopToast(
                  context,
                  price == null ? '${item.name} moved to Bought' : '${item.name} moved to Bought · ${groceryRupees(price)}',
                  icon: Icons.check_circle,
                  color: _green,
                  actionLabel: 'UNDO',
                  onAction: () => notifier.toggleItem(item.id),
                );
              }
            }
          },
          onLongPress: () {
            if (!selecting) {
              ref.read(grocerySelectBoughtProvider.notifier).set(_boughtTab);
              ref.read(isSelectionModeProvider.notifier).setState(true);
              ref.read(selectedGroceryProvider.notifier).toggle(item.id);
            }
          },
          onEdit: () => showGroceryItemEditor(context, ref, item),
          onDelete: () => deleteGroceryWithUndo(context, ref, {item.id}),
          onStepQuantity: (delta) => _stepItemQuantity(item, delta),
          onAddPrice: () async {
            final answer = await askGroceryPrice(context, item.name);
            if (answer != null && answer.price != null) {
              await ref.read(groceryProvider.notifier).updateItem(item.copyWith(price: answer.price));
            }
          },
        );

    final muted = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const softGreen = Color(0xFFDCFCE7);
    const softGreenBorder = Color(0xFFBBF7D0);

    Widget toBuyPage() {
      if (toBuy.isEmpty) {
        return _EverythingBoughtCelebration(
          message: 'Everything is bought ✓',
          isDark: isDark,
        );
      }
      return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 88),
        children: [
          for (final item in toBuy) row(item),
        ],
      );
    }

    Widget boughtPage() {
      final showTotal = bought.any((i) => i.price != null);
      final total = bought.fold<double>(0, (sum, i) => sum + (i.price ?? 0));
      final actionBarBg = isDark ? const Color(0xFF14291B) : softGreen;
      final cardBg = isDark ? const Color(0xFF152019) : Colors.white;
      final border = isDark ? const Color(0xFF233629) : const Color(0xFFE5EAE4);

      return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 88),
        children: [
          if (bought.isNotEmpty && !selecting)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: actionBarBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: isDark ? const Color(0xFF234B2E) : softGreenBorder),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _confirm(
                          'Shop again?',
                          'Move all ${bought.length} bought item${bought.length == 1 ? '' : 's'} back to To buy?${showTotal ? ' Their prices will be removed.' : ''}',
                          () async {
                            final viewing = ref.read(selectedGroceryListProvider);
                            await ref.read(groceryProvider.notifier).uncheckAll(
                              listName: viewing == kAllGroceryLists ? null : viewing,
                            );
                            if (mounted) showGroceryToast(context, 'All items moved to To buy', icon: Icons.replay, color: _infoBlue);
                          },
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.replay_rounded, size: 17, color: _green),
                                  SizedBox(width: 5),
                                  Text('Shop again', style: TextStyle(fontWeight: FontWeight.w700, color: _green)),
                                ],
                              ),
                              Text(
                                'Move back to To buy',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Container(width: 1, height: 22, color: isDark ? const Color(0xFF234B2E) : softGreenBorder),
                    Expanded(
                      child: TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: _green, visualDensity: VisualDensity.compact),
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('Clear bought', style: TextStyle(fontWeight: FontWeight.w700)),
                        onPressed: () {
                          ref.read(grocerySelectBoughtProvider.notifier).set(true);
                          ref.read(isSelectionModeProvider.notifier).setState(true);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (showTotal)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                children: [
                  const Text('Total spent', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    decoration: BoxDecoration(
                      color: actionBarBg,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(groceryRupees(total), style: const TextStyle(color: _green, fontSize: 14, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ),
          if (bought.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(child: Text('Nothing bought yet', style: TextStyle(color: muted, fontWeight: FontWeight.w600))),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    InkWell(
                      onTap: () => setState(() => _boughtSectionExpanded = !_boughtSectionExpanded),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        color: actionBarBg,
                        child: Row(
                          children: [
                            const Icon(Icons.check_circle, color: _green, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Bought Items (${bought.length})',
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                              ),
                            ),
                            Icon(_boughtSectionExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down, size: 22),
                          ],
                        ),
                      ),
                    ),
                    if (_boughtSectionExpanded)
                      for (var i = 0; i < bought.length; i++) ...[
                        if (i > 0) Divider(height: 1, color: border),
                        row(bought[i]),
                      ],
                  ],
                ),
              ),
            ),
        ],
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: SegmentedButton<bool>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                  segments: [
                    ButtonSegment(value: false, label: _TabLabel(title: 'To buy', count: toBuy.length)),
                    ButtonSegment(value: true, label: _TabLabel(title: 'Bought', count: bought.length)),
                  ],
                  selected: {_boughtTab},
                  // The tab stays put while items are being ticked.
                  onSelectionChanged: selecting ? null : (v) {
                    setState(() => _boughtTab = v.first);
                    _pages.animateToPage(v.first ? 1 : 0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
                  },
                ),
              ),
            ],
          ),
        ),
        // Swipe left / right between To buy and Bought.
        Expanded(
          child: PageView(
            controller: _pages,
            physics: selecting ? const NeverScrollableScrollPhysics() : null,
            onPageChanged: (i) => setState(() => _boughtTab = i == 1),
            children: [
              toBuyPage(),
              boughtPage(),
            ],
          ),
        ),
      ],
    );
  }
}

/// Celebratory firecracker / confetti burst shown when every item is bought.
class _EverythingBoughtCelebration extends StatefulWidget {
  final String message;
  final bool isDark;
  final bool compact;
  const _EverythingBoughtCelebration({required this.message, required this.isDark, this.compact = false});

  @override
  State<_EverythingBoughtCelebration> createState() => _EverythingBoughtCelebrationState();
}

class _EverythingBoughtCelebrationState extends State<_EverythingBoughtCelebration> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..forward();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: widget.compact ? const EdgeInsets.symmetric(vertical: 8) : const EdgeInsets.only(bottom: 60),
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 220,
              height: widget.compact ? 170 : 220,
              child: AnimatedBuilder(
                animation: _ctrl,
                builder: (_, _) => CustomPaint(painter: _FirecrackerPainter(_ctrl.value)),
              ),
            ),
            ScaleTransition(
              scale: CurvedAnimation(parent: _ctrl, curve: const Interval(0.0, 0.45, curve: Curves.elasticOut)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: widget.isDark ? const Color(0xFF14291B) : const Color(0xFFDCFCE7),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.celebration_rounded, size: 32, color: _green),
                  ),
                  const SizedBox(height: 10),
                  Text(widget.message, style: const TextStyle(color: _green, fontWeight: FontWeight.w800, fontSize: 16)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FirecrackerPainter extends CustomPainter {
  final double t;
  _FirecrackerPainter(this.t);

  static const _colors = [
    Color(0xFF16A34A),
    Color(0xFFFACC15),
    Color(0xFFEF4444),
    Color(0xFF3B82F6),
    Color(0xFFF97316),
    Color(0xFFA855F7),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0 || t >= 1) return;
    final center = Offset(size.width / 2, size.height / 2 - 14);
    final ease = Curves.easeOutCubic.transform(t);
    final alpha = (1.0 - Curves.easeIn.transform(t)).clamp(0.0, 1.0);
    const count = 22;

    for (var i = 0; i < count; i++) {
      final angle = (2 * math.pi / count) * i + (i.isEven ? 0.12 : -0.08);
      final dist = (52 + (i % 3) * 26) * ease;
      final gravity = 18 * t * t;
      final pos = Offset(
        center.dx + math.cos(angle) * dist,
        center.dy + math.sin(angle) * dist + gravity,
      );
      final paint = Paint()..color = _colors[i % _colors.length].withValues(alpha: alpha);
      if (i % 3 == 0) {
        canvas.drawCircle(pos, 4.2 * (1 - 0.35 * t), paint);
      } else {
        canvas.save();
        canvas.translate(pos.dx, pos.dy);
        canvas.rotate(angle + t * 3);
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-4, -2, 8, 4), const Radius.circular(1.5)),
          paint,
        );
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_FirecrackerPainter old) => old.t != t;
}

/// Tab title with its count; the count flashes green and pops when it goes up.
class _TabLabel extends StatefulWidget {
  final String title;
  final int count;
  const _TabLabel({required this.title, required this.count});

  @override
  State<_TabLabel> createState() => _TabLabelState();
}

class _TabLabelState extends State<_TabLabel> with SingleTickerProviderStateMixin {
  late final AnimationController _flash = AnimationController(vsync: this, duration: const Duration(milliseconds: 800));
  late final Animation<double> _glow = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0).chain(CurveTween(curve: Curves.easeOutBack)), weight: 25),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 35),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0).chain(CurveTween(curve: Curves.easeIn)), weight: 40),
  ]).animate(_flash);

  @override
  void didUpdateWidget(_TabLabel old) {
    super.didUpdateWidget(old);
    if (widget.count > old.count) _flash.forward(from: 0);
  }

  @override
  void dispose() {
    _flash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.title),
        const SizedBox(width: 5),
        AnimatedBuilder(
          animation: _glow,
          builder: (context, _) {
            final t = _glow.value.clamp(0.0, 1.0);
            return Transform.scale(
              scale: 1 + 0.3 * _glow.value,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: _green.withValues(alpha: t),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${widget.count}',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: Color.lerp(DefaultTextStyle.of(context).style.color, Colors.white, t),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final int count;
  final bool? expanded; // null = not foldable
  final VoidCallback? onTap;
  const _SectionHeader({required this.title, required this.count, this.expanded, this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, expanded == null ? 14 : 12, 14, expanded == null ? 4 : 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${title.toUpperCase()}  ·  $count',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.8, color: color),
              ),
            ),
            if (expanded != null) Icon(expanded! ? Icons.expand_less : Icons.expand_more, size: 20, color: color),
          ],
        ),
      ),
    );
  }
}

class _GroceryRow extends StatelessWidget {
  final GroceryItem item;
  final bool selecting;
  final bool selected;
  final bool flying; // sliding over to the other tab
  final bool ticking; // tick shown filled while the price popup is coming
  final VoidCallback onToggle;
  final VoidCallback onLongPress;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onAddPrice;
  final void Function(double delta)? onStepQuantity;

  const _GroceryRow({
    super.key,
    required this.item,
    required this.selecting,
    required this.selected,
    this.flying = false,
    this.ticking = false,
    required this.onToggle,
    required this.onLongPress,
    required this.onEdit,
    required this.onDelete,
    this.onAddPrice,
    this.onStepQuantity,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final done = item.isPurchased != flying; // shows the new state as soon as it is tapped
    final muted = scheme.onSurface.withValues(alpha: 0.48);
    final border = selected
        ? _green
        : (isDark ? const Color(0xFF233629) : const Color(0xFFE5EAE4));
    const softGreen = Color(0xFFDCFCE7);

    final cardContent = InkWell(
      onTap: selecting ? onToggle : onEdit,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 5, 6, 5),
        child: Row(
          children: [
            if (selecting) Checkbox(value: selected, activeColor: _green, onChanged: (_) => onToggle()),
            GroceryItemThumb(
              emoji: groceryEmoji(item.name, item.category),
              category: item.category,
              size: 36,
              fontSize: 19,
              faded: done,
            ),
            Container(
              width: 1,
              height: 24,
              margin: const EdgeInsets.symmetric(horizontal: 7),
              color: scheme.outlineVariant.withValues(alpha: 0.55),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      decoration: done ? TextDecoration.lineThrough : null,
                      color: done ? muted : null,
                    ),
                  ),
                  if (item.localName.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(item.localName, style: TextStyle(fontSize: 11, color: muted), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                ],
              ),
            ),
            if (!selecting) ...[
              if (done) ...[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF17311F) : softGreen,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.check, size: 13, color: _green),
                          SizedBox(width: 3),
                          Text('Bought', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _green)),
                        ],
                      ),
                    ),
                    if (item.price != null) ...[
                      const SizedBox(height: 4),
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: onAddPrice,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: scheme.onSurface.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            groceryRupees(item.price!),
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ] else if (onAddPrice != null) ...[
                      const SizedBox(height: 4),
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: onAddPrice,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: scheme.onSurface.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Text(
                            '+ ₹',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _green),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.more_vert, size: 20, color: muted),
                  onSelected: (v) => v == 'back' ? onToggle() : onDelete(),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'back',
                      child: ListTile(leading: Icon(Icons.undo), title: Text('Move to To buy'), contentPadding: EdgeInsets.zero),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: ListTile(leading: Icon(Icons.delete_outline, color: Colors.red), title: Text('Delete'), contentPadding: EdgeInsets.zero),
                    ),
                  ],
                ),
              ] else ...[
                const SizedBox(width: 4),
                // Inline quantity stepper pill (- 1 +) or (+ qty)
                if (item.quantityLabel.isEmpty)
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: onEdit,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF17311F) : softGreen,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Text(
                        '+ qty',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _green),
                      ),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF17311F) : softGreen,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => onStepQuantity?.call(-1),
                          child: const Padding(
                            padding: EdgeInsets.all(3),
                            child: Icon(Icons.remove, size: 14, color: _green),
                          ),
                        ),
                        InkWell(
                          onTap: onEdit,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              item.quantityLabel,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => onStepQuantity?.call(1),
                          child: const Padding(
                            padding: EdgeInsets.all(3),
                            child: Icon(Icons.add, size: 14, color: _green),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(width: 2),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onToggle,
                  child: SizedBox(
                    width: 34,
                    height: 36,
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          color: done || ticking ? _green : Colors.transparent,
                          border: Border.all(
                            color: done || ticking ? _green : _green.withValues(alpha: 0.45),
                            width: 1.7,
                          ),
                        ),
                        child: Icon(
                          Icons.check,
                          size: 14,
                          color: done || ticking ? Colors.white : _green.withValues(alpha: 0.30),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );

    // Inside Bought Items card, rows sit flush; on To Buy, each item is an elevated card.
    final Widget rowWidget = item.isPurchased && !flying
        ? Material(
            color: selected ? _green.withValues(alpha: 0.1) : Colors.transparent,
            child: cardContent,
          )
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            child: Container(
              decoration: BoxDecoration(
                color: selected
                    ? _green.withValues(alpha: 0.10)
                    : (isDark ? const Color(0xFF152019) : Colors.white),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: border, width: selected ? 1.5 : 1),
                boxShadow: isDark
                    ? null
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.03),
                          blurRadius: 6,
                          offset: const Offset(0, 1),
                        ),
                      ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Material(color: Colors.transparent, child: cardContent),
            ),
          );

    // Bought is the tab on the right: to-buy cards leave rightwards, bought ones leftwards.
    return AnimatedSlide(
      offset: flying ? Offset(item.isPurchased ? -1.1 : 1.1, 0) : Offset.zero,
      duration: _flyDuration,
      curve: Curves.easeInCubic,
      child: rowWidget,
    );
  }
}

/// Category-tinted rounded square holding an item's emoji.
class GroceryItemThumb extends StatelessWidget {
  final String emoji;
  final String category;
  final double size;
  final double fontSize;
  final bool faded;

  const GroceryItemThumb({
    super.key,
    required this.emoji,
    this.category = '',
    this.size = 44,
    this.fontSize = 24,
    this.faded = false,
  });

  Color _tint(bool isDark) {
    final c = category.toLowerCase();
    if (c.contains('fruit')) return isDark ? const Color(0xFF2D2414) : const Color(0xFFFEF3C7);
    if (c.contains('dairy')) return isDark ? const Color(0xFF142433) : const Color(0xFFE0F2FE);
    if (c.contains('bakery')) return isDark ? const Color(0xFF2E2114) : const Color(0xFFFFEDD5);
    if (c.contains('spice') || c.contains('sweet')) return isDark ? const Color(0xFF2E1A1A) : const Color(0xFFFEE2E2);
    return isDark ? const Color(0xFF14291B) : const Color(0xFFECFDF5);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: _tint(isDark),
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: Opacity(
        opacity: faded ? 0.55 : 1.0,
        child: Text(emoji, style: TextStyle(fontSize: fontSize)),
      ),
    );
  }
}

class _SuggestionTile extends StatelessWidget {
  final CatalogItem item;
  final GroceryItem? existing;
  final String? quantityHint;
  final VoidCallback onTap;
  final void Function(String id) onRemove;
  final void Function(String action)? onMenu; // 'edit' / 'delete' (Browse products only)

  const _SuggestionTile({
    required this.item,
    required this.existing,
    required this.onTap,
    required this.onRemove,
    this.quantityHint,
    this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final onListToBuy = existing != null && !existing!.isPurchased;
    final menu = onMenu == null
        ? null
        : PopupMenuButton<String>(
            tooltip: 'More',
            padding: EdgeInsets.zero,
            icon: Icon(Icons.more_vert, size: 20, color: scheme.onSurface.withValues(alpha: 0.6)),
            onSelected: onMenu,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Edit'), contentPadding: EdgeInsets.zero)),
              PopupMenuItem(
                value: 'delete',
                child: ListTile(leading: Icon(Icons.delete_outline, color: Colors.red), title: Text('Delete'), contentPadding: EdgeInsets.zero),
              ),
            ],
          );
    return ListTile(
      dense: true,
      visualDensity: const VisualDensity(vertical: -3),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      minLeadingWidth: 36,
      leading: GroceryItemThumb(
        emoji: groceryEmoji(item.name, item.category),
        category: item.category,
        size: 36,
        fontSize: 20,
      ),
      title: Text(item.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      subtitle: item.localName.isEmpty
          ? null
          : Text(item.localName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
      trailing: onListToBuy
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.check_circle, color: _green, size: 20),
                if (existing!.quantityLabel.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  Text(
                    existing!.quantityLabel,
                    style: const TextStyle(color: _green, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ],
                IconButton(
                  tooltip: 'Remove from list',
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  icon: Icon(Icons.close, color: scheme.onSurface.withValues(alpha: 0.6)),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Remove item?'),
                        content: Text('Remove ${item.name} from your list?'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
                        ],
                      ),
                    );
                    if (ok != true) return;
                    onRemove(existing!.id);
                    if (context.mounted) {
                      showGroceryToast(context, '${item.name} removed', icon: Icons.remove_circle, color: _removeRed);
                    }
                  },
                ),
                ?menu,
              ],
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (quantityHint != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text(quantityHint!, style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700)),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(color: _green, borderRadius: BorderRadius.circular(14)),
                  child: const Text('Add', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                ),
                ?menu,
              ],
            ),
      onTap: onListToBuy ? null : onTap,
    );
  }
}

// ── Price dialog ────────────────────────────────────────────────────────────

/// "Mark Milk as bought?" with an optional price (number keypad).
/// Returns null for Cancel (the item stays in To buy); otherwise the item is
/// bought, with [price] null for "Skip price" or an empty box.
Future<({double? price})?> askGroceryPrice(BuildContext context, String name) {
  final controller = TextEditingController();
  return showDialog<({double? price})>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {
      void bought() => Navigator.pop(dialogContext, (price: double.tryParse(controller.text.trim())));
      return AlertDialog(
        title: Text('Mark "$name" as bought?'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => bought(),
          style: const TextStyle(fontSize: 20),
          decoration: const InputDecoration(
            labelText: 'Enter price (optional)',
            labelStyle: TextStyle(fontSize: 19),
            prefixText: '₹ ',
            prefixStyle: TextStyle(fontSize: 20),
            border: OutlineInputBorder(),
          ),
        ),
        actionsAlignment: MainAxisAlignment.spaceBetween,
        actions: [
          // Cancel really cancels: the item stays in To buy.
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, (price: null)), child: const Text('Skip price')),
              const SizedBox(width: 4),
              FilledButton.icon(icon: const Icon(Icons.check, size: 18), label: const Text('Bought'), onPressed: bought),
            ],
          ),
        ],
      );
    },
  );
}

// ── Quantity dialog ─────────────────────────────────────────────────────────

/// Small "how much?" box shown when an item is picked. The quantity is free
/// text ("1 kg", "2 packets", "dozen"…) and optional. When [offerSave] is
/// true (the item wasn't found in the catalog) it also asks whether to save
/// the item for quicker search next time. Returns null if cancelled.
Future<({String quantity, bool saveToCatalog})?> askGroceryQuantity(
  BuildContext context,
  String name, {
  String initialQuantity = '',
  String localName = '',
  String category = '',
  bool offerSave = false,
}) {
  final controller = TextEditingController(text: initialQuantity);
  var save = true;
  return showDialog<({String quantity, bool saveToCatalog})>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        void submit() => Navigator.pop(dialogContext, (quantity: controller.text.trim(), saveToCatalog: offerSave && save));
        return AlertDialog(
          scrollable: true, // fits above the keyboard (was overflowing)
          title: Text(name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Telugu · Hindi names, so the item is easy to recognise.
              if (localName.isNotEmpty) ...[
                Text(
                  localName,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(dialogContext).colorScheme.onSurface.withValues(alpha: 0.75),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              TextField(
                controller: controller,
                autofocus: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => submit(),
                decoration: const InputDecoration(
                  labelText: 'Quantity (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              QuantitySuggestionChips(controller: controller, category: category, onPicked: submit),
              if (offerSave) ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: save,
                  onChanged: (v) => setDialogState(() => save = v ?? false),
                  title: const Text('Save to my items'),
                  subtitle: const Text('New item — find it quickly next time'),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(onPressed: submit, child: const Text('Add')),
          ],
        );
      },
    ),
  );
}

// ── Edit sheet ──────────────────────────────────────────────────────────────

Future<void> showGroceryItemEditor(BuildContext context, WidgetRef ref, GroceryItem item) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _GroceryEditSheet(item: item),
  );
}

class _GroceryEditSheet extends ConsumerStatefulWidget {
  final GroceryItem item;
  const _GroceryEditSheet({required this.item});

  @override
  ConsumerState<_GroceryEditSheet> createState() => _GroceryEditSheetState();
}

class _GroceryEditSheetState extends ConsumerState<_GroceryEditSheet> {
  late final TextEditingController _name = TextEditingController(text: widget.item.name);
  // Quantity is one free-text box ("1 kg", "2 packets"); old quantity + unit are joined.
  late final TextEditingController _qty = TextEditingController(text: widget.item.quantityLabel);
  late String _list = widget.item.listName;
  late final TextEditingController _price = TextEditingController(
    text: widget.item.price == null ? '' : NumberFormat('0.##').format(widget.item.price),
  );

  @override
  void dispose() {
    _name.dispose();
    _qty.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    await ref.read(groceryProvider.notifier).updateItem(widget.item.copyWith(
          name: name,
          quantity: _qty.text.trim(),
          unit: '',
          price: widget.item.isPurchased ? double.tryParse(_price.text.trim()) : null,
          listName: _list,
        ));
    if (!mounted) return;
    showGroceryToast(context, '$name updated', icon: Icons.edit, color: _infoBlue);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(left: 20, right: 20, bottom: MediaQuery.viewInsetsOf(context).bottom + MediaQuery.viewPaddingOf(context).bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Edit item', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
              IconButton(
                tooltip: 'Close',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 20),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Item', border: OutlineInputBorder()),
          ),
          if (widget.item.localName.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text(widget.item.localName, style: TextStyle(color: scheme.onSurface.withValues(alpha: 0.6))),
            ),
          const SizedBox(height: 14),
          TextField(
            controller: _qty,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            decoration: const InputDecoration(
              labelText: 'Quantity (optional)',
              hintText: 'e.g. 1 kg, 2 packets, 1 dozen',
              border: OutlineInputBorder(),
            ),
          ),
          QuantitySuggestionChips(controller: _qty, category: widget.item.category),
          // Move to another grocery category.
          if (ref.watch(groceryListsProvider).isNotEmpty || widget.item.listName.isNotEmpty) ...[
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: _list,
              decoration: const InputDecoration(labelText: 'Category', border: OutlineInputBorder()),
              items: [
                const DropdownMenuItem(value: '', child: Text('No category')),
                for (final c in {...ref.watch(groceryListsProvider), if (widget.item.listName.isNotEmpty) widget.item.listName})
                  DropdownMenuItem(value: c, child: Text(c)),
              ],
              onChanged: (v) => setState(() => _list = v ?? ''),
            ),
          ],
          if (widget.item.isPurchased) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
              decoration: const InputDecoration(labelText: 'Price (optional)', prefixText: '₹ ', border: OutlineInputBorder()),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              TextButton.icon(
                icon: const Icon(Icons.delete_outline, color: Colors.red),
                label: const Text('Delete', style: TextStyle(color: Colors.red)),
                onPressed: () async {
                  final navigator = Navigator.of(context);
                  if (await deleteGroceryWithUndo(context, ref, {widget.item.id})) navigator.pop();
                },
              ),
              const Spacer(),
              FilledButton(onPressed: _save, child: const Text('Save')),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Catalog browser ─────────────────────────────────────────────────────────

class GroceryMasterListView extends ConsumerStatefulWidget {
  const GroceryMasterListView({super.key});

  @override
  ConsumerState<GroceryMasterListView> createState() => _GroceryMasterListViewState();
}

class _GroceryMasterListViewState extends ConsumerState<GroceryMasterListView> {
  final _searchController = TextEditingController();
  String? _category;
  final Set<String> _openCategories = {'Vegetables'};
  final Map<String, GlobalKey> _chipKeys = {};

  /// Picks a category (null = All) and brings its chip into view.
  void _selectCategory(String? category) {
    setState(() => _category = category);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _chipKeys[category ?? '']?.currentContext;
      if (chip != null && chip.mounted) {
        Scrollable.ensureVisible(chip, alignment: 0.5, duration: const Duration(milliseconds: 220));
      }
    });
  }

  /// Swipe left = next category, swipe right = previous one.
  void _swipeCategory(DragEndDetails details, List<String> categories) {
    final speed = details.primaryVelocity ?? 0;
    if (speed.abs() < 200) return;
    final order = <String?>[null, ...categories];
    final next = order.indexOf(_category) + (speed < 0 ? 1 : -1);
    if (next >= 0 && next < order.length) _selectCategory(order[next]);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _add(CatalogItem item) async {
    final answer = await askGroceryQuantity(context, item.name, localName: item.localName, category: item.category);
    if (answer == null) return;
    final result = await ref.read(groceryProvider.notifier).addItem(
          item.name,
          quantity: answer.quantity,
          category: item.category,
          localName: item.localName,
        );
    HapticFeedback.selectionClick();
    if (result == GroceryAddResult.added && mounted) {
      showGroceryAddedToast(context, answer.quantity.isEmpty ? item.name : '${item.name} · ${answer.quantity}');
    }
    // Only unusual cases need a bottom message.
    final message = switch (result) {
      GroceryAddResult.added => null,
      GroceryAddResult.alreadyOnList => '${item.name} is already on your list',
      GroceryAddResult.movedBack => '${item.name} moved back to your list',
      GroceryAddResult.ignored => null,
    };
    if (message == null || !mounted) return;
    showGroceryToast(context, message, icon: Icons.info, color: _infoBlue);
  }

  void _showAddItemDialog() => _showItemDialog();

  Future<bool> _yesNo(String title, String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(title.split(' ').first)),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _deleteProduct(CatalogItem item) async {
    if (!await _yesNo('Delete product?', 'Remove ${item.name} from Browse products? Items already on your list stay.')) return;
    await ref.read(groceryCatalogProvider.notifier).deleteItem(item.id);
    if (mounted) showGroceryToast(context, '${item.name} deleted', icon: Icons.delete, color: _removeRed);
  }

  Future<void> _resetCatalog() async {
    if (!await _yesNo(
      'Reset products?',
      'Go back to the original product list. Products you saved, edited or deleted will be undone. Your shopping list is not touched.',
    )) {
      return;
    }
    await ref.read(groceryCatalogProvider.notifier).resetCatalog();
    if (mounted) showGroceryToast(context, 'Products reset to default', icon: Icons.restart_alt, color: _infoBlue);
  }

  /// Add a new product, or edit [edit].
  void _showItemDialog({CatalogItem? edit}) {
    final enController = TextEditingController(text: edit?.name ?? _searchController.text.trim());
    final localController = TextEditingController(text: edit?.localName ?? '');
    final keywordsController = TextEditingController();
    var category = edit?.category ?? _category ?? 'Other';
    if (!kGroceryCategoryOrder.contains(category)) category = 'Other';
    var unit = edit?.defaultUnit ?? '';
    if (!kGroceryUnits.contains(unit)) unit = '';

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(edit == null ? 'New product' : 'Edit product'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: enController, decoration: const InputDecoration(labelText: 'Name (e.g. Rice)')),
                TextField(controller: localController, decoration: const InputDecoration(labelText: 'Local name (e.g. బియ్యం)')),
                TextField(controller: keywordsController, decoration: const InputDecoration(labelText: 'Other search words (comma separated)')),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: [for (final c in kGroceryCategoryOrder) DropdownMenuItem(value: c, child: Text(c))],
                  onChanged: (v) => setDialogState(() => category = v ?? 'Other'),
                ),
                DropdownButtonFormField<String>(
                  initialValue: unit,
                  decoration: const InputDecoration(labelText: 'Usual unit'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('None')),
                    for (final u in kGroceryUnits) DropdownMenuItem(value: u, child: Text(u)),
                  ],
                  onChanged: (v) => setDialogState(() => unit = v ?? ''),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final name = enController.text.trim();
                if (name.isEmpty) return;
                if (edit != null) {
                  ref.read(groceryCatalogProvider.notifier).editItem(
                        edit.id,
                        englishName: name,
                        localName: localController.text.trim(),
                        oldLocalName: edit.localName,
                        searchKeywords: keywordsController.text.trim(),
                        category: category,
                        unit: unit,
                      );
                  Navigator.pop(dialogContext);
                  showGroceryToast(context, '$name updated', icon: Icons.edit, color: _infoBlue);
                  return;
                }
                ref.read(groceryCatalogProvider.notifier).addCustomItem(
                      name,
                      localController.text.trim(),
                      keywordsController.text.trim(),
                      category: category,
                      unit: unit,
                    );
                Navigator.pop(dialogContext);
                showGroceryToast(context, '$name saved to products', icon: Icons.bookmark_added);
              },
              child: Text(edit == null ? 'Add' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(groceryCatalogItemsProvider);
    final loading = ref.watch(groceryCatalogProvider).isLoading;
    final onList = {for (final i in ref.watch(groceryProvider)) i.name.toLowerCase(): i};
    final query = _searchController.text.trim();

    var items = query.isEmpty ? catalog : searchCatalog(catalog, query, limit: 300);
    if (_category != null) items = items.where((i) => i.category == _category).toList();
    if (query.isEmpty) {
      items = [...items]..sort((a, b) {
          final byCat = groceryCategoryRank(a.category).compareTo(groceryCategoryRank(b.category));
          return byCat != 0 ? byCat : a.name.compareTo(b.name);
        });
    }
    final categories = kGroceryCategoryOrder.where((c) => catalog.any((i) => i.category == c)).toList();

    // Rows to show: a String is a category heading, a CatalogItem is a product.
    final foldable = query.isEmpty && _category == null;
    final counts = <String, int>{};
    for (final i in catalog) {
      counts[i.category] = (counts[i.category] ?? 0) + 1;
    }
    final rows = <Object>[];
    if (foldable) {
      String? previous;
      for (final item in items) {
        if (item.category != previous) rows.add(item.category);
        previous = item.category;
        if (_openCategories.contains(item.category)) rows.add(item);
      }
    } else {
      if (query.isEmpty && _category != null) rows.add(_category!);
      rows.addAll(items);
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Row(children: [Icon(Icons.storefront_rounded), SizedBox(width: 10), Text('Browse products')]),
        actions: [
          TextButton(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (v) {
              if (v == 'new') _showItemDialog();
              if (v == 'reset') _resetCatalog();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'new', child: ListTile(leading: Icon(Icons.add), title: Text('New product'), contentPadding: EdgeInsets.zero)),
              PopupMenuItem(
                value: 'reset',
                child: ListTile(leading: Icon(Icons.restart_alt), title: Text('Reset to default'), contentPadding: EdgeInsets.zero),
              ),
            ],
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(108),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search in English, తెలుగు or हिंदी…',
                    filled: true,
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchController.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close),
                            tooltip: 'Clear',
                            onPressed: () => setState(_searchController.clear),
                          ),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                  ),
                ),
              ),
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    Padding(
                      key: _chipKeys.putIfAbsent('', GlobalKey.new),
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(label: const Text('All'), selected: _category == null, onSelected: (_) => _selectCategory(null)),
                    ),
                    for (final c in categories)
                      Padding(
                        key: _chipKeys.putIfAbsent(c, GlobalKey.new),
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(c),
                          selected: _category == c,
                          onSelected: (v) => _selectCategory(v ? c : null),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      // Stop the list above the phone's nav buttons.
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragEnd: (d) => _swipeCategory(d, categories),
        child: SafeArea(top: false, child: loading && catalog.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('No items found.'),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.add),
                        label: const Text('Add it as a new product'),
                        onPressed: _showAddItemDialog,
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  key: ValueKey(_category ?? 'all'), // each category starts at the top
                  // Keep the last rows above the phone's nav buttons and the New item button.
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    if (row is String) {
                      return _SectionHeader(
                        title: row,
                        count: counts[row] ?? 0,
                        expanded: foldable ? _openCategories.contains(row) : null,
                        onTap: foldable
                            ? () => setState(() {
                                  if (!_openCategories.remove(row)) _openCategories.add(row);
                                })
                            : null,
                      );
                    }
                    final item = row as CatalogItem;
                    final existing = onList[item.name.toLowerCase()];
                    return _SuggestionTile(
                      item: item,
                      existing: existing,
                      onTap: () => _add(item),
                      onRemove: (id) => ref.read(groceryProvider.notifier).deleteMultiple({id}),
                      onMenu: (action) => action == 'edit' ? _showItemDialog(edit: item) : _deleteProduct(item),
                    );
                  },
                ))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddItemDialog,
        icon: const Icon(Icons.add),
        label: const Text('New item'),
      ),
    );
  }
}

// ── Toasts ──────────────────────────────────────────────────────────────────

/// Short "✓ item added" pill at the top of the screen.
void showGroceryAddedToast(BuildContext context, String label) =>
    showGroceryToast(context, '$label added');

/// Grocery feedback toast (see [showTopToast]).
void showGroceryToast(
  BuildContext context,
  String message, {
  IconData icon = Icons.check_circle,
  Color color = _green,
}) =>
    showTopToast(context, message, icon: icon, color: color);

// ── Quantity suggestion chips ───────────────────────────────────────────────

/// Tappable quantity suggestions under a quantity box; they follow what is
/// typed ("2" → 2 kg, 2 packets…). Tapping one fills the box.
class QuantitySuggestionChips extends StatelessWidget {
  final TextEditingController controller;
  final String category;
  final VoidCallback? onPicked; // runs after a chip fills the box

  const QuantitySuggestionChips({super.key, required this.controller, this.category = '', this.onPicked});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final typed = value.text.trim();
        final options = suggestQuantities(typed, category: category)
            .where((o) => o.toLowerCase() != typed.toLowerCase())
            .toList();
        if (options.isEmpty) return const SizedBox(height: 4);
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final o in options)
                ActionChip(
                  label: Text(o, style: const TextStyle(fontSize: 13)),
                  visualDensity: VisualDensity.compact,
                  backgroundColor: scheme.primary.withValues(alpha: 0.10),
                  side: BorderSide.none,
                  onPressed: () {
                    controller.value = TextEditingValue(
                      text: o,
                      selection: TextSelection.collapsed(offset: o.length),
                    );
                    onPicked?.call();
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}
