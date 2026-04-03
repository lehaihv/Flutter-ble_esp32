import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

class SavedDevice {
  final String deviceId;
  final String name;
  final DateTime savedAt;

  SavedDevice({
    required this.deviceId,
    required this.name,
    required this.savedAt,
  });

  Map<String, dynamic> toJson() {
    return {
      'deviceId': deviceId,
      'name': name,
      'savedAt': savedAt.toIso8601String(),
    };
  }

  factory SavedDevice.fromJson(Map<String, dynamic> json) {
    return SavedDevice(
      deviceId: json['deviceId'],
      name: json['name'],
      savedAt: DateTime.parse(json['savedAt']),
    );
  }
}

class DeviceProvider extends ChangeNotifier {
  List<SavedDevice> _savedDevices = [];
  String? _connectedDeviceId;
  bool _isLoading = true;

  List<SavedDevice> get savedDevices => _savedDevices;
  String? get connectedDeviceId => _connectedDeviceId;
  bool get isLoading => _isLoading;

  bool isDeviceConnected(String deviceId) {
    return _connectedDeviceId == deviceId;
  }

  Future<void> loadSavedDevices() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final devicesJson = prefs.getStringList('saved_devices') ?? [];
      _savedDevices = devicesJson
          .map((json) => SavedDevice.fromJson(jsonDecode(json)))
          .toList();
    } catch (e) {
      debugPrint('Error loading saved devices: $e');
      _savedDevices = [];
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> saveDevice(String deviceId, String name) async {
    try {
      // Check if device already exists
      final existingIndex = _savedDevices.indexWhere(
        (d) => d.deviceId == deviceId,
      );

      if (existingIndex >= 0) {
        // Update existing device
        _savedDevices[existingIndex] = SavedDevice(
          deviceId: deviceId,
          name: name,
          savedAt: DateTime.now(),
        );
      } else {
        // Add new device
        _savedDevices.add(SavedDevice(
          deviceId: deviceId,
          name: name,
          savedAt: DateTime.now(),
        ));
      }

      // Persist to SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final devicesJson = _savedDevices.map((d) => jsonEncode(d.toJson())).toList();
      await prefs.setStringList('saved_devices', devicesJson);
      
      notifyListeners();
    } catch (e) {
      debugPrint('Error saving device: $e');
    }
  }

  Future<void> removeDevice(String deviceId) async {
    try {
      _savedDevices.removeWhere((d) => d.deviceId == deviceId);
      
      // Persist to SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final devicesJson = _savedDevices.map((d) => jsonEncode(d.toJson())).toList();
      await prefs.setStringList('saved_devices', devicesJson);
      
      notifyListeners();
    } catch (e) {
      debugPrint('Error removing device: $e');
    }
  }

  void setConnectedDevice(String? deviceId) {
    _connectedDeviceId = deviceId;
    notifyListeners();
  }

  void clearConnection() {
    _connectedDeviceId = null;
    notifyListeners();
  }
}
