import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';


import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../main_helpers.dart';
import '../models.dart';
import '../providers.dart';
import '../widgets/top_toast.dart';
import 'mileage_analytics.dart';
import '../widgets/hide_on_scroll.dart';
import '../widgets/one_hand.dart';

// ---------- Mileage View ----------
class MileageView extends ConsumerStatefulWidget {
  final Future<void> Function()? onGlobalSync;
  const MileageView({super.key, this.onGlobalSync});

  @override
  ConsumerState<MileageView> createState() => _MileageViewState();
}

class _MileageViewState extends ConsumerState<MileageView> {
  int _activeTab = 0; // 0 = Fuel, 1 = Service, 2 = Analytics
  late final PageController _pageController;
  bool _isSyncingLocal = false;
  static const _prefsKey = 'fuel_entries';
  static const _seededKey = 'fuel_seeded_v1';
  double? _lastServiceOdo;
  double? _nextServiceOdo;
  static const _tankKey = 'bike_tank_capacity';
  double _tankCapacity = 5.1;

  Future<void> _editTankCapacity() async {
    final controller = TextEditingController(text: _tankCapacity.toString());
    final value = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Fuel tank capacity'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(suffixText: 'L', helperText: 'Used for "petrol left before fill"'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final v = double.tryParse(controller.text.trim());
              if (v != null && v > 0) Navigator.pop(ctx, v);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (value == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_tankKey, value);
    ref.read(vaultServiceProvider).exportAppSettings();
    if (mounted) setState(() => _tankCapacity = value);
  }
  bool _isLoading = true;



  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _seedAndLoad();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _seedAndLoad() async {
    final prefs = await SharedPreferences.getInstance();
    final alreadySeeded = prefs.getBool(_seededKey) ?? false;
    // Wait for the vault to load first: seeding must never replace existing
    // history (a fresh install pointed at an old vault used to wipe it).
    final fuelNotifier = ref.read(fuelEntriesProvider.notifier);
    await fuelNotifier.ready;
    if (!mounted) return;
    // Sample history used to be written into every new, empty vault. That put
    // someone else's fuel log into a fresh install, so it is no longer seeded.
    if (!alreadySeeded) await prefs.setBool(_seededKey, true);
    if (!mounted) return;

    setState(() {
      _lastServiceOdo = prefs.getDouble('last_service_odo');
      _nextServiceOdo = prefs.getDouble('next_service_odo');
      _tankCapacity = prefs.getDouble(_tankKey) ?? 5.1;
      _isLoading = false;
    });
  }

  Future<void> _confirmAndDeleteService(ServiceEntry entry) async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Service?'),
        content: const Text('Are you sure you want to delete this service entry?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirm == true) {
      ref.read(serviceEntriesProvider.notifier).deleteEntry(entry.id);
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        showTopToast(context, 'Service entry deleted', icon: Icons.delete, color: kToastRed, actionLabel: 'UNDO', onAction: () => ref.read(serviceEntriesProvider.notifier).restoreEntry(entry));
      }
    }
  }

  Future<void> _confirmAndDelete(FuelEntry entry) async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Entry?'),
        content: const Text('Are you sure you want to delete this fuel entry?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      ref.read(fuelEntriesProvider.notifier).deleteEntry(entry);
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        showTopToast(context, 'Entry deleted', icon: Icons.delete, color: kToastRed, actionLabel: 'UNDO', onAction: () => ref.read(fuelEntriesProvider.notifier).restoreEntry(entry));
      }
    }
  }

  void _editEntry(FuelEntry oldEntry, FuelEntry newEntry) {
    ref.read(fuelEntriesProvider.notifier).updateEntry(oldEntry, newEntry);
  }

  // ---- Calculations ----
  /// Distance between the lowest and highest recorded odometer readings
  /// (0 = not recorded, so those entries are ignored).
  double _totalKm(List<FuelEntry> entries) {
    final odo = entries.where((e) => e.hasOdometer).map((e) => e.odometer).toList();
    if (odo.length < 2) return 0;
    return odo.reduce((a, b) => a > b ? a : b) - odo.reduce((a, b) => a < b ? a : b);
  }

  /// Highest valid recorded odometer reading (0 = not recorded).
  double _currentOdometer(List<FuelEntry> entries) {
    final odo = entries.where((e) => e.hasOdometer).map((e) => e.odometer);
    if (odo.isEmpty) return 0;
    return odo.reduce((a, b) => a > b ? a : b);
  }

  double _totalCost(List<FuelEntry> entries) {
    return entries.fold(0.0, (sum, e) => sum + e.rupees);
  }

  /// Average mileage (km/l) using the full-tank method: between two full
  /// fills, distance travelled ÷ all litres added after the first one (partial
  /// top-ups included). Entries saved before the "full tank" flag existed count
  /// as full fills. Fills without an odometer reading can't start or end a
  /// segment, but their litres are still counted.
  double? _averageMileage(List<FuelEntry> entries) => averageMileage(entries);

  void _exportData(List<FuelEntry> fuel, List<ServiceEntry> service) {
    if (fuel.isEmpty && service.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No data to export')));
      return;
    }
    
    final buffer = StringBuffer();
    buffer.writeln('Mileage & Service Export');
    buffer.writeln('======================\n');
    
    if (fuel.isNotEmpty) {
      buffer.writeln('FUEL HISTORY');
      buffer.writeln('------------');
      for (final entry in fuel.reversed) {
        buffer.writeln('Date: ${DateFormat('d MMM yyyy').format(_parseDate(entry.date))}');
        buffer.writeln('Odometer: ${entry.hasOdometer ? '${entry.odometer.toStringAsFixed(1)} km' : 'Not recorded'}');
        buffer.writeln('Amount Paid: ₹${entry.rupees.toStringAsFixed(0)}');
        if (entry.liters != null) buffer.writeln('Liters: ${entry.liters!.toStringAsFixed(2)} L');
        buffer.writeln('Refill Type: ${entry.isFullTank == false ? 'Partial' : 'Full Tank'}');
        if (entry.tripA != null) buffer.writeln('Trip A: ${entry.tripA!.toStringAsFixed(1)} km');
        if (entry.tripF != null) buffer.writeln('Trip F: ${entry.tripF!.toStringAsFixed(1)} km');
        if (entry.airFilled) buffer.writeln('Air Filled: Yes');
        if (entry.comments != null && entry.comments!.isNotEmpty) buffer.writeln('Comments: ${entry.comments}');
        buffer.writeln();
      }
    }
    
    if (service.isNotEmpty) {
      buffer.writeln('SERVICE HISTORY');
      buffer.writeln('---------------');
      for (final entry in service.reversed) {
        buffer.writeln('Date: ${DateFormat('d MMM yyyy').format(_parseDate(entry.date))}');
        buffer.writeln('Odometer: ${entry.odometer.toStringAsFixed(0)} km');
        buffer.writeln('Cost: ₹${entry.cost.toStringAsFixed(0)}');
        if (entry.comments != null && entry.comments!.isNotEmpty) buffer.writeln('Comments: ${entry.comments}');
        buffer.writeln();
      }
    }
    
    if (fuel.isNotEmpty) {
      buffer.writeln('\nTotal Distance: ${_totalKm(fuel).toStringAsFixed(0)} km');
      buffer.writeln('Total Cost: ₹${_totalCost(fuel).toStringAsFixed(0)}');
      final latest = latestMileage(fuel);
      if (latest != null) {
        buffer.writeln('Latest Mileage: ${latest.toStringAsFixed(1)} km/l');
      }
      final avg = _averageMileage(fuel);
      if (avg != null) {
        buffer.writeln('Average Mileage: ${avg.toStringAsFixed(1)} km/l');
      }
    }
    
    Share.share(buffer.toString(), subject: 'Mileage Tracker Data Export');
  }

  Future<void> _backupData() async {
    try {
      final fuel = ref.read(fuelEntriesProvider);
      final service = ref.read(serviceEntriesProvider);
      final data = {
        'fuel': fuel.map((e) => {
          ...e.toJson(),
          'refillType': e.isFullTank == false ? 'partial' : 'full',
        }).toList(),
        'service': service.map((e) => e.toJson()).toList(),
      };
      final raw = jsonEncode(data);
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/mileage_backup.json');
      await file.writeAsString(raw);
      await Share.shareXFiles([XFile(file.path)], text: 'Mileage Tracker Backup');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Backup failed: $e')));
    }
  }

  Future<void> _restoreData() async {
    try {
      FilePickerResult? result = await FilePicker.pickFiles(type: FileType.any);
      if (result != null && result.files.single.path != null) {
        final file = File(result.files.single.path!);
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        
        List<FuelEntry> importedFuel = [];
        List<ServiceEntry> importedService = [];
        
        if (decoded is List) {
          // Old format (only fuel)
          importedFuel = decoded.map((e) => FuelEntry.fromJson(e)).toList();
        } else if (decoded is Map) {
          // New format
          if (decoded['fuel'] != null) {
            importedFuel = (decoded['fuel'] as List).map((e) => FuelEntry.fromJson(e)).toList();
          }
          if (decoded['service'] != null) {
            importedService = (decoded['service'] as List).map((e) => ServiceEntry.fromJson(e)).toList();
          }
        }

        // Merge Fuel
        final currentFuel = ref.read(fuelEntriesProvider);
        final Map<String, FuelEntry> uniqueFuel = {};
        for (var e in currentFuel) { uniqueFuel['${e.date}_${e.odometer}'] = e; }
        for (var e in importedFuel) { uniqueFuel['${e.date}_${e.odometer}'] = e; }
        final mergedFuel = uniqueFuel.values.toList()..sort((a, b) => a.date.compareTo(b.date));
        ref.read(fuelEntriesProvider.notifier).setEntries(mergedFuel);

        // Merge Service
        if (importedService.isNotEmpty) {
          final currentService = ref.read(serviceEntriesProvider);
          final Map<String, ServiceEntry> uniqueService = {};
          for (var e in currentService) { uniqueService['${e.date}_${e.odometer}'] = e; }
          for (var e in importedService) { uniqueService['${e.date}_${e.odometer}'] = e; }
          final mergedService = uniqueService.values.toList()..sort((a, b) => a.date.compareTo(b.date));
          ref.read(serviceEntriesProvider.notifier).setEntries(mergedService);
        }

        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Data imported successfully')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Import failed: $e')));
    }
  }

  void _openSettings() {
    final odoController = TextEditingController(text: _lastServiceOdo?.toString() ?? '');
    final nextServiceController = TextEditingController(text: _nextServiceOdo?.toString() ?? '');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Service Details'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: odoController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Last Service Odometer (km)'),
            ),
            TextField(
              controller: nextServiceController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Next Service Odometer (km)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () async {
              final prefs = await SharedPreferences.getInstance();
              final odo = double.tryParse(odoController.text);
              final nextService = double.tryParse(nextServiceController.text);
              if (odo != null) {
                await prefs.setDouble('last_service_odo', odo);
              } else {
                await prefs.remove('last_service_odo');
              }
              if (nextService != null) {
                await prefs.setDouble('next_service_odo', nextService);
              } else {
                await prefs.remove('next_service_odo');
              }
              setState(() {
                _lastServiceOdo = odo;
                _nextServiceOdo = nextService;
              });
              if (mounted) Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildServiceList() {
    final services = ref.watch(serviceEntriesProvider);
    if (services.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.only(top: 40),
          child: Center(child: Text('No service history found', style: TextStyle(color: Colors.white70))),
        )
      ];
    }
    // The newest service by date (the list may be in any order).
    final latest = services.reduce((a, b) => _parseDate(b.date).isAfter(_parseDate(a.date)) ? b : a);
    return services.map((s) {
      final since = identical(s, latest) ? _timeSince(_parseDate(s.date), join: ' - ') : null;
      return Container(
        margin: const EdgeInsets.only(bottom: 8, left: 16, right: 16),
        decoration: BoxDecoration(
          color: const Color(0xFF0F1530),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white12),
        ),
        child: ListTile(
          onTap: () => _showAddServiceSheet(context, s),
          title: Text(DateFormat('d MMM yyyy').format(_parseDate(s.date)), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              Text('Service KM: ${s.odometer.toStringAsFixed(0)} km', style: const TextStyle(color: Colors.white70)),
              if (since != null) ...[
                const SizedBox(height: 4),
                Text(
                  since,
                  style: const TextStyle(color: Color(0xFF2DD4BF), fontWeight: FontWeight.w600),
                ),
              ],
              if (s.comments != null && s.comments!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(s.comments!, style: const TextStyle(fontStyle: FontStyle.italic, color: Colors.grey)),
              ],
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('₹${s.cost.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 14)),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                onPressed: () => _confirmAndDeleteService(s),
              ),
            ],
          ),
        ),
      );
    }).toList();
  }

  void _showAddServiceSheet(BuildContext context, ServiceEntry? entry) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF1E2336),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => AddServiceSheet(
        initialEntry: entry,
        onSave: (newEntry) async {
          if (entry == null) {
            ref.read(serviceEntriesProvider.notifier).addEntry(newEntry);
          } else {
            ref.read(serviceEntriesProvider.notifier).updateEntry(newEntry);
          }
          final prefs = await SharedPreferences.getInstance();
          await prefs.setDouble('last_service_odo', newEntry.odometer);
          await prefs.setDouble('next_service_odo', newEntry.nextServiceOdometer);
          setState(() {
            _lastServiceOdo = newEntry.odometer;
            _nextServiceOdo = newEntry.nextServiceOdometer;
          });
        },
      ),
    );
  }

  void _openEntrySheet({FuelEntry? entryToEdit}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF0F1530),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => AddEntrySheet(
        initialEntry: entryToEdit,
        onSave: (newEntry) {
          if (entryToEdit == null) {
            ref.read(fuelEntriesProvider.notifier).addEntry(newEntry);
          } else {
            ref.read(fuelEntriesProvider.notifier).updateEntry(entryToEdit, newEntry);
          }
        },
      ),
    );
  }

  /// Months and days from [from] until today, e.g. "2 months 5 days"
  /// (null when [from] is in the future).
  static String? _timeSince(DateTime from, {String join = ' '}) {
    final now = DateTime.now();
    final start = DateTime(from.year, from.month, from.day);
    final today = DateTime(now.year, now.month, now.day);
    if (start.isAfter(today)) return null;
    var months = today.month - start.month + 12 * (today.year - start.year);
    var days = today.day - start.day;
    if (days < 0) {
      months--;
      days += DateTime(today.year, today.month, 0).day; // days in the previous month
    }
    final parts = [
      if (months > 0) '$months month${months == 1 ? '' : 's'}',
      if (days > 0) '$days day${days == 1 ? '' : 's'}',
    ];
    return parts.isEmpty ? '0 days' : parts.join(join);
  }

  String _getBikeAgeString(List<FuelEntry> entries) {
    if (entries.isEmpty) return 'No data yet';
    // Entries are kept sorted by date, so the first one is the purchase/start date.
    final purchaseDate = DateTime.tryParse(entries.first.date) ?? DateTime.now();
    final result = _timeSince(purchaseDate, join: ' - ') ?? '0 days';

    return 'Purchased: ${DateFormat('MMM d, yyyy').format(purchaseDate)}\n$result';
  }

  String? _getAirFilledMessage(List<FuelEntry> entries) {
    try {
      final lastAirEntry = entries.lastWhere((e) => e.airFilled);
      final airDate = _parseDate(lastAirEntry.date);
      final now = DateTime.now();
      final diff = now.difference(airDate).inDays;
      if (diff >= 15) {
        return 'Air filled $diff days before';
      }
    } catch (_) {
      // No entry found with airFilled == true
    }
    return null;
  }

  Widget _buildServiceReminder(List<FuelEntry> entries) {
    if (entries.isEmpty) return const SizedBox.shrink();
    final withOdo = entries.where((e) => e.hasOdometer).toList();
    if (withOdo.isEmpty) return const SizedBox.shrink();
    final currentOdo = withOdo.last.odometer;
    final lastService = _lastServiceOdo;
    final nextService = _nextServiceOdo;
    if (lastService == null || nextService == null) {
      if (_isLoading) return const SizedBox.shrink();
      return Container(
        margin: const EdgeInsets.only(left: 16, right: 16, top: 16),
        padding: const EdgeInsets.all(12),
        // Tinted, not a solid light box: it has to sit on a dark screen too.
        decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.orange.withValues(alpha: 0.5))),
        child: const Text('Set Last & Next Service Odometer in Service Details to enable Reminders.',
            style: TextStyle(color: Colors.orange, fontWeight: FontWeight.bold)),
      );
    }
    
    final remaining = nextService - currentOdo;
    
    Color color = Colors.teal;
    String kmNum = remaining.abs().toStringAsFixed(0);
    String prefixText = 'Next service due in ';
    String suffixText = '';
    
    if (remaining <= 0) {
      color = Colors.red;
      prefixText = 'Service is OVERDUE by ';
      suffixText = '!';
    } else if (remaining < 300) {
      color = Colors.orange;
      prefixText = 'Next service due VERY SOON (';
      suffixText = ')';
    }

    return Container(
      margin: const EdgeInsets.only(left: 16, right: 16, top: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: color.withOpacity(0.1), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withOpacity(0.5))),
      child: Row(
        children: [
          Icon(Icons.build, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: TextStyle(color: color, fontWeight: FontWeight.bold),
                children: [
                  TextSpan(text: prefixText),
                  TextSpan(text: kmNum, style: const TextStyle(color: Colors.redAccent, fontSize: 15)),
                  TextSpan(text: ' km', style: TextStyle(color: color, fontSize: 15)),
                  TextSpan(text: suffixText),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }



  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(fuelEntriesProvider);
    final mileage = _averageMileage(entries);
    final tripStats = computeTripStats(entries);
    final latest = latestMileage(entries, tripStats: tripStats);
    final grouped = _groupByMonth(entries);
    final airMessage = _getAirFilledMessage(entries);

    return Scaffold(
      backgroundColor: const Color(0xFF080C1F),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleSpacing: 0,
        leading: IconButton(
          icon: const Icon(Icons.menu, color: Colors.white),
          onPressed: () => Scaffold.of(context).openDrawer(),
          tooltip: 'Menu',
        ),
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2.0),
                  child: Icon(Icons.two_wheeler, color: Colors.white70, size: 20),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _getBikeAgeString(entries),
                    style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.4, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
            if (airMessage != null) ...[
              const SizedBox(height: 4),
              Text(
                airMessage,
                style: const TextStyle(color: Colors.orangeAccent, fontSize: 14, fontWeight: FontWeight.bold),
              ),
            ]
          ],
        ),
        actions: [
            Builder(
              builder: (context) {
                return IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  icon: (_isSyncingLocal || ref.watch(localSyncingProvider))
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.sync, color: Colors.white),
                  onPressed: _isSyncingLocal
                    ? null 
                    : () {
                        verifyPasscode(context, ref, onSuccess: () async {
                          setState(() => _isSyncingLocal = true);
                          try {
                            if (widget.onGlobalSync != null) {
                              await widget.onGlobalSync!();
                              await Future.delayed(const Duration(seconds: 1));
                            }
                          } catch(e) {}
                          if (mounted) setState(() => _isSyncingLocal = false);
                        });
                      },
                  tooltip: _isSyncingLocal ? 'Syncing Local...' : 'Sync Local',
                );
              },
            ),
            PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, color: Colors.white),
            onSelected: (value) {
              if (value == 'settings') {
                _openSettings();
              } else if (value == 'share') _exportData(entries, ref.read(serviceEntriesProvider));
              else if (value == 'import') _restoreData();
              else if (value == 'export') _backupData();
            },
            color: const Color(0xFF0F1530),
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'settings', child: Text('Service Details', style: TextStyle(color: Colors.white))),
              const PopupMenuItem(value: 'share', child: Text('Share (Text)', style: TextStyle(color: Colors.white))),
              const PopupMenuItem(value: 'import', child: Text('Import Data (JSON)', style: TextStyle(color: Colors.white))),
              const PopupMenuItem(value: 'export', child: Text('Export Data (JSON)', style: TextStyle(color: Colors.white))),
            ],
          ),
        ],
      ),
      // When the space is short (one-hand mode moved the screen down), the whole
      // page scrolls instead of running out of room.
      body: LayoutBuilder(builder: (context, box) {
        final header = <Widget>[
          _buildServiceReminder(entries) ?? const SizedBox.shrink(),
          Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _statCard(
                          'Odometer',
                          '${_currentOdometer(entries).toStringAsFixed(0)} km',
                          Colors.teal,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _statCard(
                          'Total Cost',
                          '₹${_totalCost(entries).toStringAsFixed(0)}',
                          Colors.amber,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _statCard(
                          'Latest Mileage',
                          latest != null
                              ? '${latest.toStringAsFixed(1)} km/l'
                              : 'N/A',
                          Colors.lightBlueAccent,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _statCard(
                          'Average Mileage',
                          mileage != null
                              ? '${mileage.toStringAsFixed(1)} km/l'
                              : 'N/A',
                          Colors.deepPurple,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Container(
                      decoration: BoxDecoration(
                        color: Colors.white12,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: const EdgeInsets.all(4),
                      child: Row(
                        children: [
                          for (final (idx, label) in [(0, 'Fuel'), (1, 'Service'), (2, 'Analytics')])
                            Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  setState(() => _activeTab = idx);
                                  _pageController.animateToPage(
                                    idx,
                                    duration: const Duration(milliseconds: 300),
                                    curve: Curves.easeInOut,
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  decoration: BoxDecoration(
                                    color: _activeTab == idx ? Colors.deepPurple : Colors.transparent,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
          ),
        ];
        final pages =
              PageView(
                controller: _pageController,
                onPageChanged: (index) {
                  setState(() {
                    _activeTab = index;
                  });
                },
                children: [
                  ListView(
                    padding: const EdgeInsets.only(bottom: 100),
                    children: [
                      for (final month in grouped.keys)
                        _MonthSection(
                          month: month,
                          entries: grouped[month]!,
                          tripStats: tripStats,
                          tankCapacity: _tankCapacity,
                          onEditTank: _editTankCapacity,
                          onDelete: (entry) {
                            _confirmAndDelete(entry);
                          },
                          onEdit: (entry) {
                            _openEntrySheet(entryToEdit: entry);
                          },
                        ),
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.only(bottom: 100),
                    children: _buildServiceList(),
                  ),
                  const MileageAnalyticsView(),
                ],
              );
        if (box.maxHeight >= 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [...header, Expanded(child: pages)],
          );
        }
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [...header, SizedBox(height: box.maxHeight, child: pages)],
          ),
        );
      }),
      floatingActionButton: _activeTab == 2
          ? const OneHandButton()
          : HideOnScroll(key: ValueKey(_activeTab), child: WithOneHandButton(child: FloatingActionButton.extended(
              onPressed: () {
                if (_activeTab == 1) {
                  _showAddServiceSheet(context, null);
                } else {
                  _openEntrySheet();
                }
              },
              backgroundColor: Colors.teal,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: Text(_activeTab == 1 ? 'Add Service' : 'Add Fuel'),
            ))),
    );
  }

  Widget _statCard(String label, String value, Color color, {bool fullWidth = false}) {
    return Container(
      width: fullWidth ? double.infinity : null,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Map<String, List<FuelEntry>> _groupByMonth(List<FuelEntry> entries) {
    final Map<String, List<FuelEntry>> map = {};
    for (final e in entries.reversed) {
      final d = _parseDate(e.date);
      final key = DateFormat('MMMM yyyy').format(d);
      map.putIfAbsent(key, () => []).add(e);
    }
    return map;
  }
}

class _MonthSection extends StatelessWidget {
  final String month;
  final List<FuelEntry> entries;
  final Map<FuelEntry, ({double? kmsWent, double? petrolUsed, double? tripKms})> tripStats;
  final void Function(FuelEntry) onDelete;
  final void Function(FuelEntry) onEdit;
  final double tankCapacity;
  final VoidCallback onEditTank;

  const _MonthSection({
    required this.month,
    required this.entries,
    required this.tripStats,
    required this.tankCapacity,
    required this.onEditTank,
    required this.onDelete,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final totalKm = entries.length;
    final totalRupees = entries.fold(0.0, (s, e) => s + e.rupees);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF0F1530),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 6, offset: const Offset(0, 2))],
      ),
      child: ExpansionTile(
        title: Text(month, style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.bold)),
        subtitle: Text('$totalKm entr${totalKm == 1 ? 'y' : 'ies'} · ₹${totalRupees.toStringAsFixed(0)}', style: const TextStyle(color: Colors.white70)),
        children: [
          for (int i = 0; i < entries.length; i++) ...[
            if (i > 0)
              const Divider(height: 1, indent: 16, endIndent: 16, color: Colors.white12),
            ListTile(
              onTap: () => onEdit(entries[i]),
              title: Text(DateFormat('d MMM yyyy').format(_parseDate(entries[i].date)), style: const TextStyle(color: Colors.white)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 4),
                  Text(
                    entries[i].hasOdometer
                        ? 'Odometer : ${entries[i].odometer.toStringAsFixed(0)} km'
                        : 'Odometer : Not recorded',
                    style: TextStyle(color: entries[i].hasOdometer ? Colors.white70 : Colors.white54),
                  ),
                  if (tripStats[entries[i]]?.kmsWent != null)
                    Text(
                      'Kms went : +${tripStats[entries[i]]!.kmsWent!.toStringAsFixed(0)} km',
                      style: const TextStyle(color: Colors.tealAccent, fontWeight: FontWeight.w600),
                    ),
                  if (tripStats[entries[i]]?.petrolUsed != null && tripStats[entries[i]]?.tripKms != null)
                    Text(
                      'Petrol used : ${tripStats[entries[i]]!.petrolUsed!.toStringAsFixed(2)} L '
                      '(${(tripStats[entries[i]]!.tripKms! / tripStats[entries[i]]!.petrolUsed!).toStringAsFixed(1)} km/l)',
                      style: const TextStyle(color: Colors.lightBlueAccent, fontWeight: FontWeight.w600),
                    ),
                  if (entries[i].liters != null) Text('Liters filled : ${entries[i].liters!.toStringAsFixed(2)} L', style: const TextStyle(color: Colors.white70)),
                  if (entries[i].isFullTank == false)
                    const Text('Partial fill', style: TextStyle(color: Colors.orangeAccent)),
                  // Only meaningful for a fill to the brim: tank size − litres added.
                  if (entries[i].liters != null && entries[i].isFullTank != false)
                    GestureDetector(
                      onTap: onEditTank,
                      child: Text(
                        'Petrol left before fill : ${(tankCapacity - entries[i].liters!).clamp(0, tankCapacity).toStringAsFixed(2)} L'
                        ' (tank ${tankCapacity.toStringAsFixed(1)} L ✎)',
                        style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
                      ),
                    ),
                  if (entries[i].airFilled)
                    Row(
                      children: const [
                        Text('Air filled ', style: TextStyle(color: Colors.white70)),
                        Icon(Icons.check_circle, color: Colors.green, size: 16),
                      ],
                    ),
                  if (entries[i].tripA != null || entries[i].tripF != null)
                    Text(
                      [
                        if (entries[i].tripA != null) 'Trip A : ${entries[i].tripA!.toStringAsFixed(1)} km',
                        if (entries[i].tripF != null) 'Trip F : ${entries[i].tripF!.toStringAsFixed(1)} km',
                      ].join('  ·  '),
                      style: const TextStyle(color: Colors.white70),
                    ),
                  if (entries[i].comments != null && entries[i].comments!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      entries[i].comments!,
                      style: const TextStyle(fontStyle: FontStyle.italic, color: Colors.grey),
                    ),
                  ],
                ],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('₹${entries[i].rupees.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 13)),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                    onPressed: () => onDelete(entries[i]),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------- Add Entry Sheet ----------
class AddEntrySheet extends StatefulWidget {
  final void Function(FuelEntry) onSave;
  final FuelEntry? initialEntry;
  
  const AddEntrySheet({super.key, required this.onSave, this.initialEntry});

  @override
  State<AddEntrySheet> createState() => _AddEntrySheetState();
}

class _AddEntrySheetState extends State<AddEntrySheet> {
  final _formKey = GlobalKey<FormState>();
  DateTime _selectedDate = DateTime.now();
  final _odoController = TextEditingController();
  final _rupeesController = TextEditingController();
  final _litersController = TextEditingController();
  final _tripAController = TextEditingController();
  final _tripFController = TextEditingController();
  final _commentsController = TextEditingController();
  bool _airFilled = false;
  bool _partialRefill = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialEntry != null) {
      final entry = widget.initialEntry!;
      _selectedDate = _parseDate(entry.date);
      if (entry.hasOdometer) _odoController.text = entry.odometer.toString();
      _rupeesController.text = entry.rupees.toString();
      if (entry.liters != null) _litersController.text = entry.liters.toString();
      if (entry.tripA != null) _tripAController.text = entry.tripA.toString();
      if (entry.tripF != null) _tripFController.text = entry.tripF.toString();
      if (entry.comments != null) _commentsController.text = entry.comments!;
      _airFilled = entry.airFilled;
      _partialRefill = entry.isFullTank == false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 12,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Theme(
            data: Theme.of(context).copyWith(
              inputDecorationTheme: const InputDecorationTheme(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 8),
                labelStyle: TextStyle(color: Colors.white70, fontSize: 15),
                floatingLabelStyle: TextStyle(color: Colors.white, fontSize: 14),
                enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.initialEntry == null ? 'Add Fuel Entry' : 'Edit Fuel Entry',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _selectedDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null) setState(() => _selectedDate = picked);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.calendar_today, size: 14, color: Colors.white70),
                            const SizedBox(width: 6),
                            Text(
                              DateFormat('d MMM yyyy').format(_selectedDate),
                              style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _odoController,
                  autofocus: widget.initialEntry == null,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Odometer reading (km, optional)'),
                  style: const TextStyle(color: Colors.white),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) return null;
                    final n = _parseNum(v);
                    if (n == null || n < 0) return 'Enter valid odometer km';
                    return null;
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _rupeesController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: 'Amount paid (rs)'),
                        style: const TextStyle(color: Colors.white),
                        validator: (v) {
                          final n = _parseNum(v);
                          if (n == null || n < 0) return 'Enter amount';
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _litersController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: 'Liters filled'),
                        style: const TextStyle(color: Colors.white),
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) return null;
                          final n = _parseNum(v);
                          if (n == null || n <= 0) return 'Enter > 0 L';
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _tripAController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: 'Trip A (km, optional)'),
                        style: const TextStyle(color: Colors.white),
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) return null;
                          final n = _parseNum(v);
                          if (n == null || n < 0) return 'Enter valid km';
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _tripFController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: 'Trip F (km, optional)'),
                        style: const TextStyle(color: Colors.white),
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) return null;
                          final n = _parseNum(v);
                          if (n == null || n < 0) return 'Enter valid km';
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _commentsController,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(labelText: 'Comments (optional)'),
                  style: const TextStyle(color: Colors.white),
                  maxLines: 1,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        title: const Text('Partial refill', style: TextStyle(color: Colors.white, fontSize: 14.5)),
                        value: _partialRefill,
                        onChanged: (val) => setState(() => _partialRefill = val),
                        activeThumbColor: Colors.deepPurple,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        title: const Text('Air filled', style: TextStyle(color: Colors.white, fontSize: 14.5)),
                        value: _airFilled,
                        onChanged: (val) => setState(() => _airFilled = val),
                        activeThumbColor: Colors.deepPurple,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.deepPurple,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: () async {
                    if (_formKey.currentState!.validate()) {
                      if (widget.initialEntry != null) {
                        final confirm = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Update Entry?'),
                            content: const Text('Are you sure you want to update this fuel entry?'),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text('Cancel'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('Update', style: TextStyle(color: Colors.deepPurple)),
                              ),
                            ],
                          ),
                        );
                        if (confirm != true) return;
                      }

                      final liters = _litersController.text.trim().isEmpty
                          ? null
                          : _parseNum(_litersController.text);
                      final entry = FuelEntry(
                        date: DateFormat('yyyy-MM-dd').format(_selectedDate),
                        odometer: _odoController.text.trim().isEmpty
                            ? 0
                            : _parseNum(_odoController.text)!,
                        rupees: _parseNum(_rupeesController.text)!,
                        liters: liters,
                        tripA: _tripAController.text.trim().isEmpty ? null : _parseNum(_tripAController.text),
                        tripF: _tripFController.text.trim().isEmpty ? null : _parseNum(_tripFController.text),
                        comments: _commentsController.text.trim().isEmpty ? null : _commentsController.text.trim(),
                        airFilled: _airFilled,
                        isFullTank: liters == null
                            ? (_partialRefill ? false : null)
                            : !_partialRefill,
                      );
                      widget.onSave(entry);
                      Navigator.pop(context);
                    }
                  },
                  child: Text(widget.initialEntry == null ? 'Save Entry' : 'Update Entry', style: const TextStyle(color: Colors.white)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}


// ---------- Add Service Sheet ----------
class AddServiceSheet extends StatefulWidget {
  final void Function(ServiceEntry) onSave;
  final ServiceEntry? initialEntry;
  
  const AddServiceSheet({super.key, required this.onSave, this.initialEntry});

  @override
  State<AddServiceSheet> createState() => _AddServiceSheetState();
}

class _AddServiceSheetState extends State<AddServiceSheet> {
  final _formKey = GlobalKey<FormState>();
  DateTime _selectedDate = DateTime.now();
  final _odoController = TextEditingController();
  final _costController = TextEditingController();
  final _nextOdoController = TextEditingController();
  final _commentsController = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.initialEntry != null) {
      final entry = widget.initialEntry!;
      _selectedDate = _parseDate(entry.date);
      _odoController.text = entry.odometer.toString();
      _costController.text = entry.cost.toString();
      _nextOdoController.text = entry.nextServiceOdometer.toString();
      if (entry.comments != null) _commentsController.text = entry.comments!;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 12,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Theme(
            data: Theme.of(context).copyWith(
              inputDecorationTheme: const InputDecorationTheme(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 8),
                labelStyle: TextStyle(color: Colors.white70, fontSize: 15),
                floatingLabelStyle: TextStyle(color: Colors.white, fontSize: 14),
                enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.initialEntry == null ? 'Add Service' : 'Edit Service',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _selectedDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null) setState(() => _selectedDate = picked);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.calendar_today, size: 14, color: Colors.white70),
                            const SizedBox(width: 6),
                            Text(
                              DateFormat('d MMM yyyy').format(_selectedDate),
                              style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _odoController,
                        autofocus: widget.initialEntry == null,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: 'Service Odometer (km)'),
                        style: const TextStyle(color: Colors.white),
                        validator: (v) => _parseNum(v) == null ? 'Enter service km' : null,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _nextOdoController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: 'Next due (km)'),
                        style: const TextStyle(color: Colors.white),
                        validator: (v) => _parseNum(v) == null ? 'Enter next due km' : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _costController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Amount paid (rs)'),
                  style: const TextStyle(color: Colors.white),
                  validator: (v) => _parseNum(v) == null ? 'Enter amount' : null,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _commentsController,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(labelText: 'Comments (what was done)'),
                  style: const TextStyle(color: Colors.white),
                  maxLines: 1,
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.deepPurple,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: () {
                    if (_formKey.currentState!.validate()) {
                      final entry = ServiceEntry(
                        id: widget.initialEntry?.id ?? const Uuid().v4(),
                        date: DateFormat('yyyy-MM-dd').format(_selectedDate),
                        odometer: _parseNum(_odoController.text)!,
                        cost: _parseNum(_costController.text)!,
                        nextServiceOdometer: _parseNum(_nextOdoController.text)!,
                        comments: _commentsController.text.trim().isEmpty ? null : _commentsController.text.trim(),
                      );
                      widget.onSave(entry);
                      Navigator.pop(context);
                    }
                  },
                  child: Text(widget.initialEntry == null ? 'Save Service' : 'Update Service', style: const TextStyle(color: Colors.white)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Parses a user-typed number, accepting thousands separators ("1,250.5").
double? _parseNum(String? v) {
  if (v == null) return null;
  final cleaned = v.replaceAll(',', '').trim();
  if (cleaned.isEmpty) return null;
  return double.tryParse(cleaned);
}

/// Parses a stored yyyy-MM-dd date; malformed values fall back to today
/// instead of crashing the whole Mileage tab.
DateTime _parseDate(String value) => DateTime.tryParse(value) ?? DateTime.now();

/// See [_MileageViewState._averageMileage]. Top-level so it can be unit tested.
double? averageMileage(List<FuelEntry> entries) {
  double distance = 0, litres = 0, pending = 0;
  FuelEntry? lastFull;
  for (final e in entries) {
    final l = e.liters;
    if (l == null || l <= 0) continue;
    if (!e.hasOdometer) {
      if (lastFull != null) pending += l;
      continue;
    }
    final isFull = e.isFullTank ?? true;
    if (lastFull == null) {
      if (isFull) lastFull = e;
      continue;
    }
    pending += l;
    if (isFull) {
      final d = e.odometer - lastFull.odometer;
      if (d > 0) {
        distance += d;
        litres += pending;
      }
      lastFull = e;
      pending = 0;
    }
  }
  return litres > 0 ? distance / litres : null;
}

/// Computes per-entry distance since previous fill (`kmsWent`) and full-tank
/// segment fuel used (`petrolUsed` over `tripKms`).
Map<FuelEntry, ({double? kmsWent, double? petrolUsed, double? tripKms})> computeTripStats(List<FuelEntry> entries) {
  final result = Map<FuelEntry, ({double? kmsWent, double? petrolUsed, double? tripKms})>.identity();
  FuelEntry? prevOdo;
  FuelEntry? lastFull;
  double pending = 0;

  for (final e in entries) {
    double? kmsWent;
    if (e.hasOdometer) {
      if (prevOdo != null && e.odometer > prevOdo.odometer) {
        kmsWent = e.odometer - prevOdo.odometer;
      }
      prevOdo = e;
    }

    double? petrolUsed;
    double? tripKms;
    final l = e.liters;
    if (l != null && l > 0) {
      if (!e.hasOdometer) {
        if (lastFull != null) pending += l;
      } else {
        final isFull = e.isFullTank ?? true;
        if (lastFull == null) {
          if (isFull) lastFull = e;
        } else {
          pending += l;
          if (isFull) {
            final d = e.odometer - lastFull.odometer;
            if (d > 0 && pending > 0) {
              petrolUsed = pending;
              tripKms = d;
            }
            lastFull = e;
            pending = 0;
          }
        }
      }
    }

    if (kmsWent != null || petrolUsed != null) {
      result[e] = (kmsWent: kmsWent, petrolUsed: petrolUsed, tripKms: tripKms);
    }
  }
  return result;
}

/// Returns the mileage (km/l) of the most recent completed full-tank segment.
double? latestMileage(
  List<FuelEntry> entries, {
  Map<FuelEntry, ({double? kmsWent, double? petrolUsed, double? tripKms})>? tripStats,
}) {
  final stats = tripStats ?? computeTripStats(entries);
  for (final e in entries.reversed) {
    final s = stats[e];
    if (s != null && s.petrolUsed != null && s.tripKms != null && s.petrolUsed! > 0) {
      return s.tripKms! / s.petrolUsed!;
    }
  }
  return null;
}
