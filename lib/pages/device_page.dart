import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:universal_ble/universal_ble.dart';
import 'package:fl_chart/fl_chart.dart';
import 'dart:async';
import 'dart:typed_data';
import '../providers/device_provider.dart';

// ESP32 BLE UUIDs
class BleUuids {
  // Heart Rate Service
  static const String heartRateService = '0000180d-0000-1000-8000-00805f9b34fb';
  static const String heartRateMeasurement = '00002a37-0000-1000-8000-00805f9b34fb';
  static const String bodySensorLocation = '00002a38-0000-1000-8000-00805f9b34fb';

  // Device Information Service
  static const String deviceInfoService = '0000180a-0000-1000-8000-00805f9b34fb';
  static const String manufacturerName = '00002a29-0000-1000-8000-00805f9b34fb';
  static const String modelNumber = '00002a24-0000-1000-8000-00805f9b34fb';

  // Health Thermometer Service (Temperature)
  static const String temperatureService = '00001809-0000-1000-8000-00805f9b34fb';
  static const String temperatureMeasurement = '00002a1c-0000-1000-8000-00805f9b34fb';
}

class DevicePage extends StatefulWidget {
  final BleDevice device;

  const DevicePage({super.key, required this.device});

  @override
  State<DevicePage> createState() => _DevicePageState();
}

class _DevicePageState extends State<DevicePage> {
  List<BleService> services = [];
  
  // Current values
  int? _heartRate;
  double? _temperature;
  
  // Stream subscriptions for cleanup
  StreamSubscription<Uint8List>? _hrStreamSubscription;
  StreamSubscription<Uint8List>? _tempStreamSubscription;
  
  // Track if widget is disposed to prevent setState after dispose
  bool _isDisposed = false;
  
  // Track connection state for manual disconnect/reconnect
  bool _isManuallyDisconnected = false;  // Only true when user presses disconnect button
  
  // Store device ID for reconnection
  String get _deviceId => widget.device.deviceId;
  
  // Data for graphs - circular buffer of exactly 30 points
  final List<FlSpot> _heartRateData = [];
  final List<FlSpot> _temperatureData = [];
  static const int _maxDataPoints = 30;
  int _dataPointCounter = 0;  // Track total data points received

  @override
  void initState() {
    super.initState();
    _initializeDevice();
  }

  Future<void> _initializeDevice() async {
    // Save device to provider
    if (mounted) {
      final provider = context.read<DeviceProvider>();
      await provider.saveDevice(widget.device.deviceId, widget.device.name ?? 'Unknown');
      provider.setConnectedDevice(widget.device.deviceId);
    }
    
    await discoverServices();
    await _subscribeToHeartRate();
    await _subscribeToTemperature();
  }

  Future<void> discoverServices() async {
    try {
      services = await UniversalBle.discoverServices(widget.device.deviceId);
      if (!mounted) return;
      setState(() {});
    } catch (e) {
      debugPrint("Error discovering services: $e");
    }
  }

  Future<void> _subscribeToHeartRate() async {
    try {
      await UniversalBle.subscribeNotifications(
        widget.device.deviceId,
        BleUuids.heartRateService,
        BleUuids.heartRateMeasurement,
      );
      
      _hrStreamSubscription = UniversalBle.characteristicValueStream(
        widget.device.deviceId,
        BleUuids.heartRateMeasurement,
      ).listen((value) {
        if (mounted) {
          _parseHeartRate(value);
        }
      });
      
      debugPrint("Subscribed to Heart Rate");
    } catch (e) {
      debugPrint("Heart Rate subscription error: $e");
    }
  }

  Future<void> _subscribeToTemperature() async {
    try {
      await UniversalBle.subscribeNotifications(
        widget.device.deviceId,
        BleUuids.temperatureService,
        BleUuids.temperatureMeasurement,
      );
      
      _tempStreamSubscription = UniversalBle.characteristicValueStream(
        widget.device.deviceId,
        BleUuids.temperatureMeasurement,
      ).listen((value) {
        if (mounted) {
          _parseTemperature(value);
        }
      });
      
      debugPrint("Subscribed to Temperature");
    } catch (e) {
      debugPrint("Temperature subscription error: $e");
    }
  }

  void _parseHeartRate(Uint8List data) {
    if (data.length < 2) return;
    
    final flags = data[0];
    final is16Bit = (flags & 0x01) != 0;
    
    int hrValue;
    if (is16Bit) {
      hrValue = data[1] | (data[2] << 8);
    } else {
      hrValue = data[1];
    }
    
    if (!_isDisposed && mounted) {
      setState(() {
        _heartRate = hrValue;
        _dataPointCounter++;
        
        if (_heartRateData.length < _maxDataPoints) {
          // Phase 1: Fill the buffer - X position equals current index (0-29)
          final newSpot = FlSpot(_heartRateData.length.toDouble(), hrValue.toDouble());
          _heartRateData.add(newSpot);
        } else {
          // Phase 2: Buffer is full - shift all points left and add new at end
          // Remove first point
          _heartRateData.removeAt(0);
          // Rebuild all spots with X positions 0-28, then add new at position 29
          final newSpots = <FlSpot>[];
          for (int i = 0; i < _heartRateData.length; i++) {
            newSpots.add(FlSpot(i.toDouble(), _heartRateData[i].y));
          }
          // Add new data point at the end (position 29)
          newSpots.add(FlSpot((_maxDataPoints - 1).toDouble(), hrValue.toDouble()));
          _heartRateData.clear();
          _heartRateData.addAll(newSpots);
        }
      });
    }
    
    debugPrint("Heart Rate: $hrValue bpm (point #$_dataPointCounter)");
  }

  void _parseTemperature(Uint8List data) {
    if (data.length < 5) return;
    
    final mantissa = (data[1] & 0xFF) |
                     ((data[2] & 0xFF) << 8) |
                     ((data[3] & 0xFF) << 16);
    
    int signedMantissa = mantissa;
    if ((mantissa & 0x800000) != 0) {
      signedMantissa = mantissa | 0xFF000000;
    }
    
    int exponent = data[4];
    if ((data[4] & 0x80) != 0) {
      exponent = data[4] - 256;
    }
    
    final multiplier = _pow10(exponent);
    final tempValue = signedMantissa * multiplier;
    
    if (!_isDisposed && mounted) {
      setState(() {
        _temperature = tempValue;
        _dataPointCounter++;
        
        if (_temperatureData.length < _maxDataPoints) {
          // Phase 1: Fill the buffer - X position equals current index (0-29)
          final newSpot = FlSpot(_temperatureData.length.toDouble(), tempValue);
          _temperatureData.add(newSpot);
        } else {
          // Phase 2: Buffer is full - shift all points left and add new at end
          // Remove first point
          _temperatureData.removeAt(0);
          // Rebuild all spots with X positions 0-28, then add new at position 29
          final newSpots = <FlSpot>[];
          for (int i = 0; i < _temperatureData.length; i++) {
            newSpots.add(FlSpot(i.toDouble(), _temperatureData[i].y));
          }
          // Add new data point at the end (position 29)
          newSpots.add(FlSpot((_maxDataPoints - 1).toDouble(), tempValue));
          _temperatureData.clear();
          _temperatureData.addAll(newSpots);
        }
      });
    }
    
    debugPrint("Temperature: ${tempValue.toStringAsFixed(2)} °C (point #$_dataPointCounter)");
  }

  double _pow10(int exp) {
    if (exp >= 0) {
      return List.generate(exp, (_) => 10.0).fold(1.0, (a, b) => a * b);
    } else {
      return List.generate(-exp, (_) => 0.1).fold(1.0, (a, b) => a * b);
    }
  }

  bool _isCleaningUp = false;

  // Toggle disconnect/reconnect from device
  Future<void> _toggleConnection() async {
    if (_isManuallyDisconnected) {
      // RECONNECT - Just resubscribe since we kept the BLE connection alive
      debugPrint("User requested reconnect (resubscribing)...");
      
      try {
        // Show loading
        if (mounted) {
          showDialog(
            context: context,
            barrierDismissible: false,
            builder: (_) => const Center(child: CircularProgressIndicator()),
          );
        }
        
        // Small delay
        await Future.delayed(const Duration(milliseconds: 300));
        
        // Resubscribe to notifications (no need to reconnect - BLE connection is still alive)
        debugPrint("Resubscribing to notifications...");
        await _subscribeToHeartRate();
        await _subscribeToTemperature();
        
        setState(() {
          _isManuallyDisconnected = false;
        });
        
        // Close loading
        if (mounted) {
          Navigator.of(context).pop();
          
          // Show success message
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Reconnected successfully'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      } catch (e) {
        debugPrint("Reconnection error: $e");
        
        if (mounted) {
          // Close loading if still open
          try {
            Navigator.of(context).pop();
          } catch (_) {}
          
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Reconnection failed: $e'),
              duration: const Duration(seconds: 4),
            ),
          );
        }
      }
    } else {
      // DISCONNECT - Fully disconnect from BLE device
      debugPrint("User requested disconnect...");

      // Cancel subscriptions
      await _hrStreamSubscription?.cancel();
      await _tempStreamSubscription?.cancel();
      _hrStreamSubscription = null;
      _tempStreamSubscription = null;

      // Unsubscribe and disconnect from device
      try {
        await UniversalBle.unsubscribe(
          _deviceId,
          BleUuids.heartRateService,
          BleUuids.heartRateMeasurement,
        );
        await UniversalBle.unsubscribe(
          _deviceId,
          BleUuids.temperatureService,
          BleUuids.temperatureMeasurement,
        );
        await UniversalBle.disconnect(_deviceId, timeout: const Duration(seconds: 5));
        debugPrint("Disconnected from BLE device");
      } catch (e) {
        debugPrint("Disconnect error: $e");
      }

      // Clear connection state
      if (mounted) {
        context.read<DeviceProvider>().clearConnection();
      }

      setState(() {
        _isManuallyDisconnected = true;
      });

      // Show message
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Disconnected. Tap green button to reconnect.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _handleBackNavigation() async {
    // Prevent multiple calls
    if (_isCleaningUp) return;
    _isCleaningUp = true;

    // Store navigator before async operations
    final navigator = Navigator.of(context);

    // Cancel stream subscriptions immediately (prevents setState after dispose)
    await _hrStreamSubscription?.cancel();
    await _tempStreamSubscription?.cancel();
    _hrStreamSubscription = null;
    _tempStreamSubscription = null;

    // Unsubscribe from notifications
    try {
      await UniversalBle.unsubscribe(
        _deviceId,
        BleUuids.heartRateService,
        BleUuids.heartRateMeasurement,
      );
      await UniversalBle.unsubscribe(
        _deviceId,
        BleUuids.temperatureService,
        BleUuids.temperatureMeasurement,
      );
      debugPrint("Unsubscribed from notifications");
    } catch (e) {
      debugPrint("Unsubscribe error (ignored): $e");
    }

    // Fully disconnect BLE connection (ESP32 needs this to restart advertising)
    try {
      debugPrint("Disconnecting BLE: $_deviceId");
      await UniversalBle.disconnect(_deviceId, timeout: const Duration(seconds: 5));
      debugPrint("BLE disconnected");
    } catch (e) {
      debugPrint("Disconnect error (ignored): $e");
    }

    // Clear connection state
    if (mounted) {
      context.read<DeviceProvider>().clearConnection();
    }

    // Pop immediately for responsive UI
    if (mounted) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,  // Prevent default pop - we handle it manually
      onPopInvokedWithResult: (didPop, result) {
        // If already cleaning up, don't run again
        if (_isCleaningUp) return;
        
        // Pop was prevented by canPop: false, so we handle it now
        if (didPop) return;  // Already popped, nothing to do

        _handleBackNavigation();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.device.name ?? "Device"),
          actions: [
            // Disconnect/Reconnect button
            IconButton(
              icon: Icon(
                _isManuallyDisconnected ? Icons.power_off : Icons.power,
                color: _isManuallyDisconnected ? Colors.grey : Colors.green,
              ),
              onPressed: _toggleConnection,
              tooltip: _isManuallyDisconnected ? "Reconnect" : "Disconnect",
            ),
            // Refresh button (only when connected)
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: _isManuallyDisconnected ? null : discoverServices,
              tooltip: "Refresh Services",
            ),
          ],
        ),
        body: services.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Heart Rate Card
                    _buildValueCard(
                      title: 'Heart Rate',
                      value: _heartRate != null ? '$_heartRate bpm' : '--',
                      icon: Icons.favorite,
                      color: Colors.red,
                    ),
                    const SizedBox(height: 8),
                    
                    // Heart Rate Graph
                    _buildHeartRateGraph(),
                    const SizedBox(height: 16),

                    // Temperature Card
                    _buildValueCard(
                      title: 'Temperature',
                      value: _temperature != null
                          ? '${_temperature!.toStringAsFixed(2)} °C'
                          : '--',
                      icon: Icons.device_thermostat,
                      color: Colors.orange,
                    ),
                    const SizedBox(height: 8),
                    
                    // Temperature Graph
                    _buildTemperatureGraph(),
                    const SizedBox(height: 24),
                    
                    // Services List
                    const Text(
                      'Available Services',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...services.map((service) {
                      return _buildServiceTile(service);
                    }),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildValueCard({
    required String title,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Card(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 40, color: color),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      color: Colors.grey,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeartRateGraph() {
    // Keep X-axis bounds FIXED at 0-29 for stable display
    final minX = 0.0;
    final maxX = (_maxDataPoints - 1).toDouble();
    
    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Heart Rate History',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (_heartRateData.isNotEmpty)
                  Text(
                    'Last: ${_heartRateData.last.y.toInt()} bpm',
                    style: const TextStyle(
                      fontSize: 14,
                      color: Colors.red,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 150,
              child: _heartRateData.isEmpty
                  ? const Center(
                      child: Text(
                        'Waiting for data...',
                        style: TextStyle(color: Colors.grey),
                      ),
                    )
                  : LineChart(
                      LineChartData(
                        gridData: FlGridData(
                          show: true,
                          drawVerticalLine: true,
                          horizontalInterval: 20,
                          verticalInterval: 20,
                          getDrawingHorizontalLine: (value) {
                            return FlLine(
                              color: Colors.grey.shade300,
                              strokeWidth: 1,
                            );
                          },
                          getDrawingVerticalLine: (value) {
                            return FlLine(
                              color: Colors.grey.shade300,
                              strokeWidth: 1,
                            );
                          },
                        ),
                        titlesData: FlTitlesData(
                          show: true,
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 55,
                              getTitlesWidget: (value, meta) {
                                return Text(
                                  '${value.toInt()}',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                );
                              },
                            ),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 35,
                              getTitlesWidget: (value, meta) {
                                // Calculate fixed position index (0 to 6 for 7 labels)
                                final positionRatio = value / (_maxDataPoints - 1);
                                final labelIndex = (positionRatio * 6).round();
                                
                                // Only show label if value is close to expected position
                                final expectedRatio = labelIndex / 6;
                                if ((positionRatio - expectedRatio).abs() > 0.08) {
                                  return const SizedBox.shrink();
                                }
                                
                                // Calculate actual data point number at this fixed position
                                int dataPointNum;
                                if (_dataPointCounter <= _maxDataPoints) {
                                  // Phase 1: Still filling
                                  dataPointNum = (labelIndex / 6.0 * (_dataPointCounter - 1)).round();
                                } else {
                                  // Phase 2: Scrolling - calculate based on window
                                  final windowStart = _dataPointCounter - _maxDataPoints + 1;
                                  dataPointNum = windowStart + (labelIndex / 6.0 * (_maxDataPoints - 1)).round();
                                }
                                
                                // Don't show last label if it would overlap
                                if (labelIndex == 6 && _dataPointCounter > _maxDataPoints) {
                                  return const SizedBox.shrink();
                                }
                                
                                return Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    dataPointNum.toString(),
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        borderData: FlBorderData(
                          show: true,
                          border: Border.all(
                            color: Colors.grey.shade400,
                            width: 2,
                          ),
                        ),
                        minX: minX,
                        maxX: maxX,
                        minY: 30,
                        maxY: 190,
                        lineBarsData: [
                          LineChartBarData(
                            spots: _heartRateData,
                            isCurved: true,
                            color: Colors.red,
                            barWidth: 2.5,
                            isStrokeCapRound: true,
                            dotData: const FlDotData(show: false),
                            belowBarData: BarAreaData(
                              show: true,
                              color: Colors.red.withValues(alpha: 0.1),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTemperatureGraph() {
    // Keep X-axis bounds FIXED at 0-29 for stable display
    final minX = 0.0;
    final maxX = (_maxDataPoints - 1).toDouble();
    
    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Temperature History',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (_temperatureData.isNotEmpty)
                  Text(
                    'Last: ${_temperatureData.last.y.toStringAsFixed(2)}°C',
                    style: const TextStyle(
                      fontSize: 14,
                      color: Colors.orange,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 150,
              child: _temperatureData.isEmpty
                  ? const Center(
                      child: Text(
                        'Waiting for data...',
                        style: TextStyle(color: Colors.grey),
                      ),
                    )
                  : LineChart(
                      LineChartData(
                        gridData: FlGridData(
                          show: true,
                          drawVerticalLine: true,
                          horizontalInterval: 20,
                          verticalInterval: 1,
                          getDrawingHorizontalLine: (value) {
                            return FlLine(
                              color: Colors.grey.shade300,
                              strokeWidth: 1,
                            );
                          },
                          getDrawingVerticalLine: (value) {
                            return FlLine(
                              color: Colors.grey.shade300,
                              strokeWidth: 1,
                            );
                          },
                        ),
                        titlesData: FlTitlesData(
                          show: true,
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 55,
                              getTitlesWidget: (value, meta) {
                                return Text(
                                  value.toStringAsFixed(1),
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                );
                              },
                            ),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 35,
                              getTitlesWidget: (value, meta) {
                                // Calculate fixed position index (0 to 6 for 7 labels)
                                final positionRatio = value / (_maxDataPoints - 1);
                                final labelIndex = (positionRatio * 6).round();
                                
                                // Only show label if value is close to expected position
                                final expectedRatio = labelIndex / 6;
                                if ((positionRatio - expectedRatio).abs() > 0.08) {
                                  return const SizedBox.shrink();
                                }
                                
                                // Calculate actual data point number at this fixed position
                                int dataPointNum;
                                if (_dataPointCounter <= _maxDataPoints) {
                                  // Phase 1: Still filling
                                  dataPointNum = (labelIndex / 6.0 * (_dataPointCounter - 1)).round();
                                } else {
                                  // Phase 2: Scrolling - calculate based on window
                                  final windowStart = _dataPointCounter - _maxDataPoints + 1;
                                  dataPointNum = windowStart + (labelIndex / 6.0 * (_maxDataPoints - 1)).round();
                                }
                                
                                // Don't show last label if it would overlap
                                if (labelIndex == 6 && _dataPointCounter > _maxDataPoints) {
                                  return const SizedBox.shrink();
                                }
                                
                                return Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    dataPointNum.toString(),
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        borderData: FlBorderData(
                          show: true,
                          border: Border.all(
                            color: Colors.grey.shade400,
                            width: 2,
                          ),
                        ),
                        minX: minX,
                        maxX: maxX,
                        minY: 34,
                        maxY: 40,
                        lineBarsData: [
                          LineChartBarData(
                            spots: _temperatureData,
                            isCurved: true,
                            color: Colors.orange,
                            barWidth: 2.5,
                            isStrokeCapRound: true,
                            dotData: const FlDotData(show: false),
                            belowBarData: BarAreaData(
                              show: true,
                              color: Colors.orange.withValues(alpha: 0.1),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildServiceTile(BleService service) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        title: Text(
          _getServiceName(service.uuid),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(service.uuid),
        children: service.characteristics.map((char) {
          return ListTile(
            title: Text(
              _getCharacteristicName(char.uuid),
              style: const TextStyle(fontSize: 14),
            ),
            subtitle: Text(
              char.uuid,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            trailing: _buildPropertyIcons(char.properties),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildPropertyIcons(List<CharacteristicProperty> properties) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (properties.contains(CharacteristicProperty.read))
          const Icon(Icons.download, size: 18, color: Colors.blue),
        if (properties.contains(CharacteristicProperty.write))
          const Icon(Icons.upload, size: 18, color: Colors.green),
        if (properties.contains(CharacteristicProperty.notify) || 
            properties.contains(CharacteristicProperty.indicate))
          const Icon(Icons.wifi, size: 18, color: Colors.orange),
      ],
    );
  }

  String _getServiceName(String uuid) {
    switch (uuid.toLowerCase()) {
      case BleUuids.heartRateService:
        return 'Heart Rate Service';
      case BleUuids.deviceInfoService:
        return 'Device Information';
      case BleUuids.temperatureService:
        return 'Health Thermometer';
      default:
        return 'Custom Service';
    }
  }

  String _getCharacteristicName(String uuid) {
    switch (uuid.toLowerCase()) {
      case BleUuids.heartRateMeasurement:
        return 'Heart Rate Measurement';
      case BleUuids.bodySensorLocation:
        return 'Body Sensor Location';
      case BleUuids.manufacturerName:
        return 'Manufacturer Name';
      case BleUuids.modelNumber:
        return 'Model Number';
      case BleUuids.temperatureMeasurement:
        return 'Temperature Measurement';
      default:
        return 'Characteristic';
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    // Only cleanup if not already cleaned up by back button
    if (!_isCleaningUp) {
      // Cancel subscriptions but don't disconnect
      _hrStreamSubscription?.cancel();
      _tempStreamSubscription?.cancel();
    }
    // Reset manual disconnect state for next time
    _isManuallyDisconnected = false;
    super.dispose();
  }
}
