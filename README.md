# My Mac

A native macOS app (SwiftUI, macOS 13+) that shows how much disk space developer tooling is using, and cleans it item by item or in one click. It is not sandboxed and is meant to be distributed outside the App Store.

## Build and run

Requirements: Xcode 15 or later (Swift 5.9+) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

```bash
open MyMac.xcodeproj
```

Run the **MyMac** scheme (⌘R). From the command line:

```bash
xcodebuild -project MyMac.xcodeproj -scheme MyMac -derivedDataPath build build
```

```bash
open "build/Build/Products/Debug/My Mac.app"
```

Run the unit tests:

```bash
xcodebuild -project MyMac.xcodeproj -scheme MyMac -derivedDataPath build test
```

`MyMac.xcodeproj` is generated from `project.yml` and is not committed. Run `xcodegen generate` again after adding or removing files.

### Install in /Applications

```bash
scripts/install.sh
```

This builds the Release configuration, quits any running copy, installs `/Applications/My Mac.app` (it only ever replaces a previous My Mac) and opens it. Run it again after pulling changes to update. Add `--dmg` to also make `build/My Mac.dmg` for another Mac.

macOS ties privacy permissions to the app's signature, and local builds are ad-hoc signed, so after each reinstall macOS may ask again for folder access, and Full Disk Access has to be granted to `/Applications/My Mac.app`.

### Updating from inside the app

The **Update** button in the toolbar (also **My Mac → Check for Updates…** and Settings → Updates) compares the installed build with its source folder. Each build records the folder it was built from and its git commit (`MyMacSourcePath` and `MyMacBuildCommit` in `MyMac/Info.plist`, filled in by `scripts/install.sh` and by the updater). An update is available when the folder has newer commits or uncommitted edits, or when its branch tracks a remote with new commits.

Updating runs `git pull --ff-only` (only when the remote has new commits), `xcodegen generate`, and a Release `xcodebuild` in the source folder, then quits the app. A small script waits for it to exit, replaces the installed bundle (putting the old one back if the copy fails) and opens the new version. Build errors are shown in the sheet and the Log, and the installed app is left alone.

The app icon is drawn by `scripts/make-icon.swift`. To change it, edit the script and run:

```bash
swift scripts/make-icon.swift MyMac/Assets.xcassets/AppIcon.appiconset
```

### Distribution

Local builds are ad-hoc signed with the hardened runtime on. Another Mac will warn that the developer can't be verified (right-click → Open the first time). To ship it, set a Developer ID team and identity in `project.yml`, archive, and notarize with `xcrun notarytool`.

## Safety model

- **Dry run is on by default.** Cleaning only logs what would happen until you turn dry run off, in Settings or in the confirmation sheet.
- **Every deletion goes through `PathValidator`** (`MyMac/Core/PathValidator.swift`). Each cleaner declares the folders it may delete in. A path is refused if:
  - it isn't absolute or contains `..`;
  - it doesn't exist;
  - it is outside the cleaner's allowed folders (compared component by component, so `~/CodeEvil` isn't inside `~/Code`);
  - it is reached through a symlinked parent that leads elsewhere;
  - it is itself a symlink that points outside the allowed folders;
  - it is a scan root itself;
  - it is a protected location (`/`, `/System`, `~`, `~/Library`, `~/Documents`, `~/Developer`, …);
  - for node_modules, it isn't named `node_modules`.
- **Trash or permanent.** With "Move to Trash" on (the default), files go to the Trash through `NSWorkspace.recycle`, and the footer says the space comes back after you empty the Trash.
- **Tool-reported folders are only trusted inside your home folder.** This covers `brew --cache`, `pip3 cache dir` and `pnpm store path`.
- **Tool commands bypass the Trash.** Some items are removed by the tool's own command (`docker`, `npm cache clean`, `xcrun simctl`…). The confirmation sheet shows the exact command for each of them.
- **Confirmation sheet.** It lists every item and target before anything happens. Items marked **Danger** (Docker volumes) need you to type `DELETE`.
- **Log.** The Log window (toolbar → Log) shows every command run, its output, and every file deletion or refusal.

## What each cleaner touches

| Cleaner | Reads | Removes | Risk |
|---|---|---|---|
| **Docker** | `docker info`, `docker system df -v --format '{{json .}}'` (falls back to the `docker system df` table) | Unused images: `docker rmi <id>`; when every unused image is selected, `docker image prune -a -f --filter until=<scan time>`. Stopped containers: `docker rm <id>` (or `docker container prune` the same way). Unused volumes: `docker volume rm <name>`, always one by one. Build cache: `docker builder prune -a -f`. | Dangling images, stopped containers and build cache are Safe. Tagged images are Caution. Volumes are Danger. Anything in use is marked **Unsafe** and can't be selected. |
| **npm / Yarn / pnpm** | `~/.npm/_cacache`, `~/Library/Caches/Yarn`, `~/.yarn/berry/cache`, the pnpm store (`pnpm store path`, default `~/Library/pnpm/store`) | `npm cache clean --force`, `yarn cache clean` (Yarn 1), `pnpm store prune`. If the tool isn't installed, the cache folder is deleted instead. The Yarn Berry cache is deleted directly. | Safe |
| **node_modules** | Recursively searches the scan folders (default `~/Developer`, `~/Projects`, `~/Documents`). Skips nested `node_modules`, hidden folders, `Library`, `.git`, `Pods`, build output, and iCloud-only files. | The `node_modules` folder of each selected project. | Safe. Pre-selected only when the project (its `package.json`, lockfile or `.git` state) hasn't changed for 30+ days; the number of days is a setting. |
| **Xcode** | `~/Library/Developer/Xcode/DerivedData/*`, `Archives/*/*.xcarchive`, `{iOS,watchOS,tvOS,visionOS,macOS} DeviceSupport/*`, `~/Library/Developer/CoreSimulator/Caches`, `xcrun simctl list devices unavailable -j` | Those folders, plus `xcrun simctl delete unavailable`. | DerivedData, device support (the newest version per platform isn't pre-selected), simulator caches and unavailable simulators are Safe. Archives are Caution and never pre-selected (they hold dSYMs). |
| **Android / Gradle** | `~/.gradle/caches` (or `$GRADLE_USER_HOME`), `~/.gradle/wrapper/dists/*`, `~/.android/cache`, `~/Library/Caches/Google/AndroidStudio*`, `~/.android/avd/*.avd` (or `$ANDROID_AVD_HOME`) | Those folders. An emulator's `.avd` folder and its `.ini` file are removed together, and only if both paths pass validation. | Gradle caches, the SDK cache, Gradle downloads and Android Studio caches are Safe. The Gradle caches aren't pre-selected while a Gradle daemon is running. The newest Gradle download per major version and the newest Android Studio cache aren't pre-selected. Emulators are Caution and never pre-selected. |
| **Other tools** | Homebrew cache (`brew --cache`), `~/Library/Caches/CocoaPods`, pip cache (`pip3 cache dir`), `~/.pub-cache` (or `$PUB_CACHE`), `~/Library/Caches/JetBrains/*`, and Cargo `target/` folders next to a `Cargo.toml` under the scan folders | `brew cleanup -s` (also removes outdated formula versions). `pod cache clean --all` and `pip3 cache purge`, deleting the folder if the tool isn't installed. `dart pub cache clean --force`, deleting `~/.pub-cache/hosted` if Dart isn't installed. JetBrains cache folders and Cargo `target/` folders are deleted. | Pub cache is Caution and not pre-selected, because it also holds globally activated Dart tools. The rest are Safe. Older JetBrains versions are pre-selected; the newest per IDE isn't. Cargo folders are pre-selected using the same 30-day rule as node_modules (`Cargo.toml`, `Cargo.lock`, `.git`). |
| **System Data** | Breaks down what macOS counts as System Data: app caches (`~/Library/Caches`), simulator runtimes (`xcrun simctl runtime list -j`), logs (`~/Library/Logs`), iPhone/iPad backups, Application Support, simulator devices, the Docker/OrbStack disk (estimated from `docker system df`), temporary files, swap and sleep image, system caches and logs, Time Machine local snapshots (`tmutil listlocalsnapshots /`) and purgeable space. | Third-party app caches (each folder in `~/Library/Caches`; caches under 5 MB grouped into one item). Cache folders inside each app's `~/Library/Application Support` folder: Chromium/Electron caches (`Cache`, `Code Cache`, `GPUCache`, `Service Worker/CacheStorage`… found only where two or more sit side by side), VS Code's `CachedData`/`CachedExtensionVSIXs`, Spotify's `PersistentCache` and Google Updater's `crx_cache`; settings, logins and databases are never offered, and every path is checked against that list again before deleting. The contents of `~/Library/Logs`. Simulator runtimes, with `xcrun simctl runtime delete <id>`. Device backups. Everything else is information only, with the reason and how to free it. | App caches and logs are Safe; a cache whose app is running becomes Caution and isn't pre-selected. Playwright/Cypress browsers and simulator runtimes are Caution. Device backups are Danger and need a typed confirmation. macOS caches (`com.apple.*` and system daemons) are never offered, and caches handled by other categories (Yarn, Homebrew, CocoaPods, pip, JetBrains, Android Studio) are skipped here. |

### About the sizes

- Folder sizes are the allocated size on disk (`totalFileAllocatedSize`).
- The pnpm store is hard-linked into projects. Hard-linked files are counted once, and the item shows "≈" with a note on how much would really be freed.
- Docker image sizes are each image's unique size. Shared layers are only freed when every image using them is removed.
- Docker Desktop's disk image (`Docker.raw`) doesn't shrink immediately after cleaning.

## Uninstaller

**Uninstaller** in the sidebar lists the apps in `/Applications` and `~/Applications` (not macOS's own apps, and not My Mac) with their size and when they were last used. Selecting an app shows everything it keeps on the Mac, grouped by location, each with a checkbox:

- the app bundle itself;
- in `~/Library`: Application Support, Caches, Preferences (and ByHost), Saved Application State, Containers, Group Containers, HTTPStorages, WebKit, Cookies, Logs, crash reports, Launch agents and Application Scripts;
- system-wide in `/Library`: Application Support, Caches, Preferences, Logs, Launch agents, Launch daemons and Privileged helper tools;
- installer receipts (`pkgutil --pkgs`).

Files are matched by the app's bundle ID (`com.spotify.client`, `com.spotify.client.plist`, `group.com.spotify.client`, `TEAMID.com.spotify.client…`), by the app's name (`Spotify`), by vendor folders (`Google/Chrome`, `JetBrains/WebStorm2025.2`, `BraveSoftware/Brave-Browser`) and, for group containers, by the developer's signing team. A file that better matches another installed app (a longer bundle ID, a name two apps share, or a container named after another app) is left out. Developer containers (`UBF8T346G9.Office`…) are shown but never ticked by default, since the developer's other apps may use them. Containers aren't measured, because macOS asks before an app reads them.

Uninstalling asks for **Move to Trash** or **Delete Permanently** (Touch ID or your password). The app must be quit first (there's a Quit button). Launch agents and daemons are stopped with `launchctl bootout` before their plist goes. Everything in `/Library`, root-owned app bundles and receipts are removed in one step that macOS authorises with your administrator password (`osascript … with administrator privileges`): `mv` into your Trash, or `rm -rf`, and `pkgutil --forget`. Every path is validated against the locations above first.

**Leftovers of removed apps** lists bundle-ID-named files and folders that no installed app uses: what's left of apps deleted in the Finder. They're marked Caution, because helpers and command-line tools can look the same.

## Permissions

My Mac never reads `~/Library/Containers` or `~/Library/Group Containers`. macOS would ask to let it "access data from other apps", so the Docker/OrbStack disk size is estimated instead.

None of the default locations need Full Disk Access. Reading `~/Documents` triggers macOS's own "Files and Folders" prompt instead. If a scan hits a folder it can't read, a banner offers to open System Settings → Privacy & Security → Full Disk Access.

## Other features

- **Menu bar extra:** shows the reclaimable total per category, with Rescan and Smart Clean.
- **History:** past cleanups and dry runs, saved to `~/Library/Application Support/My Mac/history.json`.
- **Smart Clean:** selects only Safe items, then opens the same confirmation sheet.

## Project layout

```
project.yml                 XcodeGen spec
MyMac/App                   App entry, windows, menu bar extra
MyMac/Core                  Cleaner protocol, ShellRunner, PathValidator, SizeCalculator,
                            SizeParser, DockerParser, settings, log, history
MyMac/Cleaners              One file per cleaner
MyMac/ViewModels            AppViewModel (scanning, selection, cleaning)
MyMac/Views                 SwiftUI views
MyMac/Assets.xcassets       App icon (generated by scripts/make-icon.swift)
scripts/install.sh          Build Release and install in /Applications
MyMacTests                  Size parsing, Docker parsing, path validation, project folder search,
                            Gradle/IDE version parsing, grouped and dry-run deletion
```
