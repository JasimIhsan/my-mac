# Contributing to My Mac

Thanks for helping. By contributing, you agree that your work is released under the [MIT License](LICENSE). This guide covers building My Mac, the rules for code that deletes files or runs commands, and how a change goes from a pull request to a release.

- [Set up](#set-up)
- [Build, run and test](#build-run-and-test)
- [Project layout](#project-layout)
- [Ground rules](#ground-rules)
- [Branches and pull requests](#branches-and-pull-requests)
- [Versions and releases](#versions-and-releases)
- [Signing and notarizing](#signing-and-notarizing)

## Set up

You need macOS 13 or later, Xcode 15 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The Xcode project is generated from `project.yml` and isn't committed.

```bash
brew install xcodegen
```

Fork the repository on GitHub, then clone your fork:

```bash
git clone https://github.com/<your-username>/my-mac.git
```

```bash
cd my-mac && xcodegen generate
```

Run `xcodegen generate` again whenever you add, move or remove files.

## Build, run and test

Open the project and run the **MyMac** scheme (⌘R):

```bash
open MyMac.xcodeproj
```

Run the tests from the command line (they must pass before you open a pull request):

```bash
xcodebuild -project MyMac.xcodeproj -scheme MyMac -derivedDataPath build test
```

To use your build as your everyday copy, build Release and install it in `/Applications`:

```bash
scripts/install.sh
```

To make the same universal disk image that releases use:

```bash
scripts/build-release.sh
```

It writes `build/release/MyMac-<version>.dmg` and a `.sha256` file.

Local builds are ad-hoc signed, so macOS may ask again for folder access after a reinstall, and Full Disk Access has to be granted to `/Applications/My Mac.app`.

The app icon is drawn by `scripts/make-icon.swift`. After editing it, run:

```bash
swift scripts/make-icon.swift MyMac/Assets.xcassets/AppIcon.appiconset
```

### Updating a copy built from source

A copy installed with `scripts/install.sh` remembers its source folder and commit. Its **Update** button pulls (`git pull --ff-only`), regenerates the project, builds Release and swaps the app, putting the old one back if anything fails. Running `scripts/install.sh` after a `git pull` does the same.

Copies built by the release workflow update from GitHub Releases instead. The `MYMAC_UPDATE_CHANNEL` build setting (`source` or `release`) decides which.

## Project layout

```
project.yml                 XcodeGen spec (build settings, targets)
VERSION                     Major.minor of the app version
MyMac/App                   App entry, windows, menus, navigation, the main view model
MyMac/DesignSystem          Colors, type, buttons, cards and other shared views
MyMac/Features              One folder per area, with its views and view models:
                            Shell (window, sidebar), Home, Cleanup, Apps, Monitor,
                            Developer, KeepAwake, MenuBar, Settings, Updater
MyMac/Core                  Cleaner protocol, ShellRunner, PathValidator, sizes, settings,
                            log, history, uninstaller engine, Touch ID, lid-closed helper
MyMac/Core/Activity         Process sampling, stop policy, port scanning, history store
MyMac/Cleaners              One file per cleaner
MyMacTests                  Unit tests
scripts/install.sh          Build Release and install in /Applications
scripts/build-release.sh    Build the universal disk image (used by the release workflow)
scripts/dmg/                The installer window: background drawing and Finder layout
scripts/version.sh          Print the version number
scripts/make-icon.swift     Draw the app icon
docs/                       How My Mac works, the cleaner reference, README images
.github/workflows           Build and Release: tests, disk image, GitHub Release
```

## Ground rules

My Mac deletes files and stops processes on people's Macs, so the bar for safety is high.

- **Every deletion goes through `PathValidator`.** A cleaner declares the folders it may delete in, as narrowly as possible. Never delete a path a tool or a file reports without validating it.
- **Prefer the tool's own clean command** (`docker`, `npm cache clean`, `xcrun simctl`…) and show it in the confirmation sheet.
- **Pick the risk honestly.** Safe means it comes back by itself. Check first (`.caution`) means the user may lose something they'd want. Risky (`.danger`) needs a typed confirmation.
- **Run commands with `ShellRunner` and an argument list,** never by building a shell string from file names or tool output. If a shell script is unavoidable, quote every value with `ShellRunner.quote`.
- **Administrator steps go through macOS's own prompt** (`do shell script … with administrator privileges`). Never ask for or handle a password in the app.
- **Only the user's own processes can be stopped.** New stop actions go through `ProcessPolicy`.
- **Never touch macOS's own files** (`com.apple.*`, `/System`), and don't read `~/Library/Containers` or `~/Library/Group Containers`, because macOS prompts for them.
- **No analytics or network calls** beyond the update check, unless the user starts them.
- **Add tests** for what is offered and what is refused. Tests build fake folder trees in a temporary directory and must never touch real user data.

### Where code goes

Views and view models live together in `MyMac/Features/<area>`. Use the colors, buttons and rows in `MyMac/DesignSystem` instead of styling new ones, and write labels in everyday words.

### Adding a cleaner

1. Add a file in `MyMac/Cleaners` that conforms to the `Cleaner` protocol (`MyMac/Core/Cleaner.swift`).
2. Register it in `AppViewModel` (`MyMac/App`).
3. Document what it reads and removes in `docs/cleaners.md`.
4. Add tests in `MyMacTests`.

## Messages and missing tools

My Mac runs other people's command-line tools, so things go wrong in ways the user didn't cause. Two rules:

- **Users see a plain sentence; developers also see the detail.** Build messages with `UserMessage` ([`Core/Diagnostics.swift`](MyMac/Core/Diagnostics.swift)): `text` says what happened and what to do, `detail` holds the command, exit code and error output. `result.failureMessage("start postgresql", tool: "brew")` turns a failed command into one, and `UserMessage.from(error, action:)` does the same for a Swift error. Show the detail with `TechnicalDetail`, or use `displayText` where only a string fits. Never put `stderr` or `error.localizedDescription` in the UI directly.
- **A missing tool is explained, not hidden.** Check with `shell.which(...)` before using a tool, and show `MissingToolView` (what's missing, how to install it, Check Again) instead of an empty list. Add new tools to `ToolCatalog`.

Developer builds (built from source, or Debug in Xcode) show the detail under "Developer details" and have the Log window. Release builds (the downloaded disk image) show only the plain messages and have no Log.

## Branches and pull requests

`main` is always releasable: every push to it becomes a release. Work on a branch in your fork and open a pull request against `main`.

1. Create a branch named for the change:
   ```bash
   git switch -c fix/port-list-refresh
   ```
2. Make the change, with tests. Keep a pull request to one change.
3. Run the tests, then try it in the app (for anything that deletes files, try a dry run first).
4. Push the branch and open a pull request. Fill in the checklist in the template.
5. The **Build and Release** workflow runs the tests and builds the disk image. Download it from the **Artifacts** at the bottom of the run to try the exact build.
6. A maintainer reviews it. Once it's approved and merged, it ships in the next release automatically.

Write commit messages that say what changed and why ("Keep the port list sorted after a refresh"), not how.

## Versions and releases

Versions look like `0.1.57`: the major.minor in [`VERSION`](VERSION), then the number of commits on `main`. Every push to `main` gets a higher number without anyone bumping it. Change `VERSION` (say to `0.2` or `1.0`) for a bigger release; the last number keeps counting.

One workflow, **Build and Release** ([`release.yml`](.github/workflows/release.yml)), does everything, in three jobs you can follow in the Actions tab:

| Job | Pull requests | Pushes to `main` |
|---|---|---|
| **Test** | Runs the tests | Runs the tests |
| **Build DMG** | Builds the universal disk image (Apple silicon and Intel, macOS 13+) with `scripts/build-release.sh` and attaches it to the run | Same, and signs and notarizes it if the signing secrets are set |
| **Publish release** | Skipped | Publishes a GitHub Release `v<version>` with `MyMac.dmg`, its SHA-256 checksum, and release notes made from the merged pull requests |

A merged pull request is a push to `main`, so it is released automatically.

The disk image opens as an installer window: the app and the Applications folder side by side on a drawn background. [`scripts/dmg/background.swift`](scripts/dmg/background.swift) draws the background and [`scripts/dmg/layout.applescript`](scripts/dmg/layout.applescript) has Finder place the icons; keep their icon positions in step. The first time you build it locally, macOS asks to let your terminal control Finder.

The disk image has the same name in every release, so the README's download button, `https://github.com/JasimIhsan/my-mac/releases/latest/download/MyMac.dmg`, always gets the newest one. Keep that name if you change the workflow.

The installed app reads the latest release from `https://api.github.com/repos/<owner>/<repo>/releases/latest` and offers it when its version is higher. Drafts and pre-releases are never offered. Settings and history live outside the app bundle, so an update keeps them.

To release by hand, run **Build and Release** from the Actions tab (**Run workflow**, branch `main`). If that version already has a release, it does nothing.

## Signing and notarizing

Without signing, the app is ad-hoc signed. It runs on every Mac, but macOS asks the user to approve it on first launch (see the README). To remove that step, sign with a Developer ID (this needs a paid Apple Developer account) and add these repository secrets (**Settings → Secrets and variables → Actions**):

| Secret | What it is |
|---|---|
| `MACOS_CERTIFICATE` | Your **Developer ID Application** certificate and key, exported from Keychain Access as a `.p12`, then `base64 -i cert.p12` |
| `MACOS_CERTIFICATE_PASSWORD` | The password you gave the `.p12` |
| `APPLE_ID` | The Apple ID of the developer account |
| `APPLE_TEAM_ID` | The 10-character team ID |
| `APPLE_APP_PASSWORD` | An [app-specific password](https://support.apple.com/102654) for that Apple ID |

The release workflow then signs the app with the hardened runtime, notarizes the disk image and staples the ticket. From the first signed release on, the app only installs updates signed by the same team.
