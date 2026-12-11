<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="My Mac icon">
</p>

<h1 align="center">My Mac</h1>

<p align="center">
  A native macOS app that finds the disk space developer tools quietly use up, and cleans it safely.
</p>

<p align="center">
  <a href="https://github.com/JasimIhsan/my-mac/actions/workflows/ci.yml"><img src="https://github.com/JasimIhsan/my-mac/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-blue" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Swift-5.9%2B-orange" alt="Swift 5.9+">
  <img src="https://img.shields.io/badge/UI-SwiftUI-informational" alt="SwiftUI">
</p>

---

Docker images, `node_modules`, Xcode DerivedData, Gradle caches, simulator runtimes and app caches can take tens of gigabytes without you noticing. My Mac scans for them, shows what each item is and how safe it is to remove, and cleans it item by item or in one click. It also uninstalls apps together with everything they leave in `~/Library` and `/Library`, and shows what is using your memory, CPU and ports, with a guarded way to stop it.

## Contents

- [Features](#features)
- [Install](#install)
- [Build from source](#build-from-source)
- [Updating](#updating)
- [Safety model](#safety-model)
- [Uninstaller](#uninstaller)
- [Activity](#activity)
- [Running in the background](#running-in-the-background)
- [Permissions](#permissions)
- [Project layout](#project-layout)
- [Contributing](#contributing)

## Features

| | |
|---|---|
| **Seven cleaners** | Docker, npm / Yarn / pnpm, `node_modules`, Xcode, Android / Gradle, other tools (Homebrew, CocoaPods, pip, Dart, JetBrains, Cargo) and System Data. [What each one touches →](docs/cleaners.md) |
| **Risk labels** | Every item is marked Safe, Caution or Danger, with the reason. Smart Clean picks only the Safe ones. |
| **Stale project detection** | `node_modules` and Cargo `target/` folders are pre-selected only for projects untouched for 30+ days (configurable). |
| **Trash or permanent** | Choose for each clean. Permanent deletion asks for Touch ID or your password. |
| **App Uninstaller** | Removes an app with its caches, preferences, containers, launch agents, `/Library` files and installer receipts, and finds leftovers of apps you already deleted. |
| **Activity monitor** | Memory, CPU, processes and listening ports, a memory and CPU history, and suggestions for what to quit. Only your own programs can be stopped. |
| **System Data breakdown** | Explains what macOS counts as "System Data" and which parts can be freed. |
| **Battery & temperature** | Battery charge, health and cycles, chip, battery and SSD temperatures, and the apps using the most energy. |
| **Keep awake** | Stops the Mac sleeping for 15 minutes to 5 hours, or until you turn it off, from the menu bar. Can turn itself off on low battery. |
| **Developer utilities** | JSON formatter, JWT decoder, Base64 and URL encoding, timestamp converter, UUIDs and hashes. Nothing leaves your Mac. |
| **Tool updates** | Shows outdated Homebrew packages and apps, global npm packages and Rust, and updates them one at a time. Lists your installed language versions. |
| **Large & duplicate files** | Finds big files and identical copies in the folders you choose, and moves the ones you pick to the Trash. One copy of each is always kept. |
| **Services** | Starts, stops and restarts Homebrew services and Docker containers (whole Compose projects at once), from a page or the menu bar. |
| **Git accounts** | Switch GitHub CLI accounts from the menu bar. The Git Accounts page adds and removes accounts and sets the commit name and email for each. |
| **Menu bar extra** | Reclaimable space per category, RAM and CPU use, with Rescan and Smart Clean. |
| **Open at login** | Starts quietly in the menu bar, with no window or Dock icon. |
| **History and log** | Every command, deletion and refusal is logged; past cleanups are kept. |
| **In-app updater** | Rebuilds and reinstalls the app from its source folder in one click. |

## Install

Requirements: macOS 13 or later, Xcode 15 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
```

```bash
git clone https://github.com/JasimIhsan/my-mac.git
```

```bash
cd my-mac && scripts/install.sh
```

`scripts/install.sh` builds the Release configuration, quits any running copy, installs `/Applications/My Mac.app` (it only ever replaces a previous My Mac) and opens it. Add `--dmg` to also make `build/My Mac.dmg` for another Mac.

Local builds are ad-hoc signed, so macOS may ask again for folder access after each reinstall, and Full Disk Access has to be granted to `/Applications/My Mac.app`. On another Mac the first launch needs right-click → Open.

## Build from source

The Xcode project is generated from `project.yml` and isn't committed.

```bash
xcodegen generate
```

```bash
open MyMac.xcodeproj
```

Run the **MyMac** scheme (⌘R), or build and test from the command line:

```bash
xcodebuild -project MyMac.xcodeproj -scheme MyMac -derivedDataPath build build
```

```bash
xcodebuild -project MyMac.xcodeproj -scheme MyMac -derivedDataPath build test
```

Run `xcodegen generate` again after adding or removing files.

The app icon is drawn by `scripts/make-icon.swift`. To change it, edit the script and run:

```bash
swift scripts/make-icon.swift MyMac/Assets.xcassets/AppIcon.appiconset
```

## Updating

Click **Update** in the toolbar (also **My Mac → Check for Updates…** and Settings → Updates). The button turns blue when the source folder has something the installed app doesn't: new commits on the remote, local commits, or uncommitted edits.

Updating runs `git pull --ff-only` (when the remote has new commits), `xcodegen generate` and a Release `xcodebuild` in the source folder. The app then quits, and a small script replaces the installed bundle and relaunches it. If the copy fails, the old app is put back. If the build fails, the errors are shown and the installed app is left alone.

Each build records its source folder and git commit (`MyMacSourcePath` and `MyMacBuildCommit` in `MyMac/Info.plist`), which is how the app knows where to update from and whether it is current. Running `scripts/install.sh` again after a `git pull` works too.

## Safety model

- **Every deletion goes through [`PathValidator`](MyMac/Core/PathValidator.swift).** Each cleaner declares the folders it may delete in. A path is refused if:
  - it isn't absolute or contains `..`, or it doesn't exist;
  - it is outside the cleaner's allowed folders (compared component by component, so `~/CodeEvil` isn't inside `~/Code`);
  - it is reached through a symlinked parent, or is a symlink pointing outside the allowed folders;
  - it is a scan root, or a protected location (`/`, `/System`, `~`, `~/Library`, `~/Documents`, `~/Developer`, …);
  - for node_modules, it isn't named `node_modules`.
- **Confirmation sheet.** It lists every item before anything happens, with **Move to Trash** and **Delete Permanently**. Danger items, such as Docker volumes and device backups, need you to type `DELETE`.
- **Tool commands are shown.** Items removed by the tool's own command (`docker`, `npm cache clean`, `xcrun simctl`, …) show the exact command first.
- **Tool-reported folders are only trusted inside your home folder.** This covers `brew --cache`, `pip3 cache dir` and `pnpm store path`.
- **macOS's own files are never offered.** `com.apple.*` caches and system daemons are skipped.
- **Log.** The Log window shows every command, its output, and every deletion or refusal.

## Uninstaller

**Uninstaller** in the sidebar lists the apps in `/Applications` and `~/Applications` (not macOS's own apps) with their size and last use. Selecting one shows everything it keeps on the Mac, each with a checkbox:

- the app bundle;
- in `~/Library`: Application Support, Caches, Preferences, Saved Application State, Containers, Group Containers, HTTPStorages, WebKit, Cookies, Logs, crash reports, Launch agents and Application Scripts;
- in `/Library`: Application Support, Caches, Preferences, Logs, Launch agents and daemons, and Privileged helper tools;
- installer receipts (`pkgutil --pkgs`).

Files are matched by bundle ID, app name, vendor folder (`Google/Chrome`, `JetBrains/WebStorm2025.2`) and, for group containers, the developer's signing team. A file that better matches another installed app is left out, and shared developer containers are never ticked by default.

The app must be quit first. Launch agents and daemons are stopped with `launchctl bootout` before their files go. Files in `/Library`, root-owned bundles and receipts are removed in one step that macOS authorises with your administrator password.

**Leftovers of removed apps** lists bundle-ID-named files that no installed app uses: what's left of apps deleted in the Finder. They are marked Caution, because helpers and command-line tools can look the same.

## Activity

The **Activity** section in the sidebar has four pages:

- **Overview** — memory used and memory pressure, CPU per core, live charts for the last 10 minutes, and suggestions: apps using a lot of memory, processes holding the CPU, and development servers that have kept a port open for over a day.
- **Processes** — everything running, grouped by app and sortable by memory, CPU or name. System processes are hidden unless you turn them on.
- **Ports** — what is listening on each TCP (and optionally UDP) port. Ports published by Docker containers and Homebrew services are recognised, so freeing a port stops the right thing: `docker stop` for a container, `brew services stop` for a service, or quitting the program. Web servers can be opened in the browser.
- **RAM History** — memory and CPU recorded every 10 seconds while My Mac is open (also from the menu bar), shown over 1 hour, 24 hours or 7 days. Click the chart to see which apps were using memory at that moment. History is kept in `~/Library/Application Support/My Mac/activity.sqlite` for 7 days by default; recording, the number of days and clearing are in Settings.

### What can be stopped

Stopping is deny-by-default: anything My Mac can't identify as yours is locked.

| | Examples | What you can do |
|---|---|---|
| **Protected** | `kernel_task`, `launchd`, WindowServer, Finder, Dock, anything run by root or another user, programs in `/System`, `/usr`, `/sbin`, Apple-signed background programs, My Mac itself | Nothing (shown with a lock) |
| **Caution** | Shells, Homebrew services, helpers inside an app bundle (Docker, OrbStack), Apple developer tools, scripts run by `/usr/bin` interpreters | Quit, after a confirmation. No Force Quit. |
| **Allowed** | Your own apps and the dev servers you started (`node`, `python`, …) | Quit or Force Quit |

Right before stopping, My Mac reads the process again: if the PID now belongs to a different program, or the rules have changed, it does nothing. Apps are asked to quit the normal way first; other programs get `SIGTERM`, and `SIGKILL` only for Force Quit. Every stop is written to the Log.

## Running in the background

Turn on **Settings → Startup → Open My Mac at login**. If macOS asks, approve it in System Settings → General → Login Items.

At login My Mac appears only in the menu bar. RAM and CPU warnings, history and Git accounts run from the start; the disk scan waits until you first open the menu or the window, so logging in isn't slowed down. Choose **Open My Mac** in the menu for the full window.

⌘Q and the Dock's Quit only close the windows. Use **Quit** in the menu bar to stop My Mac.

Idle in the background it takes about 40–80 MB of memory and close to no CPU.

## Permissions

My Mac is not sandboxed and is meant to be distributed outside the App Store.

- It never reads `~/Library/Containers` or `~/Library/Group Containers`, because macOS would ask to let it "access data from other apps". The Docker/OrbStack disk size is estimated instead.
- None of the default locations need Full Disk Access. Reading `~/Documents` triggers macOS's own "Files and Folders" prompt.
- If a scan hits a folder it can't read, a banner offers to open System Settings → Privacy & Security → Full Disk Access.

## Project layout

```
project.yml                 XcodeGen spec
MyMac/App                   App entry, windows, menus, menu bar extra
MyMac/Core                  Cleaner protocol, ShellRunner, PathValidator, sizes, Docker parsing,
                            settings, log, history, uninstaller engine, Touch ID
MyMac/Core/Activity         Process sampling, stop policy, port scanning, history store
MyMac/Cleaners              One file per cleaner
MyMac/ViewModels            Scanning and cleaning, Uninstaller, updater, Activity
MyMac/Views                 SwiftUI views
MyMac/Assets.xcassets       App icon (generated by scripts/make-icon.swift)
MyMacTests                  Unit tests
scripts/install.sh          Build Release and install in /Applications
scripts/make-icon.swift     Draws the app icon
docs/                       Cleaner reference and README images
```

## Distribution

Local builds are ad-hoc signed with the hardened runtime on. To ship signed builds, set a Developer ID team and identity in `project.yml`, archive, and notarize with `xcrun notarytool`.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](.github/CONTRIBUTING.md). Anything that deletes files must go through `PathValidator` and come with tests.
