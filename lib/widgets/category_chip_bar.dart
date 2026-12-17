import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// One choice in a category's 3-dot menu.
class CategoryAction {
  final String label;
  final IconData icon;
  final Color? color;
  final VoidCallback onTap;

  const CategoryAction({required this.label, required this.icon, this.color, required this.onTap});
}

class CategoryChipBar extends StatelessWidget {
  final List<String> categories;
  final String selectedCategory;
  final Function(String) onSelected;
  final Function(String)? onLongPress;
  final VoidCallback onAddPressed;
  /// Shows a settings icon (Grocery settings); none when null.
  final VoidCallback? onManagePressed;
  /// Choices for a category's 3-dot menu in the list; no menu when empty.
  final List<CategoryAction> Function(String category)? actionsFor;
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

  const CategoryChipBar({
    super.key,
    required this.categories,
    required this.selectedCategory,
    required this.onSelected,
    this.onLongPress,
    required this.onAddPressed,
    this.onManagePressed,
    this.actionsFor,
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
  });

  Widget _menu(BuildContext sheetContext, List<CategoryAction> actions, Color color) => SizedBox(
        width: 36,
        height: 32,
        child: PopupMenuButton<CategoryAction>(
          icon: Icon(Icons.more_vert, size: 18, color: color),
          padding: EdgeInsets.zero,
          tooltip: 'Options',
          onSelected: (action) {
            Navigator.pop(sheetContext); // the list behind would show the old names
            action.onTap();
          },
          itemBuilder: (_) => [
            for (final a in actions)
              PopupMenuItem(
                value: a,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(a.icon, size: 20, color: a.color),
                    const SizedBox(width: 12),
                    Text(a.label, style: TextStyle(fontSize: 14, color: a.color == Colors.red ? Colors.red : null)),
                  ],
                ),
              ),
          ],
        ),
      );

  void _showAllCategories(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final containerBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Container(
        height: MediaQuery.of(context).size.height * 0.7,
        decoration: BoxDecoration(
          color: containerBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        ),
        // SafeArea of the sheet itself: the last row stays above the phone's nav buttons.
        child: SafeArea(
          top: false,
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
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'All Categories',
                        style: GoogleFonts.lexend(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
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
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  childAspectRatio: 2.2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                itemCount: categories.length,
                itemBuilder: (context, index) {
                  final cat = categories[index];
                  final isSelected = cat == selectedCategory;
                  final actions = actionsFor?.call(cat) ?? const <CategoryAction>[];
                  final menuColor = isSelected ? Colors.white : (isDark ? Colors.white70 : Colors.grey.shade700);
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
                      padding: EdgeInsets.only(left: 12, right: actions.isEmpty ? 12 : 2),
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
                      alignment: Alignment.center,
                      child: Row(
                              children: [
                                // Same room on the left, so the name stays in the middle.
                                if (actions.isNotEmpty) const SizedBox(width: 26),
                                Expanded(
                                  child: Text(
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
                                if (actions.isNotEmpty) _menu(sheetContext, actions, menuColor),
                              ],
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
            if (onManagePressed != null || trailingActions != null) const SizedBox(width: 6),
            if (onManagePressed != null || trailingActions != null) Container(
              width: 1,
              height: compact ? 20 : 24,
              color: dividerColor,
            ),
            if (onManagePressed != null) IconButton(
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
