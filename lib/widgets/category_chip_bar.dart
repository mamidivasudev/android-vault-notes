import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class CategoryChipBar extends StatelessWidget {
  final List<String> categories;
  final String selectedCategory;
  final Function(String) onSelected;
  final Function(String)? onLongPress;
  final VoidCallback onAddPressed;
  final VoidCallback onManagePressed;
  final Map<String, GlobalKey> chipKeys;

  final bool showFavoritesOnly;
  final VoidCallback onFavoriteToggle;
  final int itemCount;
  final bool showGroupByDateToggle;
  final bool groupByDateEnabled;
  final VoidCallback? onGroupByDateToggle;
  final bool showPreviewsEnabled;
  final VoidCallback? onPreviewsToggle;
  final List<Widget>? trailingActions;
  /// Shorter bar, smaller text and tighter icons (used by Expenses).
  final bool compact;
  final bool showFavoriteButton;
  final String? focusedCategory;
  final ValueChanged<String>? onFocusChanged;

  const CategoryChipBar({
    super.key,
    required this.categories,
    required this.selectedCategory,
    required this.onSelected,
    this.onLongPress,
    required this.onAddPressed,
    required this.onManagePressed,
    required this.chipKeys,
    required this.showFavoritesOnly,
    required this.onFavoriteToggle,
    required this.itemCount,
    this.showGroupByDateToggle = false,
    this.groupByDateEnabled = false,
    this.onGroupByDateToggle,
    this.showPreviewsEnabled = false,
    this.onPreviewsToggle,
    this.trailingActions,
    this.compact = false,
    this.showFavoriteButton = true,
    this.focusedCategory,
    this.onFocusChanged,
  });

  void _showAllCategories(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final containerBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);

    String? localFocused = focusedCategory;
    final hasFocusSupport = onFocusChanged != null;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => Container(
        height: MediaQuery.of(context).size.height * 0.7,
        decoration: BoxDecoration(
          color: containerBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'All Categories',
                    style: GoogleFonts.lexend(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Add a new category straight from here.
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: isDark ? 0.25 : 0.12),
                          foregroundColor: Theme.of(context).colorScheme.primary,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          visualDensity: VisualDensity.compact,
                          shape: const StadiumBorder(),
                        ),
                        icon: const Icon(Icons.add_rounded, size: 20),
                        label: const Text('Add category', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          onAddPressed();
                        },
                      ),
                      const SizedBox(width: 8),
                      Container(
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white10 : Colors.grey[100],
                          shape: BoxShape.circle,
                        ),
                        child: IconButton(
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: () => Navigator.pop(sheetContext),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: GridView.builder(
                // Last row stays above the phone's nav buttons.
                padding: EdgeInsets.fromLTRB(20, 18, 20, 24 + MediaQuery.viewPaddingOf(context).bottom),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  childAspectRatio: hasFocusSupport ? 2.05 : 2.2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                itemCount: categories.length,
                itemBuilder: (context, index) {
                  final cat = categories[index];
                  final isSelected = cat == selectedCategory;
                  final isFocused = cat == localFocused;
                  return InkWell(
                    onTap: () {
                      onSelected(cat);
                      Navigator.pop(sheetContext);
                    },
                    onLongPress: onLongPress != null ? () {
                      Navigator.pop(sheetContext); // Close bottom sheet first
                      onLongPress!(cat);
                    } : null,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: hasFocusSupport ? 8 : 0,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected ? Theme.of(context).colorScheme.primary : cardBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected ? Theme.of(context).colorScheme.primary : borderColor,
                          width: 1.5,
                        ),
                        boxShadow: isSelected ? [
                          BoxShadow(
                            color: Theme.of(context).colorScheme.primary.withOpacity(0.3),
                            blurRadius: 8,
                            offset: const Offset(0, 4),
                          )
                        ] : null,
                      ),
                      alignment: hasFocusSupport ? Alignment.centerLeft : Alignment.center,
                      child: hasFocusSupport
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      cat,
                                      textAlign: TextAlign.left,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: isSelected ? Colors.white : (isDark ? Colors.white : Colors.black87),
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        height: 1.15,
                                      ),
                                    ),
                                  ),
                                ),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    if (!isFocused) {
                                      setSheetState(() => localFocused = cat);
                                      onFocusChanged!(cat);
                                    } else {
                                      ScaffoldMessenger.of(context).clearSnackBars();
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('One category must always stay in focus'),
                                          duration: Duration(seconds: 2),
                                          behavior: SnackBarBehavior.floating,
                                        ),
                                      );
                                    }
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 4, bottom: 2),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              isFocused ? Icons.gps_fixed : Icons.gps_not_fixed,
                                              size: 12,
                                              color: isFocused
                                                  ? (isSelected ? Colors.greenAccent : const Color(0xFF10B981))
                                                  : (isSelected ? Colors.white70 : Colors.grey),
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              'Focus',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: isFocused ? FontWeight.w700 : FontWeight.w500,
                                                color: isFocused
                                                    ? (isSelected ? Colors.greenAccent : const Color(0xFF10B981))
                                                    : (isSelected ? Colors.white70 : Colors.grey),
                                              ),
                                            ),
                                          ],
                                        ),
                                        AnimatedContainer(
                                          duration: const Duration(milliseconds: 180),
                                          width: 34,
                                          height: 18,
                                          padding: const EdgeInsets.all(2),
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(10),
                                            color: isFocused
                                                ? const Color(0xFF10B981)
                                                : (isSelected
                                                    ? Colors.white24
                                                    : (isDark ? Colors.white24 : Colors.grey.shade300)),
                                          ),
                                          child: AnimatedAlign(
                                            duration: const Duration(milliseconds: 180),
                                            alignment: isFocused ? Alignment.centerRight : Alignment.centerLeft,
                                            child: Container(
                                              width: 14,
                                              height: 14,
                                              decoration: const BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : Text(
                              cat,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isSelected ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                                fontSize: 14,
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                              ),
                            ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final containerBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final primaryColor = Theme.of(context).colorScheme.primary;
    final dividerColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final iconSize = compact ? 19.0 : 22.0;
    // Compact icon buttons take less room so the category name has more space.
    final tight = compact ? const BoxConstraints(minWidth: 34, minHeight: 34) : null;
    final density = compact ? VisualDensity.compact : null;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 4 : 8, horizontal: 8),
      child: Container(
        height: compact ? 44 : 56,
        decoration: BoxDecoration(
          color: containerBg,
          borderRadius: BorderRadius.circular(compact ? 12 : 16),
          border: Border.all(color: primaryColor.withOpacity(isDark ? 0.35 : 0.25), width: compact ? 1.2 : 1.5),
          boxShadow: [
            BoxShadow(
              color: primaryColor.withOpacity(isDark ? 0.06 : 0.08),
              blurRadius: 16,
              spreadRadius: 1,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            SizedBox(width: compact ? 8 : 12),
            Expanded(
              child: InkWell(
                onTap: () => _showAllCategories(context),
                onLongPress: onLongPress != null ? () => onLongPress!(selectedCategory) : null,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          selectedCategory,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.lexend(
                            fontSize: compact ? 14 : 16,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ),
                      Icon(Icons.keyboard_arrow_down_rounded, color: isDark ? Colors.white60 : Colors.grey, size: 20),
                    ],
                  ),
                ),
              ),
            ),
            Text(
              '$itemCount',
              style: GoogleFonts.lexend(
                fontSize: compact ? 12 : 14,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white70 : Colors.grey[600],
              ),
            ),
            if (showFavoriteButton) IconButton(
              icon: Icon(
                showFavoritesOnly ? Icons.favorite : Icons.favorite_border,
                color: Colors.redAccent,
                size: iconSize,
              ),
              onPressed: onFavoriteToggle,
              tooltip: 'Show Favorites Only',
              splashRadius: 24,
              constraints: tight,
              visualDensity: density,
            ),
            if (onPreviewsToggle != null)
              IconButton(
                icon: Icon(
                  showPreviewsEnabled ? Icons.image : Icons.image_outlined,
                  color: showPreviewsEnabled ? primaryColor : (isDark ? Colors.white60 : Colors.grey.shade600),
                  size: iconSize,
                ),
                onPressed: onPreviewsToggle,
                tooltip: showPreviewsEnabled ? 'Hide Previews' : 'Show Previews',
                splashRadius: 24,
              constraints: tight,
              visualDensity: density,
              ),
            if (showGroupByDateToggle && onGroupByDateToggle != null)
              IconButton(
                icon: Icon(
                  groupByDateEnabled ? Icons.visibility : Icons.visibility_off_outlined,
                  color: groupByDateEnabled ? primaryColor : (isDark ? Colors.white60 : Colors.grey.shade600),
                  size: iconSize,
                ),
                onPressed: onGroupByDateToggle,
                tooltip: groupByDateEnabled ? 'Show flat list' : 'Group by date',
                splashRadius: 24,
              constraints: tight,
              visualDensity: density,
              ),
            const SizedBox(width: 6),
            Container(
              width: 1,
              height: compact ? 20 : 24,
              color: dividerColor,
            ),
            IconButton(
              icon: Icon(Icons.settings_rounded, color: primaryColor, size: iconSize),
              onPressed: onManagePressed,
              tooltip: 'Manage Categories',
              splashRadius: 24,
              constraints: tight,
              visualDensity: density,
            ),
            if (trailingActions != null) ...trailingActions!,
            SizedBox(width: compact ? 4 : 8),
          ],
        ),
      ),
    );
  }
}
