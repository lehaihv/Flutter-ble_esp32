import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:universal_ble/universal_ble.dart';
import '../providers/device_provider.dart';
import 'scan_page.dart';
import 'device_page.dart';
import 'dart:async';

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

    try {
      debugPrint("Connecting to ${device.deviceId}...");

      // autoConnect: false for direct connection attempt
      // autoConnect: true can hang on stale Android BLE cache entries
      await UniversalBle.connect(
        device.deviceId,
        autoConnect: false,
      );
      
      debugPrint("Connected successfully");

      if (!mounted) return;

      // Close loading dialog
      Navigator.of(context).pop();

      // Wait for dialog to close
      await Future.delayed(const Duration(milliseconds: 100));

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Connected to ${device.name}")),
      );

      // Navigate to device page
      if (mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => DevicePage(
              device: BleDevice(
                deviceId: device.deviceId,
                name: device.name,
              ),
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint("Connection failed: $e");
      
      if (!mounted) return;

      // Close loading dialog
      Navigator.of(context).pop();

      // Wait for dialog to close
      await Future.delayed(const Duration(milliseconds: 100));

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("Connection failed: ${e.toString().substring(0, 100)}"),
          duration: const Duration(seconds: 4),
        ),
      );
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
    final messenger = ScaffoldMessenger.of(context);

    // Clear connection state in provider first
    provider.clearConnection();
    debugPrint("Provider connection state cleared");

    // Force full BLE disconnect — retry until actually disconnected
    for (int attempt = 0; attempt < 3; attempt++) {
      try {
        debugPrint("Disconnect attempt ${attempt + 1}: ${device.deviceId}");
        await UniversalBle.disconnect(
          device.deviceId,
          timeout: const Duration(seconds: 5),
        );
        debugPrint("Disconnect attempt ${attempt + 1} completed without error");
      } catch (e) {
        debugPrint("Disconnect error (attempt ${attempt + 1}): $e");
      }

      // Verify the device is actually disconnected
      try {
        final state = await UniversalBle.getConnectionState(device.deviceId);
        debugPrint("Connection state after attempt ${attempt + 1}: $state");
        if (state == BleConnectionState.disconnected) {
          debugPrint("Device confirmed disconnected on attempt ${attempt + 1}");
          break;
        }
      } catch (e) {
        debugPrint("Get connection state error: $e");
        break;
      }

      debugPrint("Waiting 1s before retry...");
      await Future.delayed(const Duration(seconds: 1));
    }

    // Refresh Android BLE scanner state by briefly starting/stopping a scan
    // This clears Android's internal BLE cache and helps discover stale connections
    try {
      UniversalBle.startScan();
      await Future.delayed(const Duration(seconds: 2));
      UniversalBle.stopScan();
      await Future.delayed(const Duration(milliseconds: 500));
      debugPrint("BLE scanner state refreshed");
    } catch (e) {
      debugPrint("Scan refresh error (ignored): $e");
    }

    // Verify ESP32 is advertising by scanning for it
    debugPrint("Scanning to verify ESP32 is advertising: ${device.deviceId}");
    bool foundInScan = false;
    try {
      final completer = Completer<void>();
      final subscription = UniversalBle.scanStream.listen((bleDevice) {
        if (bleDevice.deviceId == device.deviceId) {
          debugPrint("✅ ESP32 FOUND in scan! Device: ${bleDevice.name ?? 'Unknown'}");
          foundInScan = true;
          if (!completer.isCompleted) completer.complete();
        }
      });

      UniversalBle.startScan();

      // Wait up to 10 seconds for the device to appear
      await completer.future.timeout(const Duration(seconds: 10));
      
      UniversalBle.stopScan();
      await subscription.cancel();
    } on TimeoutException {
      if (!foundInScan) {
        debugPrint("❌ ESP32 NOT FOUND in 10-second scan — NOT advertising after disconnect");
        debugPrint("   → ESP32 firmware may not restart advertising on disconnect");
        debugPrint("   → Check ESP32 onDisconnect callback for advertising->start()");
      }
    } catch (e) {
      debugPrint("Scan verification error: $e");
    }

    // Remove from saved devices
    await provider.removeDevice(device.deviceId);
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(foundInScan 
          ? '${device.name} removed'
          : '${device.name} removed — ESP32 not advertising (check firmware)'),
      ),
    );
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
