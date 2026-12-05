# Contributing to My Mac

Thanks for helping. My Mac deletes files, so the bar for safety is high.

## Getting started

```bash
brew install xcodegen
```

```bash
xcodegen generate && open MyMac.xcodeproj
```

The Xcode project is generated from `project.yml` and isn't committed: run `xcodegen generate` again after adding or removing files.

Run the tests before opening a pull request:

```bash
xcodebuild -project MyMac.xcodeproj -scheme MyMac -derivedDataPath build test
```

## Ground rules

- **Every deletion goes through `PathValidator`.** A cleaner declares the folders it may delete in, as narrowly as possible. Never delete a path a tool or a file reports without validating it.
- **Prefer the tool's own clean command** (`docker`, `npm cache clean`, `xcrun simctl`, …) and show it in the confirmation sheet.
- **Pick the risk honestly.** Safe means it is rebuilt or downloaded again automatically. Caution means the user may lose something they'd want. Danger needs a typed confirmation.
- **Never touch macOS's own files** (`com.apple.*`, `/System`), and never read `~/Library/Containers` or `~/Library/Group Containers` without a reason, because macOS prompts for them.
- **Add tests** for what is offered and what is refused. Tests build fake folder trees in a temporary directory; they must never touch real user data.

## Adding a cleaner

1. Add a file in `MyMac/Cleaners` that conforms to the `Cleaner` protocol (`MyMac/Core/Cleaner.swift`).
2. Register it in `AppViewModel`.
3. Document what it reads and removes in `docs/cleaners.md`.
4. Add tests in `MyMacTests`.

## Commits and pull requests

Keep pull requests focused, write commit messages that say what changed and why, and fill in the pull request checklist.
