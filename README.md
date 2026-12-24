# 📶 Mobile Network Auditor (`wifi_audit_app`)

A Flutter mobile application for conducting structured Wi-Fi and network infrastructure audits across buildings and locations, measuring internet performance, and exporting formatted Excel and PDF reports.

---

## 📖 Overview

**Mobile Network Auditor** helps network technicians and auditors standardize site surveys and routine Wi-Fi checks. All audit templates, checklists, evidence images, and generated reports are stored locally on the device using SQLite and local file storage—no remote backend is required.

## ✨ Features

- 🏢 **Template & Site Management**: Create and manage reusable building sheets, audit locations, and target Wi-Fi networks (`TemplateManagerScreen`).
- 📋 **Structured Audit Checklists**: Perform location-by-location network checks, record access-point status, signal strength, and attach photo evidence (`ChecklistScreen`, `ChecklistDetailScreen`).
- 🚀 **Wi-Fi Telemetry & Speed Testing**: Measure download speed, upload speed, and ping latency using Cloudflare Anycast (primary), Singapore static mirrors (download failover), and LibreSpeed Tokyo (backup), alongside live Wi-Fi signal strength indicators (`AnalyzerScreen`, `SpeedtestService`).
- 📊 **Report Generation & Sharing**: Export daily or date-targeted audit results into multi-sheet Excel workbooks (`.xlsx`) and PDF documents, with built-in support for opening, printing, and sharing (`ReportGenerator`).
- 🗂️ **Audit History**: Browse past audit records and previously generated report files (`HistoryScreen`).

## 🛠️ Tech Stack

| Component | Technology / Package | Purpose |
| --- | --- | --- |
| 📱 Framework | Flutter & Dart (`^3.13.5`) | Cross-platform mobile UI (Material Design) |
| 🗄️ Local Database | `sqflite`, `path`, `path_provider` | SQLite persistence (`wifi_audit.db`, schema v4) |
| 🌐 Speed Testing | `http`, `cronet_http` | HTTPS requests to Cloudflare Anycast, Singapore mirrors, and LibreSpeed Tokyo backup |
| 📗 Excel Export | `syncfusion_flutter_xlsio` | Multi-sheet `.xlsx` report generation |
| 📄 PDF Export | `pdf`, `printing` | PDF report generation and printing |
| 🧰 File & Device Utilities | `file_picker`, `open_filex`, `share_plus`, `permission_handler`, `wakelock_plus`, `wifi_signal_strength_indicator`, `intl` | File handling, sharing, permissions, screen wakelock, and signal UI |

## 📁 Project Structure

```text
lib/
├── main.dart                          # App entry point, light theme, and named routes
├── controllers/
│   └── audit_state_controller.dart    # Shared application state
├── models/                            # Data models (buildings, locations, records, reports, telemetry)
├── screens/                           # UI screens (home, analyzer, checklist, history, template manager)
├── services/
│   ├── database_helper.dart           # SQLite schema, migrations, and queries
│   ├── speedtest_service.dart         # Priority HTTPS download/upload/ping tests
│   ├── report_generator.dart          # Excel (.xlsx) and PDF report generation
│   └── storage_service.dart           # Local file storage for exports and evidence
├── theme/
│   └── app_theme.dart                 # High-contrast light theme configuration
└── widgets/                           # Reusable UI components (evidence card, speed gauge, telemetry badge)
```

## 🚀 Getting Started

### 📋 Prerequisites

- Flutter SDK (Dart `^3.13.5`)
- Connected Android/iOS device or emulator
- 📍 Location permission enabled on the device (required by Android/iOS for live Wi-Fi details)
- 🌐 Internet connection (for running speed tests)

### ▶️ Installation & Running

```sh
flutter pub get
flutter run
```

### 🧪 Testing & Analysis

```sh
flutter test
flutter analyze
```

### 📦 Building a Release APK

```sh
flutter build apk --release
```

## 🔒 Data & Privacy

- 💾 All audit templates, records, evidence images, and exported reports are stored locally on the device.
- 🔐 Speed tests send HTTPS requests and test payloads to Cloudflare Anycast, Singapore mirrors (Hetzner, Vultr, Linode), and LibreSpeed Tokyo (A573).
- 📄 No license file is currently included in this repository.
