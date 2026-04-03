import 'package:flutter/material.dart';
import 'package:universal_ble/universal_ble.dart';
import 'package:permission_handler/permission_handler.dart';
import 'device_page.dart';

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  List<BleDevice> devices = [];
  bool _isScanning = false;

  @override
  void initState() {
    super.initState();
    init();
  }

  Future<void> init() async {
    await requestPermissions();
    startScan();
  }

  Future<void> requestPermissions() async {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.location,
    ].request();
  }

  void startScan() {
    setState(() {
      _isScanning = true;
      devices.clear();
    });

    UniversalBle.startScan();

    UniversalBle.scanStream.listen((device) {
      if (!mounted) return;

      // Filter: only show ESP32 heart rate sensor
      // You can remove this filter to show all devices
      final name = device.name ?? '';
      if (!name.contains('blehr')) {
        return;
      }

      // prevent duplicates
      if (!devices.any((d) => d.deviceId == device.deviceId)) {
        setState(() {
          devices.add(device);
        });
      }
    });
  }

  Future<void> connectToDevice(BleDevice device) async {
    try {
      // Show loading
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );

      // ESP32 may need time to fully reset its BLE stack after advertising starts
      // Give it a moment before attempting connection
      await Future.delayed(const Duration(milliseconds: 1500));

      // Try up to 3 times in case ESP32 BLE stack isn't ready
      for (int attempt = 1; attempt <= 3; attempt++) {
        try {
          debugPrint("Connection attempt $attempt...");
          await UniversalBle.connect(
            device.deviceId,
            autoConnect: false,
          );
          debugPrint("Connected successfully on attempt $attempt");
          break;
        } catch (e) {
          if (attempt == 3) rethrow;
          debugPrint("Connection failed on attempt $attempt: $e, retrying...");
          await Future.delayed(const Duration(milliseconds: 1000));
        }
      }
      
      debugPrint("Connected successfully");

      if (!mounted) return;

      // Close loading dialog
      Navigator.of(context).pop();

      // Wait for dialog to close
      await Future.delayed(const Duration(milliseconds: 100));

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Connected to ${device.name ?? "Unknown"}")),
      );

      // Navigate to device detail page
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => DevicePage(device: device),
        ),
      );

      // When we return from DevicePage, stop scanning and go back to home
      if (mounted) {
        stopScan();
        Navigator.of(context).pop();
      }
    } catch (e) {
      debugPrint("Connection error: $e");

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

  void stopScan() {
    UniversalBle.stopScan();
    setState(() {
      _isScanning = false;
    });
  }

  @override
  void dispose() {
    stopScan();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Scan Devices"),
        actions: [
          if (_isScanning)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
        ],
      ),
      body: devices.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.bluetooth_searching, size: 64, color: Colors.grey),
                  const SizedBox(height: 16),
                  Text(
                    _isScanning ? 'Scanning for devices...' : 'No devices found',
                    style: const TextStyle(fontSize: 18, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  if (!_isScanning)
                    ElevatedButton.icon(
                      onPressed: startScan,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Scan Again'),
                    ),
                ],
              ),
            )
          : ListView.builder(
              itemCount: devices.length,
              itemBuilder: (context, index) {
                final d = devices[index];

                return ListTile(
                  leading: const Icon(Icons.bluetooth),
                  title: Text(d.name ?? "Unknown"),
                  subtitle: Text(d.deviceId),
                  trailing: d.name?.contains('blehr') ?? false
                      ? const Icon(Icons.favorite, color: Colors.red)
                      : null,
                  onTap: () => connectToDevice(d),
                );
              },
            ),
    );
  }
}
