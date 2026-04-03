import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:universal_ble/universal_ble.dart';
import '../providers/device_provider.dart';
import 'scan_page.dart';
import 'device_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  @override
  void initState() {
    super.initState();
    _loadSavedDevices();
  }

  Future<void> _loadSavedDevices() async {
    await context.read<DeviceProvider>().loadSavedDevices();
  }

  Future<void> _connectToDevice(SavedDevice device) async {
    // Show loading
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    final deviceId = device.deviceId;
    final deviceName = device.name;
    bool shouldNavigate = true;

    try {
      debugPrint("Connecting to $deviceId...");

      await UniversalBle.connect(
        deviceId,
        autoConnect: false,
      );

      debugPrint("Connected successfully");

      if (!mounted) return;
      shouldNavigate = true;

      // Close loading dialog
      Navigator.of(context).pop();

      if (!mounted) return;
      context.read<DeviceProvider>().setConnectedDevice(deviceId);

      // Snackbar may fail if widget is being disposed — silently ignore
      try {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Connected to $deviceName")),
        );
      } catch (_) {}

      if (shouldNavigate && mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => DevicePage(
              device: BleDevice(deviceId: deviceId, name: deviceName),
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint("Connection failed: $e");
      if (!mounted) return;

      // Close loading dialog — ignore if already dismissed
      try {
        Navigator.of(context).pop();
      } catch (_) {}

      // Snackbar may fail if widget is being disposed — silently ignore
      try {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("Connection failed: ${e.toString().substring(0, 100)}"),
              duration: const Duration(seconds: 4),
            ),
          );
        }
      } catch (_) {}
    }
  }

  Future<void> _removeDevice(SavedDevice device) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Remove Device'),
        content: Text('Remove "${device.name}" from saved devices?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final provider = context.read<DeviceProvider>();

    // Clear connection state
    provider.clearConnection();

    // Disconnect — fire and forget
    UniversalBle.disconnect(device.deviceId, timeout: const Duration(seconds: 5))
        .catchError((e) => debugPrint("Disconnect error: $e"));

    // Remove from saved — fire and forget (SharedPreferences persists)
    provider.removeDevice(device.deviceId);

    if (!mounted) return;
    try {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${device.name} removed')),
      );
    } catch (_) {}
  }

  void openScanPage(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const ScanPage(),
      ),
    ).then((_) {
      // Refresh when returning from scan page
      _loadSavedDevices();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('BLE Home'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: "Add Device",
            onPressed: () => openScanPage(context),
          ),
        ],
      ),
      body: Consumer<DeviceProvider>(
        builder: (context, provider, child) {
          if (provider.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }

          if (provider.savedDevices.isEmpty) {
            return const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.bluetooth_disabled, size: 64, color: Colors.grey),
                  SizedBox(height: 16),
                  Text(
                    'No saved devices',
                    style: TextStyle(fontSize: 18, color: Colors.grey),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Tap + to scan for devices',
                    style: TextStyle(fontSize: 14, color: Colors.grey),
                  ),
                ],
              ),
            );
          }

          return ListView.builder(
            itemCount: provider.savedDevices.length,
            padding: const EdgeInsets.all(8),
            itemBuilder: (context, index) {
              final device = provider.savedDevices[index];
              final isConnected = provider.isDeviceConnected(device.deviceId);

              return Card(
                margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                child: ListTile(
                  leading: Icon(
                    isConnected ? Icons.bluetooth_connected : Icons.bluetooth,
                    color: isConnected ? Colors.green : Colors.blue,
                  ),
                  title: Text(device.name),
                  subtitle: Text(
                    'Saved: ${device.savedAt.toString().substring(0, 16)}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isConnected)
                        const Chip(
                          label: Text('Connected', style: TextStyle(fontSize: 12, color: Colors.white)),
                          backgroundColor: Colors.green,
                          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 0),
                        ),
                      IconButton(
                        icon: const Icon(Icons.delete, color: Colors.red),
                        onPressed: () => _removeDevice(device),
                        tooltip: 'Remove device',
                      ),
                    ],
                  ),
                  onTap: () => _connectToDevice(device),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
