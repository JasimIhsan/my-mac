# How My Mac works

The details behind the features: what the sidebar holds, how deleting and stopping things is kept safe, and what My Mac needs from macOS.

- [Finding your way around](#finding-your-way-around)
- [Safety model](#safety-model)
- [Uninstaller](#uninstaller)
- [Activity and ports](#activity-and-ports)
- [Running in the background](#running-in-the-background)
- [Permissions](#permissions)
- [Updates](#updates)

## Finding your way around

The sidebar lists every feature under a heading. ⌘1 to ⌘9 open the first nine rows.

| Heading | Rows |
|---|---|
| | **Home**: how the Mac is doing, what can be removed, and suggestions |
| **Clean Up** | Junk Files (with cleaning History), Disk Space, Large Files |
| **Apps** | Uninstall Apps, Tool Updates (Homebrew, npm and Rust) |
| **This Mac** | Activity (overview, running apps, history), Battery & Heat, Keep Awake |
| **Developer** | Services, Ports, Git Accounts, Utilities |

## Safety model

- **Every deletion goes through [`PathValidator`](MyMac/Core/PathValidator.swift).** Each cleaner declares the folders it may delete in. A path is refused if:
  - it isn't absolute or contains `..`, or it doesn't exist;
  - it is outside the cleaner's allowed folders (compared component by component, so `~/CodeEvil` isn't inside `~/Code`);
  - it is reached through a symlinked parent, or is a symlink pointing outside the allowed folders;
  - it is a scan root, or a protected location (`/`, `/System`, `~`, `~/Library`, `~/Documents`, `~/Developer`, …);
  - for node_modules, it isn't named `node_modules`.
- **Confirmation sheet.** It lists every item before anything happens, with **Move to Trash** and **Delete Permanently**. Risky items, such as Docker volumes and device backups, need you to type `DELETE`.
- **Tool commands are shown.** Items removed by the tool's own command (`docker`, `npm cache clean`, `xcrun simctl`, …) show the exact command first.
- **Tool-reported folders are only trusted inside your home folder.** This covers `brew --cache`, `pip3 cache dir` and `pnpm store path`.
- **macOS's own files are never offered.** `com.apple.*` caches and system daemons are skipped.
- **Log.** The Log window shows every command, its output, and every deletion or refusal.

## Uninstaller

**Uninstall Apps** lists the apps in `/Applications` and `~/Applications` (not macOS's own apps) with their size and last use. Selecting one shows everything it keeps on the Mac, each with a checkbox:

- the app bundle;
- in `~/Library`: Application Support, Caches, Preferences, Saved Application State, Containers, Group Containers, HTTPStorages, WebKit, Cookies, Logs, crash reports, Launch agents and Application Scripts;
- in `/Library`: Application Support, Caches, Preferences, Logs, Launch agents and daemons, and Privileged helper tools;
- installer receipts (`pkgutil --pkgs`).

Files are matched by bundle ID, app name, vendor folder (`Google/Chrome`, `JetBrains/WebStorm2025.2`) and, for group containers, the developer's signing team. A file that better matches another installed app is left out, and shared developer containers are never ticked by default.

The app must be quit first. Launch agents and daemons are stopped with `launchctl bootout` before their files go. Files in `/Library`, root-owned bundles and receipts are removed in one step that macOS authorises with your administrator password.

**Leftovers of removed apps** lists bundle-ID-named files that no installed app uses: what's left of apps deleted in the Finder. They are marked Check first, because helpers and command-line tools can look the same.

## Activity and ports

**Activity** (under This Mac in the sidebar) shows what the Mac is doing. **Ports** is under Developer.

- **Overview** — memory used and memory pressure, CPU per core, live charts for the last 10 minutes, and suggestions: apps using a lot of memory, processes holding the CPU, and development servers that have kept a port open for over a day.
- **Running Apps** — everything running, grouped by app and sortable by memory, CPU or name. System processes are hidden unless you turn them on.
- **Ports** — what is listening on each TCP (and optionally UDP) port. Ports published by Docker containers and Homebrew services are recognised, so freeing a port stops the right thing: `docker stop` for a container, `brew services stop` for a service, or quitting the program. Web servers can be opened in the browser.
- **History** — memory and CPU recorded every 10 seconds while My Mac is open (also from the menu bar), shown over 1 hour, 24 hours or 7 days. Click the chart to see which apps were using memory at that moment. History is kept in `~/Library/Application Support/My Mac/activity.sqlite` for 7 days by default; recording, the number of days and clearing are in Settings.

### What can be stopped

Stopping is deny-by-default: anything My Mac can't identify as yours is locked.

| | Examples | What you can do |
|---|---|---|
| **Protected** | `kernel_task`, `launchd`, WindowServer, Finder, Dock, anything run by root or another user, programs in `/System`, `/usr`, `/sbin`, Apple-signed background programs, My Mac itself | Nothing (shown with a lock) |
| **Be careful** | Shells, Homebrew services, helpers inside an app bundle (Docker, OrbStack), Apple developer tools, scripts run by `/usr/bin` interpreters | Quit, after a confirmation. No Force Quit. |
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

## Updates

Copies downloaded from [GitHub Releases](https://github.com/JasimIhsan/my-mac/releases) check the latest release when they open (you can turn this off in Settings → General). When there's a newer version, My Mac shows what changed and offers to install it. Before installing it checks that:

- the disk image came from GitHub over HTTPS, and matches the SHA-256 checksum published with the release;
- the app inside is My Mac (same bundle ID) and the version that was offered;
- its code signature is intact, and once releases are signed with a Developer ID, that it is signed by the same developer as the copy you have.

The app is then replaced and relaunched. Settings, cleaning history and activity history are stored outside the app (`~/Library/Preferences/com.example.MyMac.plist` and `~/Library/Application Support/My Mac`), so they stay. Checking sends nothing about you or your Mac; GitHub sees an ordinary web request.

Copies built from a clone with `scripts/install.sh` update from their source folder instead: see [CONTRIBUTING.md](../CONTRIBUTING.md#updating-a-copy-built-from-source).
