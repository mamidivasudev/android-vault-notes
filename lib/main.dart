import 'widgets/one_hand.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
// import 'package:flutter_animate/flutter_animate.dart'; // for the hidden "Vasu ❤️ Likki" heart
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'models.dart';
import 'providers.dart';
import 'notification_service.dart';
import 'views/notes_view.dart';
import 'extras/medicines_view.dart';
import 'extras/extras_models.dart' show JournalEntry;
import 'extras/extras_store.dart';
import 'widgets/scroll_nav_bar.dart';
import 'widgets/voice_expense_sheet.dart';
import 'widgets/voice_mic.dart';
import 'widgets/voice_note_grocery.dart';
import 'widgets/reminders_sheet.dart';
import 'extras/dates_view.dart';
import 'extras/journal_view.dart';
import 'views/expenses_view.dart';
import 'views/links_view.dart';
import 'views/tables_view.dart';
import 'views/recycle_bin_view.dart';
import 'views/note_editor.dart';
import 'views/bills_view.dart';
import 'views/mileage_view.dart';
import 'views/grocery_view.dart';
import 'main_helpers.dart';
import 'utils/undo_helpers.dart';
import 'dialogs/link_dialog.dart';
import 'dialogs/expense_dialog.dart';
import 'dialogs/bill_dialog.dart';
import 'profiles/providers/theme_provider.dart';
import 'profiles/ui/theme/app_theme.dart';
import 'package:provider/provider.dart' as doc_provider;
import 'docs_feature/services/local_storage_service.dart' as doc_storage;
import 'docs_feature/providers/document_provider.dart';
import 'docs_feature/services/docs_vault_backup.dart';
import 'docs_feature/screens/home_screen.dart';
import 'docs_feature/services/auth_service.dart';
import 'widgets/hide_on_scroll.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Fonts are bundled in assets/fonts, so nothing is downloaded.
  GoogleFonts.config.allowRuntimeFetching = false;
  await NotificationService().init();
  await doc_storage.LocalStorageService.init();
  // Docs come back from the vault folder after a reinstall.
  await DocsVaultBackup.restoreIfEmpty();
  await DocsVaultBackup.ensureCopyExists();
  runApp(
    doc_provider.MultiProvider(
      providers: [
        doc_provider.ChangeNotifierProvider(create: (_) => DocumentProvider()),
      ],
      child: const ProviderScope(child: MyNotesApp()),
    ),
  );
}

class MyNotesApp extends ConsumerWidget {
  const MyNotesApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      title: 'My Notes',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme.copyWith(
        textTheme: GoogleFonts.lexendTextTheme(AppTheme.lightTheme.textTheme),
      ),
      darkTheme: AppTheme.darkTheme.copyWith(
        textTheme: GoogleFonts.lexendTextTheme(AppTheme.darkTheme.textTheme),
      ),
      themeMode: themeMode,
      home: const MainScreen(),
      
    );
  }
}

class MainScreen extends ConsumerStatefulWidget {
  const MainScreen({super.key});

  @override
  ConsumerState<MainScreen> createState() => _MainScreenState();
}

class AppTab {
  final String id;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final int stateIndex;

  const AppTab(this.id, this.label, this.icon, this.selectedIcon, this.stateIndex);
}

const allTabs = [
  AppTab('notes', 'Notes', Icons.notes_outlined, Icons.notes, 0),
  AppTab('expenses', 'Expenses', Icons.wallet_outlined, Icons.wallet, 1),
  AppTab('links', 'Links', Icons.link_outlined, Icons.link, 2),
  AppTab('tables', 'Tables', Icons.table_chart_outlined, Icons.table_chart, 3),
  AppTab('bills', 'Bills', Icons.receipt_long_outlined, Icons.receipt_long, 7),
  AppTab('docs', 'Docs', Icons.folder_outlined, Icons.folder, 8),
  AppTab('mileage', 'Mileage', Icons.two_wheeler_outlined, Icons.two_wheeler, 9),
  AppTab('grocery', 'Grocery', Icons.shopping_cart_outlined, Icons.shopping_cart, 10),
  // Optional tabs, off until switched on in tab settings.
  AppTab('medicines', 'Medicines', Icons.medication_outlined, Icons.medication, 11),
  AppTab('dates', 'Dates', Icons.event_outlined, Icons.event, 13),
  AppTab('journal', 'Diary', Icons.menu_book_outlined, Icons.menu_book, 14),
];

class _MainScreenState extends ConsumerState<MainScreen> with TickerProviderStateMixin {
  int _currentIndex = 0;
  late PageController _pageController;
  late AnimationController _syncAnimationController;
  bool _isSyncing = false;
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  late StreamSubscription _intentDataStreamSubscription;
  bool _isAppUnlocked = false;
  bool _hasPurgedTrash = false;
  int? _lastSyncMs;
  int? _lastBackupMs;
  bool _pendingBackup = false;

  String _formatShortTimestamp(int? ms) {
    if (ms == null) return 'Never';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    return DateFormat('d MMM yyyy, h:mm a').format(dt);
  }


  void _triggerAppLaunchUnlock() {
    verifyPasscode(context, ref, onSuccess: () {
      setState(() {
        _isAppUnlocked = true;
      });
    });
  }

  void _loadAppLockState() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool('biometric_app_lock_enabled') ?? false;
    final lastSync = prefs.getInt('last_sync_timestamp_ms');
    final lastBackup = prefs.getInt('last_backup_timestamp_ms');
    if (mounted) {
      setState(() {
        _lastSyncMs = lastSync;
        _lastBackupMs = lastBackup;
      });
    }
    if (!enabled) {
      setState(() {
        _isAppUnlocked = true;
      });
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 250), () {
        if (mounted) {
          _triggerAppLaunchUnlock();
        }
      });
    });
  }

  Future<void> _checkBackupReminder() async {
    final path = ref.read(vaultPathProvider).value;
    if (path == null || path.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final lastSyncMs = prefs.getInt('last_sync_timestamp_ms');
    final now = DateTime.now();
    
    bool shouldWarn = false;
    int daysSince = 7;
    
    if (lastSyncMs == null) {
      shouldWarn = true;
    } else {
      final lastSync = DateTime.fromMillisecondsSinceEpoch(lastSyncMs);
      daysSince = now.difference(lastSync).inDays;
      if (daysSince >= 7) {
        shouldWarn = true;
      }
    }
    
    if (shouldWarn && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.cloud_off, color: Colors.white, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  lastSyncMs == null
                      ? 'No backup performed yet. Sync now to keep your data safe.'
                      : 'No backup in $daysSince days. Sync now to keep your data safe.',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
          backgroundColor: const Color(0xFFB45309),
          duration: const Duration(seconds: 6),
          // Snackbars with a button stay open forever by default; close after
          // the duration and offer an X to close at once.
          persist: false,
          showCloseIcon: true,
          action: SnackBarAction(
            label: 'Sync',
            textColor: Colors.white,
            onPressed: () => verifyPasscode(context, ref, onSuccess: _handleSyncAnimation),
          ),
        ),
      );
    }
  }

  final _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _currentIndex);
    _syncAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );
    
    // For sharing or opening links from outside the app while the app is in memory
    _intentDataStreamSubscription = ReceiveSharingIntent.instance.getMediaStream().listen((value) {
      if (value.isNotEmpty) {
        // In newer versions, text/urls are also returned in the media stream
        _handleSharedText(value.first.path);
      }
    }, onError: (err) => print("getMediaStream error: $err"));

    // For sharing or opening links from outside the app while the app is closed
    ReceiveSharingIntent.instance.getInitialMedia().then((value) {
      if (value.isNotEmpty) {
        _handleSharedText(value.first.path);
        ReceiveSharingIntent.instance.reset(); // Clear the initial intent
      }
    });


    WidgetsBinding.instance.addPostFrameCallback((_) => _checkBackupReminder());

    _loadAppLockState();

    // Route notification actions (Done / Snooze) through the provider while the
    // app is running, so the in-memory list and the file never disagree.
    NotificationService.foregroundActionHandler = _handleReminderAction;
  }

  Future<void> _handleReminderAction(String actionId, String reminderId) async {
    final notifier = ref.read(remindersProvider.notifier);
    await notifier.ready;
    final matches = ref.read(remindersProvider).where((r) => r.id == reminderId);
    if (matches.isEmpty) return;
    final reminder = matches.first;
    if (actionId == 'action_done') {
      // updateReminder rolls repeating reminders forward automatically.
      await notifier.updateReminder(reminder.copyWith(isDismissed: true));
    } else if (actionId == 'action_snooze_1h' || actionId == 'action_snooze_1d') {
      await notifier.updateReminder(reminder.copyWith(
        dateTime: DateTime.now().add(actionId == 'action_snooze_1h' ? const Duration(hours: 1) : const Duration(days: 1)),
        isDismissed: false,
        referenceDate: reminder.referenceDate ?? reminder.dateTime, // series keeps its schedule
      ));
    }
  }

  void _handleSharedText(String text) {
    String category = 'General';
    final lowerText = text.toLowerCase();
    if (lowerText.contains('youtube.com') || lowerText.contains('youtu.be')) {
      category = 'YouTube';
    } else if (lowerText.contains('instagram.com')) {
      category = 'Instagram';
    } else if (lowerText.contains('facebook.com') || lowerText.contains('twitter.com') || lowerText.contains('x.com')) {
      category = 'Social';
    } else if (lowerText.contains('maps.google.com') || lowerText.contains('goo.gl/maps')) {
      category = 'Maps';
    }

    // Try to extract URL and title from the shared text
    final urlRegex = RegExp(r'(https?://[^\s]+)');
    final match = urlRegex.firstMatch(text);
    String title = 'Shared Link';
    String url = text;
    if (match != null) {
      url = match.group(0) ?? text;
      String remaining = text.replaceFirst(url, '').trim();
      // Clean up common noise and symbols from the remaining text
      remaining = remaining.replaceAll(RegExp(r'^[\s\-:|]+|[\s\-:|]+$'), '').trim();
      if (remaining.isNotEmpty) {
        title = remaining;
      }
    }

    setState(() => _currentIndex = 2);
    showDialog(
      context: context,
      useRootNavigator: true,
      builder: (context) => LinkDialog(
        initialTitle: title,
        initialUrl: url,
        initialCategory: category,
        isSharing: true,
      ),
    );
  }

  // _checkVaultStatus is replaced by the Setup Screen in build()

  @override
  void dispose() {
    _pageController.dispose();
    _syncAnimationController.dispose();
    _searchController.dispose();
    _intentDataStreamSubscription.cancel();
    if (NotificationService.foregroundActionHandler == _handleReminderAction) {
      NotificationService.foregroundActionHandler = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(localSyncingProvider, (previous, next) {
      if (next) {
        if (!_isSyncing && mounted) {
          setState(() => _isSyncing = true);
          _syncAnimationController.repeat();
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Syncing...'),
              duration: Duration(milliseconds: 800),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } else {
        if (_isSyncing && mounted) {
          setState(() => _isSyncing = false);
          _syncAnimationController.stop();
          _syncAnimationController.reset();
        }
      }
    });

    ref.listen<SyncStatus>(syncProvider, (previous, next) {
      if (next == SyncStatus.syncing) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Syncing with Google Drive...'), duration: Duration(seconds: 10)),
        );
      } else if (next == SyncStatus.success) {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final wasBackup = _pendingBackup;
        _pendingBackup = false;
        SharedPreferences.getInstance().then((prefs) {
          prefs.setInt('last_sync_timestamp_ms', nowMs);
          if (wasBackup) prefs.setInt('last_backup_timestamp_ms', nowMs);
        });
        if (mounted) {
          setState(() {
            _lastSyncMs = nowMs;
            if (wasBackup) _lastBackupMs = nowMs;
          });
        }
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ref.read(syncProvider.notifier).lastMessage ?? 'Sync successful!'), backgroundColor: Colors.green),
        );
      } else if (next == SyncStatus.error) {
        final detail = ref.read(syncProvider.notifier).lastMessage;
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sync failed. ${detail ?? 'Please check connection or configuration.'}'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 6),
          ),
        );
      } else if (next == SyncStatus.idle && previous == SyncStatus.syncing) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sync canceled or failed to sign in.'), backgroundColor: Colors.orange),
        );
      }
    });

    final vaultPath = ref.watch(vaultPathProvider);

    if (vaultPath.value != null && !_hasPurgedTrash) {
      _hasPurgedTrash = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final vault = ref.read(vaultServiceProvider);
        // One local snapshot a day (kept in .vault_backups), taken before the
        // Recycle Bin purge so nothing is ever removed without a copy.
        await vault.dailyBackupIfNeeded();
        await vault.purgeOldDeletedItems();
        ref.invalidate(deletedNotesProvider);
        ref.invalidate(deletedExpensesProvider);
        ref.invalidate(deletedLinksProvider);
        // Bill/monthly reminders are scheduled a few cycles ahead; top them up.
        await rescheduleAllNotifications(vault, askPermission: false);
      });
    }

    if (vaultPath.isLoading) {
      return const Scaffold(backgroundColor: Colors.black, body: Center(child: CircularProgressIndicator()));
    }

    if (vaultPath.value == null || vaultPath.value!.isEmpty) {
      return PopScope(
        canPop: false,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.folder_special, color: Color(0xFF1D63D2), size: 80),
                  const SizedBox(height: 24),
                  Text(
                    'Welcome to My Notes',
                    style: GoogleFonts.lexend(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.white),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'A vault folder is required before you can save any data. Please pick a folder on your device to store your notes, links, tables and more.',
                    style: GoogleFonts.lexend(fontSize: 15, color: Colors.grey[400]),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'You cannot use the app until a folder is selected.',
                    style: GoogleFonts.lexend(fontSize: 13, color: Colors.orange[300], fontWeight: FontWeight.w600),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 48),
                  FilledButton.icon(
                    onPressed: _pickVaultFolder,
                    icon: const Icon(Icons.create_new_folder),
                    label: const Text('Pick Vault Folder'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF1D63D2),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (!_isAppUnlocked) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.security, color: Color(0xFF1D63D2), size: 80),
              const SizedBox(height: 24),
              Text(
                'My Notes is Locked',
                style: GoogleFonts.lexend(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Unlock to access your vaults',
                style: GoogleFonts.lexend(
                  color: Colors.grey.shade400,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 48),
              ElevatedButton.icon(
                onPressed: _triggerAppLaunchUnlock,
                icon: const Icon(Icons.lock_open),
                label: const Text('Unlock Now'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1D63D2),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final selectedNotes = ref.watch(selectedNotesProvider);
    final selectedExpenses = ref.watch(selectedExpensesProvider);
    final selectedLinks = ref.watch(selectedLinksProvider);
    final selectedBills = ref.watch(selectedBillsProvider);
    final selectedGrocery = ref.watch(selectedGroceryProvider);
    final isEditingTable = ref.watch(editingTableProvider) != null;
    final isSelectionMode = ref.watch(isSelectionModeProvider) || selectedNotes.isNotEmpty || selectedExpenses.isNotEmpty || selectedLinks.isNotEmpty || selectedBills.isNotEmpty || selectedGrocery.isNotEmpty;

    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) async {
        if (didPop) return;
        // Back brings a lowered screen up first.
        if (ref.read(oneHandLoweredProvider)) {
          ref.read(oneHandLoweredProvider.notifier).state = false;
          return;
        }
        // Back closes the side menu first.
        if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
          _scaffoldKey.currentState!.closeDrawer();
          return;
        }
        if (_isSearching) {
          setState(() {
            _isSearching = false;
            _searchController.clear();
            ref.read(searchQueryProvider.notifier).state = '';
          });
          return;
        }
        if (isSelectionMode) {
          ref.read(selectedNotesProvider.notifier).clear();
          ref.read(selectedExpensesProvider.notifier).clear();
          ref.read(selectedLinksProvider.notifier).clear();
          ref.read(isSelectionModeProvider.notifier).setState(false);
          ref.read(selectedBillsProvider.notifier).clear();
          ref.read(selectedGroceryProvider.notifier).clear();
          return;
        }
        if (isEditingTable) {
          final requestClose = TableEditorDialog.onBackRequested;
          if (requestClose != null) {
            await requestClose();
          } else {
            ref.read(editingTableProvider.notifier).state = null;
          }
          return;
        }
        if (_currentIndex != 0) {
          setState(() {
            _currentIndex = 0;
            if (_pageController.hasClients) _pageController.jumpToPage(0);
          });
          return;
        }
        final bool? shouldPop = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Exit App?'),
            content: const Text('Do you want to exit My Notes?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Exit')),
            ],
          ),
        );
        if (shouldPop == true) SystemNavigator.pop();
      },
      child: _oneHand(
        child: Scaffold(
        key: _scaffoldKey,
        drawer: isEditingTable ? null : _buildDrawer(vaultPath),
        appBar: (isEditingTable || _currentIndex == 8 || _currentIndex == 9) ? null : _buildAppBar(isSelectionMode, selectedNotes.length, selectedExpenses.length, vaultPath),
        // Without the tab bar the list would run behind the phone's own buttons.
        body: SafeArea(
          top: false,
          left: false,
          right: false,
          bottom: isSelectionMode || (_currentIndex >= 4 && _currentIndex <= 6),
          child: Column(
          children: [
            if (ref.watch(syncProvider) == SyncStatus.syncing)
              SafeArea(
                top: _currentIndex == 8 || _currentIndex == 9,
                bottom: false,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  color: const Color(0xFF1D63D2).withValues(alpha: 0.12),
                  child: const Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Syncing with Google Drive...',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1D63D2),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(child: _buildBody()),
          ],
          ),
        ),
        // Hidden only on the menu-only screens (4-6: Recycle Bin, …); every tab keeps it.
        bottomNavigationBar: (isSelectionMode || isEditingTable || (_currentIndex >= 4 && _currentIndex <= 6))
            ? null 
            : Builder(
                builder: (context) {
                  final enabledTabIds = ref.watch(enabledTabsProvider);
                  final visibleTabs = allTabs.where((t) => enabledTabIds.contains(t.id)).toList();
                  if (visibleTabs.isEmpty) return const SizedBox.shrink();
                  
                  int navIndex = visibleTabs.indexWhere((t) => t.stateIndex == _currentIndex);
                  if (navIndex == -1) navIndex = 0; // Fallback if somehow invalid
                  
                  Future<void> select(int index) async {
                    final target = visibleTabs[index].stateIndex;
                    if (target == 8 && _currentIndex != 8 && await AuthService.isBiometricEnabled()) {
                      final ok = await AuthService.authenticateBiometrics();
                      if (!ok || !mounted) return;
                    }
                    setState(() {
                      _currentIndex = target;
                      _isSearching = false;
                      _searchController.clear();
                      ref.read(searchQueryProvider.notifier).state = '';
                    });
                  }

                  // More than 7 tabs: first 7 at normal size, the rest by scrolling sideways.
                  if (visibleTabs.length > 7) {
                    return ScrollableNavBar(
                      items: [for (final t in visibleTabs) (icon: t.icon, selectedIcon: t.selectedIcon, label: t.label)],
                      selectedIndex: navIndex,
                      onSelected: select,
                    );
                  }

                  return NavigationBarTheme(
                    data: NavigationBarThemeData(
                      labelTextStyle: WidgetStateProperty.all(
                        const TextStyle(fontSize: 11),
                      ),
                    ),
                    child: NavigationBar(
                      selectedIndex: navIndex,
                      onDestinationSelected: select,
                      destinations: visibleTabs.map((t) => 
                        NavigationDestination(icon: Icon(t.icon), selectedIcon: Icon(t.selectedIcon), label: t.label)
                      ).toList(),
                    ),
                  );
                },
              ),
        floatingActionButton: (isSelectionMode || isEditingTable || _currentIndex == 4 || _currentIndex == 8 || _currentIndex == 9 || _currentIndex >= 10)
            // Recycle Bin has no add button, so the one-hand arrow shows alone.
            ? (_currentIndex == 4 && !isSelectionMode && !isEditingTable ? const OneHandButton() : null)
            : HideOnScroll(
                // a new tab starts with the buttons showing
                key: ValueKey(_currentIndex),
                child: AddButtons(
                  onAdd: _handleFabPress,
                  // Notes / Expenses: mic above + to add by voice.
                  onVoice: switch (_currentIndex) {
                    0 => () => showVoiceNote(context),
                    1 => () => showVoiceExpense(context),
                    _ => null,
                  },
                )),
      ),
      ),
    );
  }

  void _setOneHand(bool v) {
    ref.read(oneHandModeProvider.notifier).state = v;
    if (!v) ref.read(oneHandLoweredProvider.notifier).state = false;
  }

  /// One-hand mode: slides the whole screen down, so the top bar is within reach
  /// of a thumb. The tab bar stays at the bottom.
  Widget _oneHand({required Widget child}) {
    final on = ref.watch(oneHandModeProvider);
    final lowered = on && ref.watch(oneHandLoweredProvider);
    final media = MediaQuery.of(context);
    final drop = lowered ? media.size.height * 0.4 : 0.0;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Stack(
        children: [
          // Tap the empty space above to bring the screen back up.
          if (lowered)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: drop,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => ref.read(oneHandLoweredProvider.notifier).state = false,
              ),
            ),
          AnimatedPadding(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            padding: EdgeInsets.only(top: drop),
            child: MediaQuery.removePadding(
              context: context,
              removeTop: lowered,
              child: child,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDrawer(AsyncValue<String?> vaultPath) {
    final sortOrder = ref.watch(sortOrderProvider);
    final fontSize = ref.watch(fontSizeProvider);

    return Drawer(
      child: Column(
        children: [
          Consumer(
            builder: (context, ref, child) {
              final googleUserAsync = ref.watch(googleUserProvider);
              final user = googleUserAsync.value;
              
              if (user != null) {
                return InkWell(
                  onTap: () async {
                    await ref.read(googleDriveServiceProvider).signOut();
                  },
                  child: Container(
                    width: double.infinity,
                    padding: EdgeInsets.only(
                      top: MediaQuery.of(context).padding.top + 24,
                      bottom: 24,
                      left: 16,
                      right: 16,
                    ),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xFF2A5EAF), Color(0xFF8B5CF6)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 28,
                          backgroundColor: Colors.white,
                          backgroundImage: user.photoUrl != null ? NetworkImage(user.photoUrl!) : null,
                          child: user.photoUrl == null ? const Icon(Icons.person, color: Color(0xFF2A5EAF)) : null,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                user.displayName ?? 'User',
                                style: GoogleFonts.lexend(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                user.email,
                                style: GoogleFonts.lexend(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.2),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.cloud_done, color: Colors.white, size: 12),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Drive Connected',
                                      style: GoogleFonts.lexend(color: Colors.white, fontSize: 10),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              } else {
                return Container(
                  width: double.infinity,
                  padding: EdgeInsets.only(
                    top: MediaQuery.of(context).padding.top + 24,
                    bottom: 24,
                    left: 16,
                    right: 16,
                  ),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF2A5EAF), Color(0xFF8B5CF6)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.2),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.sticky_note_2_outlined, color: Colors.white, size: 20),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            'My Notes',
                            style: GoogleFonts.lexend(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Sign in to enable Google Drive backup',
                        style: GoogleFonts.lexend(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        onPressed: () async {
                          await ref.read(googleDriveServiceProvider).signIn();
                        },
                        icon: const Icon(Icons.login, color: Color(0xFF2A5EAF), size: 16),
                        label: Text(
                          'Sign in with Google',
                          style: GoogleFonts.lexend(
                            color: const Color(0xFF2A5EAF),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xFF2A5EAF),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        ),
                      ),
                    ],
                  ),
                );
              }
            },
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                 Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    children: [
                      // Dark Mode Card
                      Expanded(
                        child: Consumer(
                          builder: (context, ref, _) {
                            final isDark = Theme.of(context).brightness == Brightness.dark;
                            return InkWell(
                              onTap: () {
                                ref.read(themeModeProvider.notifier).setThemeMode(
                                  isDark ? ThemeMode.light : ThemeMode.dark
                                );
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: isDark 
                                      ? Colors.blue.withOpacity(0.08) 
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isDark 
                                        ? Colors.blue.withOpacity(0.15) 
                                        : const Color(0xFFE2E8F0),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Icon(
                                          isDark ? Icons.wb_sunny_rounded : Icons.dark_mode_rounded,
                                          color: const Color(0xFFF59E0B),
                                          size: 20,
                                        ),
                                        Transform.scale(
                                          scale: 0.75,
                                          child: Switch(
                                            value: isDark,
                                            activeThumbColor: const Color(0xFF2A5EAF),
                                            onChanged: (val) {
                                              ref.read(themeModeProvider.notifier).setThemeMode(
                                                val ? ThemeMode.dark : ThemeMode.light
                                              );
                                            },
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Dark Mode',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: isDark ? Colors.white70 : Colors.black87,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      // App Lock Card
                      Expanded(
                        child: Consumer(
                          builder: (context, ref, _) {
                            final appLockEnabled = ref.watch(biometricLockEnabledProvider);
                            final isDark = Theme.of(context).brightness == Brightness.dark;
                            return InkWell(
                              onTap: () {
                                ref.read(biometricLockEnabledProvider.notifier).state = !appLockEnabled;
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: isDark 
                                      ? Colors.blue.withOpacity(0.08) 
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isDark 
                                        ? Colors.blue.withOpacity(0.15) 
                                        : const Color(0xFFE2E8F0),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        const Icon(
                                          Icons.fingerprint,
                                          color: Color(0xFF6366F1),
                                          size: 20,
                                        ),
                                        Transform.scale(
                                          scale: 0.75,
                                          child: Switch(
                                            value: appLockEnabled,
                                            activeThumbColor: const Color(0xFF2A5EAF),
                                            onChanged: (val) {
                                              ref.read(biometricLockEnabledProvider.notifier).state = val;
                                            },
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'App Lock',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: isDark ? Colors.white70 : Colors.black87,
                                      ),
                                    ),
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
                 Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    children: [
                      // Sort By Card
                      Expanded(
                        child: Consumer(
                          builder: (context, ref, _) {
                            final sortOrder = ref.watch(sortOrderProvider);
                            final isDark = Theme.of(context).brightness == Brightness.dark;
                            
                            String sortLabel = 'Date (Newest)';
                            if (sortOrder == NoteSortOrder.dateOldest) {
                              sortLabel = 'Date (Oldest)';
                            } else if (sortOrder == NoteSortOrder.atoz) sortLabel = 'Title (A-Z)';
                            else if (sortOrder == NoteSortOrder.ztoa) sortLabel = 'Title (Z-A)';
                            else if (sortOrder == NoteSortOrder.modifiedNewest) sortLabel = 'Last Edited';
                            else if (sortOrder == NoteSortOrder.manual) sortLabel = 'Manual (Drag)';
                            if (ref.watch(notesGridViewProvider)) sortLabel = '$sortLabel · Grid';

                            return InkWell(
                              onTap: () {
                                _showSortBottomSheet(context, ref);
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: isDark 
                                      ? Colors.blue.withOpacity(0.08) 
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isDark 
                                        ? Colors.blue.withOpacity(0.15) 
                                        : const Color(0xFFE2E8F0),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        const Icon(
                                          Icons.sort,
                                          color: Color(0xFF0EA5E9),
                                          size: 20,
                                        ),
                                        Icon(
                                          Icons.arrow_drop_down,
                                          color: isDark ? Colors.white54 : Colors.black54,
                                          size: 18,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Sort By',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: isDark ? Colors.white70 : Colors.black87,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      sortLabel,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isDark ? Colors.white38 : Colors.black54,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Font Size Card
                      Expanded(
                        child: Consumer(
                          builder: (context, ref, _) {
                            final fontSize = ref.watch(fontSizeProvider);
                            final isDark = Theme.of(context).brightness == Brightness.dark;
                            
                            String fontLabel = 'Medium';
                            if (fontSize == 12) {
                              fontLabel = 'Small';
                            } else if (fontSize == 16) fontLabel = 'Large';
                            else if (fontSize == 18) fontLabel = 'Extra Large';

                            return InkWell(
                              onTap: () {
                                _showFontBottomSheet(context, ref);
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: isDark 
                                      ? Colors.blue.withOpacity(0.08) 
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isDark 
                                        ? Colors.blue.withOpacity(0.15) 
                                        : const Color(0xFFE2E8F0),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        const Icon(
                                          Icons.format_size,
                                          color: Color(0xFF14B8A6),
                                          size: 20,
                                        ),
                                        Icon(
                                          Icons.arrow_drop_down,
                                          color: isDark ? Colors.white54 : Colors.black54,
                                          size: 18,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Font Size',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: isDark ? Colors.white70 : Colors.black87,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      fontLabel,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isDark ? Colors.white38 : Colors.black54,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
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
                 Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    children: [
                      // Backup to Cloud Card
                      Expanded(
                        child: Consumer(
                          builder: (context, ref, _) {
                            final syncStatus = ref.watch(syncProvider);
                            final isDark = Theme.of(context).brightness == Brightness.dark;
                            final isSyncing = syncStatus == SyncStatus.syncing;
                            
                            return InkWell(
                              onTap: isSyncing ? null : () {
                                Navigator.pop(context);
                                verifyPasscode(context, ref, onSuccess: () {
                                  _showBackupSelectionDialog();
                                });
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Opacity(
                                opacity: isSyncing ? 0.6 : 1.0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: isDark 
                                        ? Colors.blue.withOpacity(0.08) 
                                        : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isDark 
                                          ? Colors.blue.withOpacity(0.15) 
                                          : const Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Icon(
                                            isSyncing ? Icons.cloud_sync : Icons.cloud_upload_outlined,
                                            color: const Color(0xFF2563EB),
                                            size: 20,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Backup',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                          color: isDark ? Colors.white70 : Colors.black87,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        isSyncing ? 'Syncing...' : 'Save to Drive',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: isDark ? Colors.white38 : Colors.black54,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Restore from Cloud Card
                      Expanded(
                        child: Consumer(
                          builder: (context, ref, _) {
                            final syncStatus = ref.watch(syncProvider);
                            final isDark = Theme.of(context).brightness == Brightness.dark;
                            final isSyncing = syncStatus == SyncStatus.syncing;
                            
                            return InkWell(
                              onTap: isSyncing ? null : () {
                                Navigator.pop(context);
                                verifyPasscode(context, ref, onSuccess: () {
                                  _showRestoreConfirm();
                                });
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Opacity(
                                opacity: isSyncing ? 0.6 : 1.0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: isDark 
                                        ? Colors.blue.withOpacity(0.08) 
                                        : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isDark 
                                          ? Colors.blue.withOpacity(0.15) 
                                          : const Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Icon(
                                            Icons.cloud_download_outlined,
                                            color: Color(0xFF22C55E),
                                            size: 20,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Restore',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                          color: isDark ? Colors.white70 : Colors.black87,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        isSyncing ? 'Syncing...' : 'Get from Drive',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: isDark ? Colors.white38 : Colors.black54,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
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
                Consumer(
                  builder: (context, ref, _) {
                    final isDark = Theme.of(context).brightness == Brightness.dark;
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Last Backup',
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: isDark ? Colors.white54 : Colors.black54),
                                ),
                                Text(
                                  _formatShortTimestamp(_lastBackupMs),
                                  style: TextStyle(fontSize: 10, color: isDark ? Colors.white38 : Colors.black45),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Last Sync',
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: isDark ? Colors.white54 : Colors.black54),
                                ),
                                Text(
                                  _formatShortTimestamp(_lastSyncMs),
                                  style: TextStyle(fontSize: 10, color: isDark ? Colors.white38 : Colors.black45),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                ListTile(
                  dense: true,
                  visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                  leading: const Icon(Icons.view_carousel_outlined, color: Color(0xFF6366F1), size: 22),
                  title: const Text('Customize Tabs', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  onTap: () {
                    Navigator.pop(context);
                    _showCustomizeTabsDialog(context, ref);
                  },
                ),
                // One-hand mode on or off.
                ListTile(
                  dense: true,
                  visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                  leading: const Icon(Icons.keyboard_double_arrow_down, color: Color(0xFF0EA5E9), size: 22),
                  title: const Text('One-hand mode', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  trailing: Transform.scale(
                    scale: 0.75,
                    child: Switch(
                      value: ref.watch(oneHandModeProvider),
                      activeThumbColor: const Color(0xFF2A5EAF),
                      onChanged: _setOneHand,
                    ),
                  ),
                  onTap: () => _setOneHand(!ref.read(oneHandModeProvider)),
                ),
                // Voice button (mic above +) shown or hidden.
                ListTile(
                  dense: true,
                  visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                  leading: const Icon(Icons.mic_none, color: Color(0xFF10B981), size: 22),
                  title: const Text('Voice button', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  trailing: Transform.scale(
                    scale: 0.75,
                    child: Switch(
                      value: ref.watch(voiceButtonProvider),
                      activeThumbColor: const Color(0xFF2A5EAF),
                      onChanged: (v) => ref.read(voiceButtonProvider.notifier).state = v,
                    ),
                  ),
                  onTap: () => ref.read(voiceButtonProvider.notifier).state = !ref.read(voiceButtonProvider),
                ),
                ListTile(
                  dense: true,
                  visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                  leading: const Icon(Icons.folder_outlined, color: Color(0xFFF59E0B), size: 22),
                  title: const Text('Pick Folder', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  onTap: () {
                    Navigator.pop(context);
                    _pickVaultFolder();
                  },
                ),
                ListTile(
                  dense: true,
                  visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                  leading: const Icon(Icons.delete_outline, color: Color(0xFFEF4444), size: 22),
                  title: const Text('Recycle Bin', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  onTap: () {
                    Navigator.pop(context);
                    setState(() => _currentIndex = 4);
                  },
                ),
                ListTile(
                  dense: true,
                  visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                  leading: const Icon(Icons.security, color: Color(0xFF8B5CF6), size: 22),
                  title: const Text('Reset Password', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  onTap: () {
                    Navigator.pop(context);
                    _showSecuritySettings(context, ref);
                  },
                ),
                ListTile(
                  dense: true,
                  visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                  leading: const Icon(Icons.file_download_outlined, color: Color(0xFF10B981), size: 22),
                  title: const Text('Import Data', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  onTap: () {
                    Navigator.pop(context);
                    verifyPasscode(context, ref, onSuccess: () {
                      _importData();
                    });
                  },
                ),
                if (ref.watch(googleUserProvider).value != null) ListTile(
                  dense: true,
                  visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                  leading: const Icon(Icons.logout, color: Colors.redAccent, size: 22),
                  title: const Text('Sign Out Account', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.redAccent)),
                  onTap: () {
                    Navigator.pop(context);
                    _showSignOutConfirm();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSyncTile() {
    final syncStatus = ref.watch(syncProvider);
    
    return Column(
      children: [
        ListTile(
          leading: Icon(
            syncStatus == SyncStatus.syncing ? Icons.cloud_sync : Icons.cloud_upload_outlined,
            color: syncStatus == SyncStatus.error ? Colors.red : const Color(0xFF1D63D2),
          ),
          title: const Text('Backup to Cloud'),
          subtitle: Text(
            syncStatus == SyncStatus.syncing 
                ? 'Syncing...' 
                : (syncStatus == SyncStatus.error ? 'Sync Failed' : (syncStatus == SyncStatus.success ? 'Sync Success!' : 'Save data to Google Drive')),
            style: TextStyle(color: syncStatus == SyncStatus.error ? Colors.red : (syncStatus == SyncStatus.success ? Colors.green : Colors.grey)),
          ),
          onTap: syncStatus == SyncStatus.syncing ? null : () {
            verifyPasscode(context, ref, onSuccess: _showBackupSelectionDialog);
          },
        ),
        ListTile(
          leading: const Icon(Icons.cloud_download_outlined, color: Color(0xFF1D63D2)),
          title: const Text('Restore from Cloud'),
          subtitle: const Text('Download data from Google Drive'),
          onTap: syncStatus == SyncStatus.syncing ? null : () {
            verifyPasscode(context, ref, onSuccess: _showRestoreConfirm);
          },
        ),
      ],
    );
  }

  void _showBackupSelectionDialog() {
    // Same list restore uses, so nothing can be left out of one side again.
    final List<String> backupFiles = [...kVaultDataFiles, kDocsBackupKey];

    final Map<String, Map<String, dynamic>> fileInfo = {
      'notes_data.json': {'name': 'Notes', 'icon': Icons.description, 'color': Colors.amber},
      'expenses_data.json': {'name': 'Expenses', 'icon': Icons.account_balance_wallet, 'color': Colors.green},
      'links_data.json': {'name': 'Links', 'icon': Icons.link, 'color': Colors.blue},
      'tables_data.json': {'name': 'Tables & Formulas', 'icon': Icons.table_chart, 'color': Colors.teal},
      'bills_data.json': {'name': 'Bills & Loans', 'icon': Icons.receipt_long, 'color': Colors.orange},
      'docs_data': {'name': 'Docs (Images & Data)', 'icon': Icons.folder, 'color': Colors.cyan},
      'mileage_data.json': {'name': 'Fuel History', 'icon': Icons.local_gas_station, 'color': Colors.deepPurple},
      'service_data.json': {'name': 'Service History', 'icon': Icons.build, 'color': Colors.deepOrange},
      'reminders_data.json': {'name': 'Note reminders', 'icon': Icons.alarm, 'color': Colors.amber},
      'monthly_reports.json': {'name': 'Monthly Reports', 'icon': Icons.bar_chart, 'color': Colors.indigo},
      'deleted_data.json': {'name': 'Recycle Bin', 'icon': Icons.delete_outline, 'color': Colors.red},
      'profiles_data.json': {'name': 'Sound Profiles', 'icon': Icons.volume_up, 'color': Colors.blueGrey},
      'app_settings.json': {'name': 'Grocery, Budgets & Settings', 'icon': Icons.shopping_cart, 'color': Colors.lightGreen},
      'medicines_data.json': {'name': 'Medicines', 'icon': Icons.medication, 'color': Colors.pink},
      'dates_data.json': {'name': 'Important Dates', 'icon': Icons.event, 'color': Colors.purple},
      'date_categories.json': {'name': 'Date Categories', 'icon': Icons.category, 'color': Colors.purple},
      'journal_data.json': {'name': 'Diary', 'icon': Icons.menu_book, 'color': Colors.brown},
    };
    
    Set<String> selectedFiles = Set.from(backupFiles);

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Select items to Backup'),
          content: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CheckboxListTile(
                tristate: true,
                title: Text(
                  selectedFiles.length == backupFiles.length ? 'Unselect All' : 'Select All',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                value: selectedFiles.length == backupFiles.length
                    ? true
                    : (selectedFiles.isEmpty ? false : null),
                onChanged: (_) {
                  setDialogState(() {
                    if (selectedFiles.length == backupFiles.length) {
                      selectedFiles.clear();
                    } else {
                      selectedFiles.addAll(backupFiles);
                    }
                  });
                },
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
                contentPadding: EdgeInsets.zero,
              ),
              const Divider(height: 1),
              ...backupFiles.map((file) {
                final info = fileInfo[file] ?? {'name': file, 'icon': Icons.insert_drive_file, 'color': Colors.grey};
                return CheckboxListTile(
                  title: Row(
                    children: [
                      Icon(info['icon'] as IconData, color: info['color'] as Color, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(info['name'] as String, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                      ),
                    ],
                  ),
                  value: selectedFiles.contains(file),
                  onChanged: (bool? value) {
                    setDialogState(() {
                      if (value == true) {
                        selectedFiles.add(file);
                      } else {
                        selectedFiles.remove(file);
                      }
                    });
                  },
                  controlAffinity: ListTileControlAffinity.leading,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                );
              }),
            ],
          ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: selectedFiles.isEmpty ? null : () async {
                final notes = ref.read(notesProvider);
                final expenses = ref.read(expensesProvider);
                final bills = ref.read(billsProvider);
                
                final isAppEmpty = notes.isEmpty && expenses.isEmpty && bills.isEmpty;
                
                if (isAppEmpty) {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Row(
                        children: [
                          Icon(Icons.warning_amber_rounded, color: Colors.orange),
                          SizedBox(width: 8),
                          Text('Warning: Empty Data'),
                        ],
                      ),
                      content: const Text(
                        'Your local app appears to be completely empty. Backing up now will overwrite your Google Drive backup with blank data.\n\nDid you mean to Restore instead?'
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel Backup'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Overwrite Anyway', style: TextStyle(color: Colors.red)),
                        ),
                      ],
                    ),
                  );
                  
                  if (confirm != true) return;
                }
                
                if (context.mounted) {
                  Navigator.pop(context);
                  _pendingBackup = true;
                  ref.read(syncProvider.notifier).syncWithDrive(selectedFiles: selectedFiles.toList());
                }
              },
              child: const Text('Backup'),
            ),
          ],
        ),
      ),
    );
  }

  void _showRestoreConfirm() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Backup before Restore?'),
        content: const Text(
          'Restoring will REPLACE your phone\'s current data with the copy from Google Drive.\n\nHave you backed up everything on this phone first?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton.tonal(
            onPressed: () {
              Navigator.pop(ctx);
              _showBackupSelectionDialog();
            },
            child: const Text('Backup First'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _pendingBackup = false;
              ref.read(syncProvider.notifier).downloadFromDrive();
            },
            child: const Text('Restore', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }
  
  void _showSignOutConfirm() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign Out?'),
        content: const Text('Do you want to sign out from your Google account? You will be asked to choose an account again next time you backup or restore.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              await ref.read(syncProvider.notifier).signOut();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Signed out from Google Drive')));
              }
            }, 
            child: const Text('Sign Out', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  Widget _buildSortRadio(NoteSortOrder order, String label) {
    return RadioListTile<NoteSortOrder>(
      title: Text(label, style: const TextStyle(fontSize: 14)),
      value: order,
      groupValue: ref.watch(sortOrderProvider),
      onChanged: (val) {
        if (val != null) ref.read(sortOrderProvider.notifier).state = val;
      },
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      dense: true,
    );
  }



  Widget _buildFontRadio(double size, String label) {
    return RadioListTile<double>(
      title: Text(label, style: const TextStyle(fontSize: 14)),
      value: size,
      groupValue: ref.watch(fontSizeProvider),
      onChanged: (val) {
        if (val != null) ref.read(fontSizeProvider.notifier).state = val;
      },
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      dense: true,
    );
  }
  void _showCustomizeTabsDialog(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Customize Tabs'),
          content: Consumer(
            builder: (context, innerRef, child) {
              final enabledTabIds = innerRef.watch(enabledTabsProvider);
              final isDark = Theme.of(context).brightness == Brightness.dark;
              return SizedBox(
                width: double.maxFinite,
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: allTabs.length,
                  itemBuilder: (context, index) {
                    final tab = allTabs[index];
                    final isEnabled = enabledTabIds.contains(tab.id);
                    return SwitchListTile(
                      title: Text(tab.label),
                      secondary: Icon(tab.icon, color: isDark ? Colors.blue.shade300 : Colors.blue.shade700),
                      value: isEnabled,
                      activeColor: Colors.blue,
                      onChanged: (val) {
                        innerRef.read(enabledTabsProvider.notifier).toggleTab(tab.id, val);
                        if (!val && _currentIndex == tab.stateIndex) {
                          // If they disabled the currently active tab, route them to Notes (0) or the first available
                          final newVisible = allTabs.where((t) => innerRef.read(enabledTabsProvider).contains(t.id)).toList();
                          setState(() {
                            _currentIndex = newVisible.isNotEmpty ? newVisible.first.stateIndex : 0;
                          });
                        }
                      },
                    );
                  },
                ),
              );
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ],
        );
      },
    );
  }

  void _showSortBottomSheet(BuildContext outerContext, WidgetRef outerRef) {
    showModalBottomSheet(
      context: outerContext,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        final currentSort = outerRef.watch(sortOrderProvider);
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return Container(
          padding: EdgeInsets.fromLTRB(16, 20, 16, 20 + MediaQuery.viewPaddingOf(sheetContext).bottom),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: isDark ? Colors.grey[700] : Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Text(
                'Sort Order',
                style: GoogleFonts.lexend(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF1D63D2),
                ),
              ),
              const SizedBox(height: 12),
              _buildSortRadioItem(outerRef, NoteSortOrder.dateNewest, 'Date (Newest)', currentSort),
              _buildSortRadioItem(outerRef, NoteSortOrder.dateOldest, 'Date (Oldest)', currentSort),
              _buildSortRadioItem(outerRef, NoteSortOrder.atoz, 'Title (A-Z)', currentSort),
              _buildSortRadioItem(outerRef, NoteSortOrder.ztoa, 'Title (Z-A)', currentSort),
              _buildSortRadioItem(outerRef, NoteSortOrder.modifiedNewest, 'Last Edited', currentSort),
              _buildSortRadioItem(outerRef, NoteSortOrder.manual, 'Manual (drag to reorder)', currentSort),
              const SizedBox(height: 8),
              Consumer(
                builder: (_, innerRef, _) {
                  final isGrid = innerRef.watch(notesGridViewProvider);
                  return Row(
                    children: [
                      const Text('Layout', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                      const Spacer(),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, icon: Icon(Icons.view_agenda_outlined), label: Text('List')),
                          ButtonSegment(value: true, icon: Icon(Icons.grid_view), label: Text('Grid')),
                        ],
                        selected: {isGrid},
                        onSelectionChanged: (v) => innerRef.read(notesGridViewProvider.notifier).state = v.first,
                      ),
                    ],
                  );
                },
              ),
              Consumer(
                builder: (_, innerRef, _) => SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Swipe actions on notes', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                  subtitle: const Text(
                    'Swipe right to pin, left to delete. Use the category chips to switch categories while on.',
                    style: TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                  value: innerRef.watch(notesSwipeActionsProvider),
                  activeThumbColor: const Color(0xFF1D63D2),
                  onChanged: (v) => innerRef.read(notesSwipeActionsProvider.notifier).state = v,
                ),
              ),
              const SizedBox(height: 8),
              const Divider(),
              Consumer(
                builder: (consumerContext, innerRef, _) {
                  final isLockEnabled = innerRef.watch(securityLockEnabledProvider);
                  return SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Enable Security Lock',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                    subtitle: const Text(
                      'Bypass PIN/fingerprint prompts when disabled',
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                    value: isLockEnabled,
                    activeThumbColor: const Color(0xFF1D63D2),
                    onChanged: (val) {
                      if (!val) {
                        verifyPasscode(consumerContext, outerRef, onSuccess: () {
                          outerRef.read(securityLockEnabledProvider.notifier).state = false;
                          Navigator.pop(sheetContext);
                          ScaffoldMessenger.of(outerContext).showSnackBar(
                            const SnackBar(content: Text('Security lock disabled globally')),
                          );
                        });
                      } else {
                        outerRef.read(securityLockEnabledProvider.notifier).state = true;
                        ScaffoldMessenger.of(outerContext).showSnackBar(
                          const SnackBar(content: Text('Security lock enabled globally')),
                        );
                      }
                    },
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSortRadioItem(WidgetRef ref, NoteSortOrder value, String label, NoteSortOrder groupValue) {
    return ListTile(
      title: Text(label),
      leading: Radio<NoteSortOrder>(
        value: value,
        groupValue: groupValue,
        activeColor: const Color(0xFF1D63D2),
        onChanged: (val) {
          if (val != null) {
            ref.read(sortOrderProvider.notifier).state = val;
            Navigator.pop(context);
          }
        },
      ),
      onTap: () {
        ref.read(sortOrderProvider.notifier).state = value;
        Navigator.pop(context);
      },
    );
  }

  void _showFontBottomSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        final currentFont = ref.watch(fontSizeProvider);
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return Container(
          padding: EdgeInsets.fromLTRB(16, 20, 16, 20 + MediaQuery.viewPaddingOf(context).bottom),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: isDark ? Colors.grey[700] : Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Text(
                'Font Size',
                style: GoogleFonts.lexend(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF1D63D2),
                ),
              ),
              const SizedBox(height: 12),
              _buildFontRadioItem(ref, 12, 'Small', currentFont),
              _buildFontRadioItem(ref, 14, 'Medium', currentFont),
              _buildFontRadioItem(ref, 16, 'Large', currentFont),
              _buildFontRadioItem(ref, 18, 'Extra Large', currentFont),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFontRadioItem(WidgetRef ref, double value, String label, double groupValue) {
    return ListTile(
      title: Text(label),
      leading: Radio<double>(
        value: value,
        groupValue: groupValue,
        activeColor: const Color(0xFF1D63D2),
        onChanged: (val) {
          if (val != null) {
            ref.read(fontSizeProvider.notifier).state = val;
            Navigator.pop(context);
          }
        },
      ),
      onTap: () {
        ref.read(fontSizeProvider.notifier).state = value;
        Navigator.pop(context);
      },
    );
  }

  PreferredSizeWidget _buildAppBar(bool selectionMode, int noteCount, int expCount, AsyncValue<String?> vaultPath) {
    if (selectionMode) {
      return AppBar(
        leading: IconButton(icon: const Icon(Icons.close), onPressed: () {
          ref.read(selectedNotesProvider.notifier).clear();
          ref.read(selectedExpensesProvider.notifier).clear();
          ref.read(selectedLinksProvider.notifier).clear();
          ref.read(selectedBillsProvider.notifier).clear();
          ref.read(selectedGroceryProvider.notifier).clear();
          ref.read(isSelectionModeProvider.notifier).setState(false);
        }),
        title: Text(() {
          if (_currentIndex == 0) return '$noteCount selected';
          if (_currentIndex == 1) return '$expCount selected';
          if (_currentIndex == 7) return '${ref.watch(selectedBillsProvider).length} selected';
          if (_currentIndex == 10) return '${ref.watch(selectedGroceryProvider).length} selected';
          return '${ref.watch(selectedLinksProvider).length} selected';
        }()),
        actions: [
          IconButton(
            tooltip: 'Select all',
            icon: Icon(_allVisibleSelected(watch: true) ? Icons.check_box : Icons.check_box_outline_blank),
            onPressed: _toggleSelectAll,
          ),
          if (_currentIndex == 10 && !ref.watch(grocerySelectBoughtProvider))
            IconButton(
              icon: const Icon(Icons.check_circle_outline, color: Color(0xFF16A34A)),
              tooltip: 'Mark all bought',
              onPressed: _markSelectedGroceryBought,
            ),
          IconButton(
            icon: const Icon(Icons.delete, color: Colors.red),
            onPressed: _currentIndex == 0
                ? _deleteSelectedNotes
                : (_currentIndex == 1
                    ? _deleteSelectedExpenses
                    : (_currentIndex == 7
                        ? _deleteSelectedBills
                        : (_currentIndex == 10 ? _deleteSelectedGrocery : _deleteSelectedLinks))),
          ),
          // Loan EMIs stay in their own category, so they can't be moved.
          if (_currentIndex == 0 || (_currentIndex == 1 && _selectedEmiCount() == 0) || _currentIndex == 2)
            IconButton(
              icon: const Icon(Icons.drive_file_move),
              onPressed: _currentIndex == 0 
                  ? _moveSelectedNotes 
                  : (_currentIndex == 1 
                      ? _moveSelectedExpenses 
                      : _moveSelectedLinks),
            ),
        ],
      );
    }

    return AppBar(
      titleSpacing: 0,
      leading: Builder(
        builder: (context) => IconButton(
          icon: const Icon(Icons.menu, color: Color(0xFF1D63D2)),
          onPressed: () => Scaffold.of(context).openDrawer(),
        ),
      ),
      title: _isSearching 
          ? TextField(
              controller: _searchController,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Search notes, expenses, links, dates…',
                border: InputBorder.none,
                // Say what to search for.
                suffixIcon: IconButton(
                  tooltip: 'Search by voice',
                  icon: const Icon(Icons.mic, color: Color(0xFF10B981)),
                  onPressed: () async {
                    final words = await listenOnce(context, title: 'Search by voice', hint: 'Say what to find, e.g. "gas" or "milk"');
                    if (words == null || !mounted) return;
                    _searchController.text = words;
                    ref.read(searchQueryProvider.notifier).state = words;
                    setState(() {});
                  },
                ),
              ),
              onChanged: (value) {
                setState(() {});
                ref.read(searchQueryProvider.notifier).state = value;
              },
            )
          : RichText(
              text: TextSpan(
                 text: _currentIndex == 1 ? 'My Expenses' : (_currentIndex == 2 ? 'My Links' : (_currentIndex == 3 ? 'My Tables' : (_currentIndex == 4 ? 'Recycle Bin' : ((_currentIndex == 7 ? 'Bills & Subscriptions' : (_currentIndex == 10 ? ' Grocery' : (const {11: 'Medicines', 13: 'Important dates', 14: 'Diary'}[_currentIndex] ?? 'My Notes'))))))),
                style: GoogleFonts.lexend(fontSize: 18, fontWeight: FontWeight.bold, color: const Color(0xFF1D63D2)),
                children: [
                  // "Vasu ❤️ Likki" next to the title, hidden for now. Remove the // to show it again.
                  // if (_currentIndex == 0) ...[
                  //   TextSpan(
                  //     text: '   |   Vasu ',
                  //     style: GoogleFonts.lexend(fontSize: 12, fontWeight: FontWeight.w600, color: const Color(0xFF1D63D2).withOpacity(0.95)),
                  //   ),
                  //   WidgetSpan(
                  //     alignment: PlaceholderAlignment.middle,
                  //     child: const Text('❤️', style: TextStyle(fontSize: 11))
                  //         .animate(onPlay: (controller) => controller.repeat(reverse: true))
                  //         .scale(begin: const Offset(1, 1), end: const Offset(1.25, 1.25), duration: 600.ms, curve: Curves.easeInOut),
                  //   ),
                  //   TextSpan(
                  //     text: ' Likki',
                  //     style: GoogleFonts.lexend(fontSize: 12, fontWeight: FontWeight.w600, color: const Color(0xFF1D63D2).withOpacity(0.95)),
                  //   ),
                  // ],
                ],
              ),
            ),
      actions: [
        if (_isSearching)
          IconButton(icon: const Icon(Icons.close), onPressed: () {
            setState(() => _isSearching = false);
            _searchController.clear();
            ref.read(searchQueryProvider.notifier).state = '';
          })
        else ...[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Notes: saved reminders, and set a new one.
              if (_currentIndex == 0)
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  icon: Badge(
                    isLabelVisible: pendingReminders(ref.watch(remindersProvider)).isNotEmpty,
                    label: Text('${pendingReminders(ref.watch(remindersProvider)).length}'),
                    backgroundColor: const Color(0xFFF59E0B),
                    child: Icon(Icons.alarm, color: Theme.of(context).colorScheme.primary),
                  ),
                  onPressed: () => showRemindersSheet(context),
                  tooltip: 'Reminders',
                ),
              if (_currentIndex != 5 && _currentIndex != 6)
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  icon: RotationTransition(
                    turns: _syncAnimationController,
                    child: Icon(Icons.sync, color: Theme.of(context).colorScheme.primary),
                  ),
                  onPressed: () {
                    if (!_isSyncing) {
                      verifyPasscode(context, ref, onSuccess: _handleSyncAnimation);
                    }
                  },
                  tooltip: _isSyncing ? 'Syncing...' : 'Sync Vault',
                ),
              if (_currentIndex != 4 && _currentIndex != 5 && _currentIndex != 6)
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  icon: Icon(Icons.search, color: Theme.of(context).colorScheme.primary),
                  onPressed: () {
                    setState(() => _isSearching = true);
                  },
                  tooltip: 'Search',
                ),
            ],
          ),
          
          if (_currentIndex == 4 || _currentIndex == 5 || _currentIndex == 6)
            IconButton(
              icon: Icon(Icons.close, color: Theme.of(context).colorScheme.primary),
              onPressed: () {
                setState(() {
                  _currentIndex = 0;
                  _isSearching = false;
                  _searchController.clear();
                  ref.read(searchQueryProvider.notifier).state = '';
                });
              },
            ),
        ],
      ],
      bottom: _buildAppBarReminderBottom(ref),
    );
  }

  void _showSecuritySettings(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (context) => SecuritySettingsDialog(),
    );
  }

  void _handleMenuSelection(String value) {
    if (value == 'recycle') setState(() => _currentIndex = 4);
    if (value == 'vault') _pickVaultFolder();
    if (value == 'import') _importData();
    if (value.startsWith('font_')) {
      final size = double.parse(value.substring(5));
      ref.read(fontSizeProvider.notifier).state = size;
    }
    if (value.startsWith('sort_')) {
      final order = NoteSortOrder.values.firstWhere((e) => e.toString() == value.substring(5));
      ref.read(sortOrderProvider.notifier).state = order;
    }
  }

  PreferredSizeWidget? _buildAppBarReminderBottom(WidgetRef ref) {
    final activeReminders = ref.watch(activeRemindersProvider);
    if (activeReminders.isEmpty) return null;

    return PreferredSize(
      preferredSize: const Size.fromHeight(40),
      child: Container(
        color: Colors.red.shade900,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Reminder: ${activeReminders.first.title}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (activeReminders.length > 1)
              Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '+${activeReminders.length - 1}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            InkWell(
              onTap: () {
                final id = activeReminders.first.id;
                final note = ref.read(notesProvider).where((n) => noteReminderId(n.id) == id).firstOrNull;
                if (note != null) {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => NoteEditor(note: note, isNew: false)));
                } else {
                  setState(() => _currentIndex = 0);
                }
              },
              child: const Text(
                'VIEW',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 12,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
            const SizedBox(width: 16),
            InkWell(
              onTap: () {
                final notifier = ref.read(remindersProvider.notifier);
                final first = activeReminders.first;
                notifier.updateReminder(first.copyWith(isDismissed: true));
              },
              child: const Text(
                'DISMISS',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 12,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isSearching && _searchController.text.trim().isNotEmpty) {
      return _buildGlobalSearchResults(_searchController.text.trim().toLowerCase());
    }
    if (_currentIndex == 4) return const RecycleBinView();
    if (_currentIndex == 7) return const BillsView();
    if (_currentIndex == 8) return const DocsHomeScreen();
    if (_currentIndex == 9) return MileageView(onGlobalSync: _exportData);
    if (_currentIndex == 10) return const GroceryView();
    if (_currentIndex == 11) return const MedicinesView();
    if (_currentIndex == 13) return const ImportantDatesView();
    if (_currentIndex == 14) return const JournalView();
    return IndexedStack(index: _currentIndex, children: const [NotesView(), ExpensesView(), LinksView(), TablesView()]);
  }

  Widget _buildGlobalSearchResults(String query) {
    final notes = ref.read(notesProvider).where((n) =>
        n.title.toLowerCase().contains(query) || n.content.toLowerCase().contains(query)).toList();
    final expenses = ref.read(expensesProvider).where((e) =>
        e.title.toLowerCase().contains(query) || (e.note?.toLowerCase().contains(query) ?? false)).toList();
    final links = ref.read(linkItemsProvider).where((l) =>
        l.title.toLowerCase().contains(query) || l.url.toLowerCase().contains(query)).toList();

    // New tabs: watched so results appear once their files have loaded.
    final medicines = ref.watch(medicinesProvider).where((m) =>
        m.name.toLowerCase().contains(query) || m.dose.toLowerCase().contains(query) || m.notes.toLowerCase().contains(query)).toList();
    final dates = ref.watch(importantDatesProvider).where((d) =>
        d.title.toLowerCase().contains(query) || d.notes.toLowerCase().contains(query) || d.type.toLowerCase().contains(query)).toList();
    // A locked diary is not searched.
    final diary = ref.watch(diaryLockProvider)
        ? <JournalEntry>[]
        : ref.watch(journalProvider).where((j) => j.text.toLowerCase().contains(query)).toList();

    final totalResults = notes.length + expenses.length + links.length + medicines.length + dates.length + diary.length;

    if (totalResults == 0) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.search_off, size: 64, color: Color(0xFF94A3B8)),
            const SizedBox(height: 16),
            Text('No results for "$query"', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 15)),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('$totalResults result${totalResults == 1 ? '' : 's'} for "$query"',
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        if (notes.isNotEmpty) ...[
          _globalSearchSection('Notes', Icons.notes, const Color(0xFF6366F1)),
          ...notes.map((n) => _globalSearchTile(
            icon: Icons.notes_outlined, color: const Color(0xFF6366F1),
            title: n.title.isEmpty ? 'Untitled' : n.title,
            subtitle: n.content.replaceAll('\n', ' '),
            badge: 'NOTE',
            onTap: () {
              setState(() { _isSearching = false; });
              Navigator.push(context, MaterialPageRoute(builder: (_) => NoteEditor(note: n, isNew: false)));
            },
          )),
          const SizedBox(height: 8),
        ],
        if (expenses.isNotEmpty) ...[
          _globalSearchSection('Expenses', Icons.wallet, const Color(0xFF10B981)),
          ...expenses.map((e) => _globalSearchTile(
            icon: Icons.receipt_outlined, color: const Color(0xFF10B981),
            title: e.title,
            subtitle: '${e.type == 'In' ? '+' : e.type == 'Out' ? '-' : ''}₹${e.amount.toStringAsFixed(0)} · ${e.category}',
            badge: 'EXPENSE',
            onTap: () => setState(() { _isSearching = false; _currentIndex = 1; }),
          )),
          const SizedBox(height: 8),
        ],
        if (links.isNotEmpty) ...[
          _globalSearchSection('Links', Icons.link, const Color(0xFF0EA5E9)),
          ...links.map((l) => _globalSearchTile(
            icon: Icons.link_outlined, color: const Color(0xFF0EA5E9),
            title: l.title,
            subtitle: l.url,
            badge: 'LINK',
            onTap: () => setState(() { _isSearching = false; _currentIndex = 2; }),
          )),
          const SizedBox(height: 8),
        ],
        if (medicines.isNotEmpty) ...[
          _globalSearchSection('Medicines', Icons.medication, const Color(0xFFEC4899)),
          ...medicines.map((m) => _globalSearchTile(
            icon: Icons.medication_outlined, color: const Color(0xFFEC4899),
            title: m.name,
            subtitle: [if (m.dose.isNotEmpty) m.dose, if (m.stock != null) '${m.stock} left'].join(' · '),
            badge: 'MEDICINE',
            onTap: () {
              setState(() => _isSearching = false);
              showMedicineEditor(context, ref, m);
            },
          )),
          const SizedBox(height: 8),
        ],
        if (dates.isNotEmpty) ...[
          _globalSearchSection('Dates', Icons.event, const Color(0xFF8B5CF6)),
          ...dates.map((d) => _globalSearchTile(
            icon: Icons.event_outlined, color: const Color(0xFF8B5CF6),
            title: d.title,
            subtitle: d.isHousehold
                ? 'Started Date: ${DateFormat('d MMM yyyy').format(d.startDate)}'
                : '${d.type} · ${DateFormat('d MMMM').format(d.inYear(DateTime.now().year))}',
            badge: 'DATE',
            onTap: () {
              setState(() => _isSearching = false);
              showDateEditor(context, ref, d);
            },
          )),
          const SizedBox(height: 8),
        ],
        if (diary.isNotEmpty) ...[
          _globalSearchSection('Diary', Icons.menu_book, const Color(0xFF92400E)),
          ...diary.map((j) => _globalSearchTile(
            icon: Icons.menu_book_outlined, color: const Color(0xFF92400E),
            title: DateFormat('EEE, d MMM yyyy').format(j.day),
            subtitle: j.text.replaceAll('\n', ' '),
            badge: 'DIARY',
            onTap: () {
              setState(() => _isSearching = false);
              openJournalEntry(context, j);
            },
          )),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _globalSearchSection(String label, IconData icon, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color, letterSpacing: 0.5)),
        ],
      ),
    );
  }

  Widget _globalSearchTile({required IconData icon, required Color color, required String title,
      required String subtitle, required String badge, required VoidCallback onTap}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: const BorderSide(color: Color(0xFFE2E8F0))),
      child: ListTile(
        dense: true,
        leading: CircleAvatar(radius: 16, backgroundColor: color.withOpacity(0.12), child: Icon(icon, size: 16, color: color)),
        title: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(4)),
          child: Text(badge, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: color)),
        ),
        onTap: onTap,
      ),
    );
  }

  void _handleFabPress() {
    switch (_currentIndex) {
      case 0:
        final selectedCat = ref.read(selectedCategoryProvider);
        Navigator.of(context).push(MaterialPageRoute(
          builder: (context) => NoteEditor(
            note: Note(
              title: '',
              content: '',
              category: selectedCat
            ), 
            isNew: true
          ),
        ));
        break;
      case 1:
        final selectedCat = ref.read(selectedExpenseCategoryProvider);
        showDialog(
          context: context,
          useRootNavigator: true,
          builder: (context) => ExpenseDialog(initialCategory: selectedCat),
        );
        break;
      case 2:
        final selectedCat = ref.read(selectedLinkCategoryProvider);
        showDialog(
          context: context,
          useRootNavigator: true,
          builder: (context) => LinkDialog(initialCategory: selectedCat),
        );
        break;
      case 3:
        final selectedCat = ref.read(selectedTableCategoryProvider);
        ref.read(editingTableProvider.notifier).state = VaultTable(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          title: '',
          columns: [VaultTableCell(text: 'Column 1'), VaultTableCell(text: 'Column 2')],
          rows: [
            [VaultTableCell(text: ''), VaultTableCell(text: '')]
          ],
          category: selectedCat,
        );
        break;
      case 7:
        showDialog(
          context: context,
          useRootNavigator: true,
          builder: (context) => BillDialog(),
        );
        break;
    }
  }



  Future<void> _markSelectedGroceryBought() async {
    final ids = ref.read(selectedGroceryProvider);
    if (ids.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tick the items to mark bought first'), duration: Duration(seconds: 2)),
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mark all bought?'),
        content: Text('Move ${ids.length} selected item${ids.length == 1 ? '' : 's'} to Bought?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Mark bought')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref.read(groceryProvider.notifier).markItemsBought(Set<String>.from(ids));
    ref.read(selectedGroceryProvider.notifier).clear();
    ref.read(isSelectionModeProvider.notifier).setState(false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${ids.length} item${ids.length == 1 ? '' : 's'} moved to Bought')),
      );
    }
  }

  void _deleteSelectedGrocery() {
    final ids = ref.read(selectedGroceryProvider);
    if (ids.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tick the items to clear first'), duration: Duration(seconds: 2)),
      );
      return;
    }
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear items?'),
        content: Text('Remove ${ids.length} selected item${ids.length == 1 ? '' : 's'}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              deleteGroceryWithUndo(this.context, ref, Set<String>.from(ids), confirm: false);
              ref.read(selectedGroceryProvider.notifier).clear();
              ref.read(isSelectionModeProvider.notifier).setState(false);
            },
            child: const Text('Clear', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  /// Ids of the notes currently visible in the Notes tab (respects category,
  /// favourites filter and search).
  Set<String> _visibleNoteIds(WidgetRef ref) {
    final categories = ref.read(categoriesProvider);
    var currentCat = ref.read(selectedCategoryProvider);
    if (!categories.contains(currentCat) && categories.isNotEmpty) currentCat = categories.first;
    final searching = ref.read(searchQueryProvider).isNotEmpty;
    final scope = searching && !ref.read(notesSearchInCategoryProvider) ? '' : currentCat;
    return ref.read(filteredNotesProvider(scope)).map((n) => n.id).toSet();
  }

  /// Ids on the screen in the current tab: its category, search and favourites.
  Set<String> _visibleIds() {
    final query = ref.read(searchQueryProvider);
    final favoritesOnly = ref.read(showFavoritesOnlyProvider);
    switch (_currentIndex) {
      case 0:
        return _visibleNoteIds(ref);
      case 1:
        final category = ref.read(selectedExpenseCategoryProvider);
        return {
          for (final e in ref.read(expensesProvider))
            if (e.isShownIn(category, query: query, favoritesOnly: favoritesOnly)) e.id,
        };
      case 7:
        return {for (final b in ref.read(billsProvider)) b.id};
      case 10:
        // Only the tab being shown, never items hidden on the other tab.
        final onBought = ref.read(grocerySelectBoughtProvider);
        final list = ref.read(selectedGroceryListProvider);
        return {
          for (final g in ref.read(groceryProvider))
            if (g.isPurchased == onBought && (list == kAllGroceryLists || g.listName == list)) g.id,
        };
      default:
        final category = ref.read(selectedLinkCategoryProvider);
        return {
          for (final l in ref.read(linkItemsProvider))
            if (l.isShownIn(category, query: query, favoritesOnly: favoritesOnly)) l.id,
        };
    }
  }

  /// True when everything on the screen is ticked. [watch] redraws on changes.
  bool _allVisibleSelected({bool watch = false}) {
    if (watch) {
      for (final p in [
        notesProvider, selectedCategoryProvider, expensesProvider, selectedExpenseCategoryProvider, //
        linkItemsProvider, selectedLinkCategoryProvider, billsProvider, groceryProvider,
        selectedGroceryListProvider, grocerySelectBoughtProvider, searchQueryProvider, showFavoritesOnlyProvider,
      ]) {
        ref.watch(p);
      }
    }
    final selected = switch (_currentIndex) {
      0 => ref.read(selectedNotesProvider),
      1 => ref.read(selectedExpensesProvider),
      7 => ref.read(selectedBillsProvider),
      10 => ref.read(selectedGroceryProvider),
      _ => ref.read(selectedLinksProvider),
    };
    final visible = _visibleIds();
    return visible.isNotEmpty && visible.every(selected.contains);
  }

  void _toggleSelectAll() {
    final ids = _allVisibleSelected() ? <String>{} : _visibleIds();
    ref.read(isSelectionModeProvider.notifier).setState(true);
    switch (_currentIndex) {
      case 0:
        ref.read(selectedNotesProvider.notifier).selectAll(ids);
      case 1:
        ref.read(selectedExpensesProvider.notifier).selectAll(ids);
      case 7:
        ref.read(selectedBillsProvider.notifier).selectAll(ids);
      case 10:
        ref.read(selectedGroceryProvider.notifier).selectAll(ids);
      default:
        ref.read(selectedLinksProvider.notifier).selectAll(ids);
    }
  }

  /// How many of the selected expenses are EMIs of a loan in Bills.
  int _selectedEmiCount() {
    final selected = ref.read(selectedExpensesProvider);
    final bills = ref.read(billsProvider);
    return ref.read(expensesProvider).where((e) {
      if (!selected.contains(e.id)) return false;
      final loan = EmiTotals.loanFor(e.category, bills);
      return loan != null && EmiTotals.isEmi(e, loan);
    }).length;
  }

  void _deleteSelectedNotes() {
    final selectedIds = ref.read(selectedNotesProvider).toList();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Notes?'),
        content: Text('Move ${selectedIds.length} note${selectedIds.length == 1 ? '' : 's'} to Recycle Bin?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () {
            ref.read(selectedNotesProvider.notifier).clear();
            ref.read(isSelectionModeProvider.notifier).setState(false);
            Navigator.pop(context);
            deleteNotesWithUndo(this.context, ref, selectedIds, confirm: false);
          }, child: const Text('Delete', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
  }

  void _deleteSelectedExpenses() {
    final selectedIds = ref.read(selectedExpensesProvider).toList();
    final emis = _selectedEmiCount();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(emis > 0 ? 'Delete loan EMIs?' : 'Delete Expenses?'),
        content: Text('${emis > 0 ? '⚠️ $emis of these ${emis == 1 ? 'is a loan EMI' : 'are loan EMIs'}. Your loan totals in Expenses will change.\n\n' : ''}'
            'Move ${selectedIds.length} expense${selectedIds.length == 1 ? '' : 's'} to Recycle Bin?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () {
            ref.read(expensesProvider.notifier).deleteExpenses(selectedIds);
            ref.read(selectedExpensesProvider.notifier).clear();
            ref.read(isSelectionModeProvider.notifier).setState(false);
            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${selectedIds.length} expense${selectedIds.length == 1 ? '' : 's'} moved to Recycle Bin')));
          }, child: const Text('Delete', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
  }

  void _deleteSelectedLinks() {
    final selectedIds = ref.read(selectedLinksProvider).toList();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Links?'),
        content: Text('Move ${selectedIds.length} link${selectedIds.length == 1 ? '' : 's'} to Recycle Bin?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () {
            ref.read(linkItemsProvider.notifier).deleteLinks(selectedIds);
            ref.read(selectedLinksProvider.notifier).clear();
            ref.read(isSelectionModeProvider.notifier).setState(false);
            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${selectedIds.length} link${selectedIds.length == 1 ? '' : 's'} moved to Recycle Bin')));
          }, child: const Text('Delete', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
  }


  void _deleteSelectedBills() {
    final selectedIds = ref.read(selectedBillsProvider).toList();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Bills?'),
        content: Text('Permanently delete ${selectedIds.length} bill${selectedIds.length == 1 ? ' and its' : 's and their'} reminders?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () {
            final removed = ref.read(billsProvider).where((b) => selectedIds.contains(b.id)).toList();
            ref.read(selectedBillsProvider.notifier).clear();
            ref.read(isSelectionModeProvider.notifier).setState(false);
            Navigator.pop(context);
            deleteBillsWithUndo(this.context, ref, removed, confirm: false);
          }, child: const Text('Delete', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
  }

  void _moveSelectedNotes() {
    final selectedIds = ref.read(selectedNotesProvider).toList();
    final categories = ref.read(categoriesProvider);
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Move ${selectedIds.length} Note${selectedIds.length == 1 ? '' : 's'}'),
        content: SizedBox(width: double.maxFinite, child: ListView.builder(shrinkWrap: true, itemCount: categories.length, itemBuilder: (context, index) {
          final cat = categories[index];
          return ListTile(title: Text(cat), leading: const Icon(Icons.folder_outlined), onTap: () {
            ref.read(notesProvider.notifier).moveNotes(selectedIds, cat);
            ref.read(selectedNotesProvider.notifier).clear();
            ref.read(isSelectionModeProvider.notifier).setState(false);
            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${selectedIds.length} note${selectedIds.length == 1 ? '' : 's'} moved to $cat')));
          });
        })),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
      ),
    );
  }

  void _moveSelectedExpenses() {
    final selectedIds = ref.read(selectedExpensesProvider).toList();
    final categories = ref.read(expenseCategoriesProvider).where((c) => c != 'All').toList();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Move ${selectedIds.length} Expense${selectedIds.length == 1 ? '' : 's'}'),
        content: SizedBox(width: double.maxFinite, child: ListView.builder(shrinkWrap: true, itemCount: categories.length, itemBuilder: (context, index) {
          final cat = categories[index];
          return ListTile(title: Text(cat), leading: const Icon(Icons.account_balance_wallet_outlined), onTap: () {
            ref.read(expensesProvider.notifier).moveExpenses(selectedIds, cat);
            ref.read(selectedExpensesProvider.notifier).clear();
            ref.read(isSelectionModeProvider.notifier).setState(false);
            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${selectedIds.length} expense${selectedIds.length == 1 ? '' : 's'} moved to $cat')));
          });
        })),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
      ),
    );
  }

  void _moveSelectedLinks() {
    final selectedIds = ref.read(selectedLinksProvider).toList();
    final categories = ref.read(linkCategoriesProvider).where((c) => c != 'All').toList();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Move ${selectedIds.length} Link${selectedIds.length == 1 ? '' : 's'}'),
        content: SizedBox(width: double.maxFinite, child: ListView.builder(shrinkWrap: true, itemCount: categories.length, itemBuilder: (context, index) {
          final cat = categories[index];
          return ListTile(title: Text(cat), leading: const Icon(Icons.link_outlined), onTap: () {
            ref.read(linkItemsProvider.notifier).moveLinks(selectedIds, cat);
            ref.read(selectedLinksProvider.notifier).clear();
            ref.read(isSelectionModeProvider.notifier).setState(false);
            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${selectedIds.length} link${selectedIds.length == 1 ? '' : 's'} moved to $cat')));
          });
        })),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
      ),
    );
  }

  Future<void> _handleSyncAnimation() async {
    if (_isSyncing) return;
    setState(() => _isSyncing = true);
    _syncAnimationController.repeat();
    await _exportData();
    await Future.delayed(const Duration(seconds: 1));
    if (mounted) {
      setState(() => _isSyncing = false);
      _syncAnimationController.stop();
      _syncAnimationController.reset();
    }
  }

  Future<void> _exportData() async {
    final vaultPath = await ref.read(vaultServiceProvider).getVaultPath();
    if (vaultPath == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please select a vault folder first')));
      return;
    }
    try {
      await ref.read(vaultServiceProvider).exportToFolders(
        vaultPath, 
        ref.read(notesProvider), 
        ref.read(categoriesProvider), 
        ref.read(expensesProvider),
        ref.read(linkItemsProvider),
        ref.read(tablesProvider),
      );
      // Fuel + service history go to mileage_backup/ (was never called before).
      await ref.read(fuelEntriesProvider.notifier).ready;
      await ref.read(vaultServiceProvider).exportMileageToFolders(
        vaultPath,
        ref.read(fuelEntriesProvider),
        ref.read(serviceEntriesProvider),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('last_sync_timestamp_ms', DateTime.now().millisecondsSinceEpoch);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sync complete!')));
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sync failed: $e')));
    }
  }

  Future<void> _pickVaultFolder() async {
    final storageGranted = await Permission.storage.request().isGranted;
    final manageGranted = await Permission.manageExternalStorage.request().isGranted;
    if (!storageGranted && !manageGranted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Storage permission is required to pick a folder.')),
        );
      }
      return;
    }
    String? selectedDirectory = await FilePicker.getDirectoryPath();
    if (selectedDirectory != null) {
      await ref.read(vaultServiceProvider).setVaultPath(selectedDirectory);
      // Bring Docs back from this folder if the app has none; otherwise save a copy into it.
      if (await DocsVaultBackup.restoreIfEmpty()) {
        await DocumentProvider.current?.reload();
      } else {
        DocsVaultBackup.scheduleSave();
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('last_sync_timestamp_ms', DateTime.now().millisecondsSinceEpoch);
      ref.invalidate(vaultPathProvider);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Vault connected to: $selectedDirectory')));
    } else {
      // User cancelled — remind them a folder is required
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No folder selected. Please pick a folder to continue.'),
            duration: Duration(seconds: 3),
          ),
        );
      }
    }
  }

  Future<void> _importData() async {
    if (await Permission.storage.request().isGranted || await Permission.manageExternalStorage.request().isGranted) {
      String? selectedDirectory = await FilePicker.getDirectoryPath();
      if (selectedDirectory != null) {
        showDialog(context: context, barrierDismissible: false, builder: (context) => const Center(child: CircularProgressIndicator()));
        try {
          final data = await ref.read(vaultServiceProvider).importFromFolders(selectedDirectory);
          final importedNotes = data['notes'] as List<Note>;
          final importedCategories = data['categories'] as List<String>;
          final importedExpenses = (data['expenses'] as List<dynamic>? ?? []).map((e) => Expense.fromJson(e)).toList();
          final importedExpenseCategories = data['expenseCategories'] as List<String>? ?? [];
          final importedLinks = (data['links'] as List<dynamic>? ?? []).map((l) => LinkItem.fromJson(l)).toList();
          final importedLinkCategories = data['linkCategories'] as List<String>? ?? [];
          final importedTables = (data['tables'] as List<dynamic>? ?? []).map((t) => VaultTable.fromJson(t)).toList();
          final importedTableCategories = data['tableCategories'] as List<String>? ?? [];
          
          if (importedNotes.isEmpty && importedExpenses.isEmpty && importedLinks.isEmpty && importedTables.isEmpty) { 
            Navigator.pop(context); 
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No data found to import'))); 
            return; 
          }

          // Register categories
          for (final cat in importedCategories) {
            ref.read(categoriesProvider.notifier).addCategory(cat);
          }
          for (final cat in importedExpenseCategories) {
            ref.read(expenseCategoriesProvider.notifier).addCategory(cat);
          }
          for (final cat in importedLinkCategories) {
            ref.read(linkCategoriesProvider.notifier).addCategory(cat);
          }
          for (final cat in importedTableCategories) {
            ref.read(tableCategoriesProvider.notifier).addCategory(cat);
          }

          // Register items
          for (final note in importedNotes) {
            ref.read(notesProvider.notifier).addNote(note, dedupe: true);
          }
          if (importedExpenses.isNotEmpty) ref.read(expensesProvider.notifier).addExpenses(importedExpenses);
          if (importedLinks.isNotEmpty) {
            for (final link in importedLinks) {
              ref.read(linkItemsProvider.notifier).addLink(link);
            }
          }
          if (importedTables.isNotEmpty) {
            for (final table in importedTables) {
              ref.read(tablesProvider.notifier).addTable(table);
            }
          }

          // Import deleted items if present
          final deletedData = data['deletedData'] as Map<String, dynamic>?;
          if (deletedData != null) {
            final delNotes = (deletedData['notes'] as List<dynamic>? ?? []).map((n) => Note.fromJson(n)).toList();
            final delExps = (deletedData['expenses'] as List<dynamic>? ?? []).map((e) => Expense.fromJson(e)).toList();
            final delLinks = (deletedData['links'] as List<dynamic>? ?? []).map((l) => LinkItem.fromJson(l)).toList();
            
            if (delNotes.isNotEmpty) ref.read(deletedNotesProvider.notifier).addNotes(delNotes);
            if (delExps.isNotEmpty) ref.read(deletedExpensesProvider.notifier).addExpenses(delExps);
            if (delLinks.isNotEmpty) ref.read(deletedLinksProvider.notifier).addLinks(delLinks);
          }

          Navigator.pop(context);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Import successful!')));
        } catch (e) {
          Navigator.pop(context);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Import failed: $e')));
        }
      }
    }
  }

}

class SecuritySettingsDialog extends ConsumerStatefulWidget {
  const SecuritySettingsDialog({super.key});

  @override
  ConsumerState<SecuritySettingsDialog> createState() => _SecuritySettingsDialogState();
}

class _SecuritySettingsDialogState extends ConsumerState<SecuritySettingsDialog> {
  late TextEditingController _newPassController;
  late TextEditingController _verifyOldController;
  late FocusNode _newPassFocusNode;
  bool _isSettingNew = false;

  @override
  void initState() {
    super.initState();
    _newPassController = TextEditingController();
    _verifyOldController = TextEditingController();
    _newPassFocusNode = FocusNode();
    
    // Check initial state
    final currentLock = ref.read(lockProvider);
    _isSettingNew = currentLock.isEmpty;
  }

  @override
  void dispose() {
    _newPassController.dispose();
    _verifyOldController.dispose();
    _newPassFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentLock = ref.watch(lockProvider);
    final isSet = currentLock.isNotEmpty;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.security, color: Color(0xFF1D63D2)),
          const SizedBox(width: 8),
          const Text('Reset Password'),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!_isSettingNew) ...[
            const Text('Enter current passcode to change:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            TextField(
              controller: _verifyOldController,
              autofocus: true,
              obscureText: true,
              decoration: const InputDecoration(hintText: 'Current Passcode', border: OutlineInputBorder(), counterText: ''),
              keyboardType: TextInputType.number,
              maxLength: 7,
              onChanged: (val) {
                if (val == currentLock) {
                  setState(() {
                    _isSettingNew = true;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (_newPassFocusNode.canRequestFocus) {
                        _newPassFocusNode.requestFocus();
                      }
                    });
                  });
                }
              },
            ),
          ] else ...[
            Text(isSet ? 'Enter new 7-digit passcode:' : 'Set a new 7-digit passcode:', 
                 style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            TextField(
              controller: _newPassController,
              focusNode: _newPassFocusNode,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'New Passcode', border: OutlineInputBorder(), counterText: ''),
              keyboardType: TextInputType.number,
              maxLength: 7,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        if (_isSettingNew)
          TextButton(
            onPressed: () {
              if (_newPassController.text.length == 7) {
                ref.read(lockProvider.notifier).setLock(_newPassController.text);
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Passcode saved successfully')));
              } else {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Must be 7 digits')));
              }
            },
            child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
      ],
    );
  }
}

class _LiveClock extends StatefulWidget {
  const _LiveClock();

  @override
  State<_LiveClock> createState() => _LiveClockState();
}

class _LiveClockState extends State<_LiveClock> {
  late final Stream<DateTime> _clockStream;

  @override
  void initState() {
    super.initState();
    _clockStream = Stream.periodic(const Duration(seconds: 1), (_) => DateTime.now());
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DateTime>(
      stream: _clockStream,
      initialData: DateTime.now(),
      builder: (context, snapshot) {
        final now = snapshot.data ?? DateTime.now();
        final day = now.day;
        String suffix = 'th';
        if (day < 11 || day > 13) {
          switch (day % 10) {
            case 1: suffix = 'st'; break;
            case 2: suffix = 'nd'; break;
            case 3: suffix = 'rd'; break;
          }
        }
        return Text.rich(
          TextSpan(
            style: GoogleFonts.lexend(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.black87),
            children: [
              TextSpan(text: "$day$suffix ${DateFormat('MMMM yyyy | EEE | hh:mm').format(now)}"),
              TextSpan(
                text: DateFormat(':ss').format(now),
                style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w900, fontSize: 15),
              ),
              TextSpan(text: DateFormat(' a').format(now)),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.visible,
        );
      },
    );
  }
}
