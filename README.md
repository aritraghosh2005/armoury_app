# ORCUS · ARMOURY

<div align="center">

```
  ____  _____   ____ _   _ ____        _    ____  __  __  ___  _   _ ______   __
 / __ \|  _ \ / ___| | | / ___|      / \  |  _ \|  \/  |/ _ \| | | |  _ \ \ / /
| |  | | |_) | |   | | | \___ \     / _ \ | |_) | |\/| | | | | | | | |_) \ V / 
| |__| |  _ <| |___| |_| |___) |   / ___ \|  _ <| |  | | |_| | |_| |  _ < | |  
 \____/|_| \_\\____|\___/|____/   /_/   \_\_| \_\_|  |_|\___/ \___/|_| \_\|_|  
```

**Tactical Offline Hardware Inventory & Asset Registry Engine**

[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white)](https://www.android.com)
[![Architecture](https://img.shields.io/badge/Architecture-Riverpod%20%2B%20SQLite-blueviolet)](https://riverpod.dev)
**1.1 release candidate** · [Deployment and upgrade guide](deploy/ARMOURY_PRODUCTION.md)

The public v1.0.0 download has a different package and signer. Use the approved team build for your installation.

</div>

## Table of Contents
- [Overview](#overview)
- [Key Features](#key-features)
- [Spaces & Organization](#spaces--organization)
- [Tactical Design System](#tactical-design-system)
- [User Guide](#user-guide)
  - [Download & Installation](#download--installation)
  - [App Walkthrough](#app-walkthrough)
  - [Inventory Download and Archive](#inventory-download-and-archive)
- [Developer Guide](#developer-guide)
  - [Tech Stack](#tech-stack)
  - [Architecture & Directory Structure](#architecture--directory-structure)
  - [Local Setup & Running](#local-setup--running)
  - [Testing](#testing)
  - [Building for Deployment](#building-for-deployment)
- [Troubleshooting & FAQ](#troubleshooting--faq)
- [Team Orcus](#team-orcus)

---

## Overview

Armoury tracks shared equipment on Android. SQLite keeps approved accounts working offline. Supabase provides authentication, device registration, private photos, and the shared change history. Queued changes sync when connectivity returns.

An invitation verifies an address. An administrator approves access separately. Viewers can browse inventory. Admins can edit stock, manage photos and review member requests. The single super admin also controls admin roles. Privileged sessions require a password and an authenticator.

The hosted catalog supplies initial inventory. APKs contain no inventory ZIP. Config exports a CSV and photos, and Archive keeps deleted records for seven days.

## Key Features

- **⚡ Offline-First Shared Catalog**: Reads and writes use local SQLite immediately; queued changes synchronize with the central catalog when online.
- **🖥️ Cyber-Tactical HUD Aesthetics**: Monospaced typography, optical glass morphing slabs, pure OLED black backgrounds, and subtle scanline aesthetics.
- **📦 4 Structured Workspaces (Spaces)**: Logical partitioning into **Home (Team Orcus)**, **Crate**, **Toolkit**, and **Cupboard**.
- **🔍 Instant Top Search HUD**: Local fuzzy filtering by title, subcategory, component ID, and domain categories (*Mechanical*, *Electrical*, *Others*).
- **📸 Local Media & Photo Attachments**: Attach reference schematics, component photos, and pinout diagrams directly to individual records.
- **🗄️ Inventory Download**: Download one ZIP containing a CSV list of active inventory details (including creation and latest-update timestamps) and the referenced component photos.
- **🌗 Seamless Pixel Dissolve Theme Switching**: Instant toggle between pitch-black OLED Dark Mode and architectural high-contrast Light Mode via a custom GPU pixel-dissolve shader transition.
- **📐 Responsive Sliding Configuration Pane**: Smooth 65% sliding optical glass settings slab with real-time telemetry inspection and database metrics.

---

## Spaces & Organization

The Armoury separates hardware into four dedicated operational namespaces:

| Workspace | Icon | Primary Purpose | Examples |
|---|---|---|---|
| **HOME (`TEAM ORCUS`)** | `[⌂]` | System Telemetry, Global Counts, & Full Master Registry | Summary metrics, total unit counts, master inventory rows |
| **CRATE** | `[▣]` | Structural & Raw Materials | Aluminum extrusions, acrylic sheets, motors, chassis parts |
| **TOOLKIT** | `[⌧]` | Reusable Tools & Diagnostic Gear | Soldering irons, multimeters, wire strippers, torque wrenches |
| **CUPBOARD** | `[≡]` | Consumables, Hardware, & Small Fasteners | M3/M4 hex bolts, heat-shrink tubing, capacitors, terminal blocks |

---

## Tactical Design System

Armoury features a custom design language inspired by military mission avionics and cyberpunk command consoles:

- **Typography**: Google `JetBrains Mono` across all labels, counters, and metadata readouts.
- **OLED Pure Black Palette**: Pitch black (`#000000`) background canvas paired with high-contrast architectural white (`#FFFFFF`) and slate accents (`#0F172A`).
- **Optical Glass Slabs**: Multi-layered backdrop filters with physical borders, inner glow shadows, and dynamic 3D scale transforms.
- **B&W Contrast Indicators**: Pure monochrome status badges and telemetry indicators for distraction-free night and workshop operation.

---

## User Guide

### Download & Installation

1. Keep your current installation. Finish syncing and export a ZIP with photos before changing phones or replacing an app. Preserve any unsynced changes separately.
2. Check the approved APK checksum and signer with the operator. Install the matching update on Android 7 or newer. Armoury Staging uses a separate package.
3. For a new invitation choose **Accept an invitation** and enter the invited address. For an already confirmed address choose **Send sign-in email**.
4. In the email, press and hold the action button, choose **Copy link**, then paste the unopened link into Armoury. If the email contains a code, enter it instead. Keep both private. A browser click may consume a link. If the invitation was already accepted, request a fresh sign-in email.
5. Wait for approval. Administrators use **Admin password sign-in** and an authenticator. Password recovery accepts the original reset link or a code. Enrolled factors remain mandatory.

### App Walkthrough

1. **Viewing Components**:
   - Swipe horizontally or tap bottom navigation items (`HOME`, `CRATE`, `TOOLKIT`, `CUPBOARD`) to jump between spaces.
2. **Adding Components**:
   - Tap **`+ ADD`** in the subheader.
   - Fill in Component Name, Subcategory, Quantity, Status, Domain (*Mechanical*, *Electrical*, *Others*), and optional photo.
   - Tap **`CONFIRM ENTRY >>`** to store.
3. **Searching & Filtering**:
   - Tap **`SEARCH_`** or **double-tap** anywhere on the header to reveal the Search HUD.
   - Filter by domain buttons or type freeform text to filter results instantly.
4. **Component Management**:
   - Tap any component card to view its detailed HUD sheet.
   - Adjust quantities with `[ - ]` and `[ + ]` or purge depleted entries.

### Inventory Download and Archive

Open Config and choose **DOWNLOAD INVENTORY + PHOTOS (.ZIP)** to save a package containing `inventory.csv` and an `images/` folder. The CSV includes relative photo-file references and does not expose internal component IDs. Deleted components move to **Archive** for seven days; the archive overview shows only name and quantity and provides restore and permanent-delete actions. The app syncs shared inventory between devices when online and continues accepting local changes offline.

---

## Developer Guide

### Tech Stack

- **Framework**: [Flutter](https://flutter.dev) (Dart 3.x)
- **State Management**: [Riverpod](https://riverpod.dev) (`flutter_riverpod`)
- **Database Engine**: [sqflite](https://pub.dev/packages/sqflite) (SQLite 3 C-library bindings)
- **File & Archive IO**: [path_provider](https://pub.dev/packages/path_provider), [archive](https://pub.dev/packages/archive), [file_picker](https://pub.dev/packages/file_picker)
- **Image Handling**: [image_picker](https://pub.dev/packages/image_picker) and account-scoped private photo caching
- **Typography** uses bundled JetBrains Mono.

---

### Architecture & Directory Structure

```
armoury_app/
├── android/               # Native Android Gradle configuration
├── assets/
│   ├── fonts/             # Bundled JetBrains Mono fonts and license
│   └── res/               # Logo artwork
├── lib/
│   ├── main.dart
│   ├── core/
│   │   ├── database/      # SQLite provider, DAOs, schema migrations
│   │   ├── filters/       # Inventory query rules
│   │   ├── repositories/  # Repository contracts and local implementations
│   │   ├── sync/          # API client, queued-operation pusher, change-feed puller, and coordinator
│   │   └── theme.dart
│   ├── models/            # Domain entities and value types
│   ├── providers/
│   │   ├── app_providers.dart # Infrastructure composition
│   │   └── viewmodels/    # Riverpod state and application orchestration
│   ├── screens/           # Auth gate and primary app screens
│   ├── services/          # Supabase Auth, MFA, media and backup services
│   └── widgets/           # Reusable presentation components
├── backend/               # Legacy FastAPI reference; not used by the Flutter app
├── test/                  # Flutter unit and widget regression tests
├── compose.yaml           # Legacy backend reference; not the production stack
└── README.md
```

The Flutter client follows MVVM: screens and widgets render state and send user actions to Riverpod ViewModels; repositories and DAOs own local inventory access; Supabase provides hosted Auth, Postgres, Storage, and RPC operations. The `backend/` and Compose files are legacy reference code only and are not used or deployed by the app.

---

### Local Setup & Running

Use the Flutter version pinned in the [validation workflow](.github/workflows/build_release.yml), JDK 21, the Android SDK, Node.js and Docker for local Supabase. Python 3.11 or newer runs the import checks.

~~~sh
flutter pub get --enforce-lockfile
npm ci
npx --no-install supabase start
npx --no-install supabase status
flutter run --dart-define=SUPABASE_URL=http://10.0.2.2:55421 --dart-define=SUPABASE_PUBLISHABLE_KEY="$LOCAL_PUBLISHABLE_KEY"
~~~

Set the LOCAL_PUBLISHABLE_KEY environment variable before running Flutter. Use a disposable local project and the Android emulator. Read local email in Mailpit. Use the publishable key from the local status output and keep privileged keys out of the app. FastAPI and Compose remain historical reference material.

### Testing

~~~sh
flutter analyze
flutter test
python -m unittest discover -s tool
npx --no-install supabase test db
~~~

The validation workflow also runs deployment checks, type-checks Edge Functions and exercises invitation, MFA, recovery, approval, sync and private photo access on a fresh local database. The smoke test creates disposable users. Never point it at a hosted environment.

### Building for Deployment

Follow the [production runbook](deploy/ARMOURY_PRODUCTION.md) for the protected Android build, operator-only inventory import and upgrade rehearsal. Confirm the backend, application ID, version code, signing certificate, ABI coverage and 16 KB compatibility before distributing a build.

## Troubleshooting & FAQ

- **A browser opened after I tapped a link.** Return to the app and request a fresh email. Paste the unopened link from the new message into Armoury. Never copy the browser address after a redirect.
- **I see a pending screen.** Email verification succeeded. An administrator still needs to approve your account.
- **An update cannot install.** Preserve the previous installation, exported ZIP and pending edits. Ask the operator to compare package IDs and signing certificates.
- **I am moving phones.** Finish syncing on the old phone first. Use your existing account on the new device, then check the catalog and photos before retiring the old phone.

## Team Orcus

Developed with precision by **Team Orcus**.  
For questions, bug reports, and contributions, open an issue on the [GitHub Repository](https://github.com/aritraghosh2005/armoury_app).
