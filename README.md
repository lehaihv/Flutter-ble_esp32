# BLE ESP32 - Flutter Heart Rate & Temperature Monitor

A Flutter application that connects to an ESP32 device via Bluetooth Low Energy (BLE) to monitor real-time heart rate and temperature data with live graphs.

## Features

- 🔍 **BLE Device Scanning** — Automatically discovers nearby ESP32 devices advertising as `blehr`
- ❤️ **Heart Rate Monitoring** — Real-time heart rate data from ESP32 Heart Rate Service (UUID: `0x180D`)
- 🌡️ **Temperature Monitoring** — Real-time temperature readings from Health Thermometer Service (UUID: `0x1809`)
- 📊 **Live Graphs** — Rolling 30-point circular buffer graphs using `fl_chart`
- 💾 **Device Persistence** — Saves discovered devices locally using `shared_preferences`
- 🔌 **Smart Reconnection** — Disconnect/reconnect without losing BLE connection state
- 📱 **Cross-Platform** — Works on Android and iOS

## Getting Started

### Prerequisites

- Flutter SDK >= 3.11.4
- An ESP32 device running BLE firmware advertising as `blehr`
- Bluetooth-enabled Android or iOS device

### Installation

```bash
# Clone the repository
git clone <your-repo-url>
cd ble_esp32

# Install dependencies
flutter pub get

# Run the app
flutter run
```

### Permissions

The app requests the following permissions:
- **Bluetooth Scan** — Required to discover BLE devices
- **Bluetooth Connect** — Required to connect to BLE devices
- **Location** — Required on Android for BLE scanning

## Architecture

```
lib/
├── main.dart                 # App entry point with Provider setup
├── pages/
│   ├── home.dart             # Home page with saved devices
│   ├── scan_page.dart        # BLE device scanning & connection
│   └── device_page.dart      # Device dashboard with live graphs
└── providers/
    └── device_provider.dart  # Device persistence & state management
```

## Dependencies

| Package | Purpose |
|---------|---------|
| `universal_ble` | Cross-platform BLE communication |
| `permission_handler` | Runtime permission requests |
| `provider` | State management |
| `shared_preferences` | Local device storage |
| `fl_chart` | Real-time data visualization |

## BLE UUIDs

| Service/Characteristic | UUID |
|-----------------------|------|
| Heart Rate Service | `0x180D` |
| Heart Rate Measurement | `0x2A37` |
| Body Sensor Location | `0x2A38` |
| Device Information Service | `0x180A` |
| Health Thermometer Service | `0x1809` |
| Temperature Measurement | `0x2A1C` |

## License

This project is open source and available under the MIT License.
