<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="My Mac icon">
</p>

<h1 align="center">My Mac</h1>

<p align="center">
  A native macOS app that finds the disk space developer tools quietly use up, cleans it safely,<br>
  and keeps the everyday Mac and developer chores in one place.
</p>

<p align="center">
  <a href="https://github.com/JasimIhsan/my-mac/releases/latest"><img src="https://img.shields.io/github/v/release/JasimIhsan/my-mac?label=download" alt="Latest release"></a>
  <a href="https://github.com/JasimIhsan/my-mac/actions/workflows/release.yml"><img src="https://github.com/JasimIhsan/my-mac/actions/workflows/release.yml/badge.svg" alt="Build and Release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-blue" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-informational" alt="Universal">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/JasimIhsan/my-mac/releases/latest/download/MyMac.dmg">
    <img src="https://img.shields.io/badge/Download%20for%20macOS-0A84FF?style=for-the-badge&logo=apple&logoColor=white" height="44" alt="Download My Mac for macOS">
  </a>
</p>

<p align="center">
  <sub>Always the latest version · macOS 13 or later · Apple silicon and Intel · <a href="https://github.com/JasimIhsan/my-mac/releases">All releases</a></sub>
</p>

---

Docker images, `node_modules`, Xcode DerivedData, Gradle caches, simulator runtimes and app caches can take tens of gigabytes without you noticing. My Mac shows what each one is and how safe it is to remove, and cleans it item by item or in one click. It also uninstalls apps with everything they leave behind, shows what is using your memory, CPU and ports, and puts Keep Awake, Git accounts and your dev services in the menu bar.

## Features

| | |
|---|---|
| **Junk Files** | Seven cleaners: Docker, npm / Yarn / pnpm, `node_modules`, Xcode, Android / Gradle, other tools (Homebrew, CocoaPods, pip, Cargo…) and System Data. Every item is marked Safe, Check first or Risky. [What each one touches →](docs/cleaners.md) |
| **Disk Space & Large Files** | What fills your disk, and big or duplicate files you can move to the Trash. |
| **Uninstall Apps** | Removes an app with its caches, preferences, launch agents, `/Library` files and installer receipts, and finds leftovers of apps you already deleted. |
| **Tool Updates** | Outdated Homebrew packages, global npm packages and Rust, updated one at a time. |
| **Activity** | Memory, CPU, processes, a 7-day history and suggestions for what to quit. Only your own programs can be stopped. |
| **Battery & Heat** | Charge, health, cycles, temperatures and the apps using the most energy. |
| **Keep Awake** | Stops the Mac sleeping for a while, even with the lid closed. Replaces Caffeine and Amphetamine. |
| **Services & Ports** | Start and stop Homebrew services and Docker containers, and free a busy port. |
| **Git Accounts** | Switch GitHub CLI accounts from the menu bar, with the right commit name and email for each. |
| **Utilities** | JSON, JWT, Base64, URL encoding, timestamps, UUIDs, hashes and bcrypt. Nothing leaves your Mac. |
| **Menu bar** | Disk, memory and CPU at a glance, one-click clearing of temporary files, and the switches above. Can start at login. |

## Download

1. Click **[Download for macOS](https://github.com/JasimIhsan/my-mac/releases/latest/download/MyMac.dmg)**. It always downloads the newest version (**MyMac.dmg**), and the [latest release](https://github.com/JasimIhsan/my-mac/releases/latest) page shows what changed.
2. Open it and drag **My Mac** onto **Applications**.
3. Open My Mac from Applications.

It runs on macOS 13 Ventura or later, on Apple silicon and Intel Macs.

### The first time you open it

Until releases are signed with an Apple Developer ID, macOS can't check who made My Mac and blocks the first launch:

- **macOS 15 and later:** open My Mac once, click **Done** in the warning, then go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
- **macOS 13 and 14:** right-click (or Control-click) My Mac in Applications, choose **Open**, then **Open** again.

You only need to do this once. macOS remembers your choice, and updates installed from inside the app don't ask again.

## Updates

My Mac checks for a new version when it opens. When one is out, it shows what changed and installs it with one click. Your settings and history stay as they are. You can also choose **My Mac → Check for Updates…**, or turn the automatic check off in Settings.

## Privacy and safety

- **Nothing about you leaves your Mac.** There are no accounts, analytics or tracking. The only network requests are the update check to GitHub, and the `brew`, `npm` and `git` commands you start yourself.
- **Every deletion is checked** against the folders each cleaner may touch, and a list of places that are never deleted, before anything happens. You confirm each clean, and can send everything to the Trash.
- **Stopping processes is locked by default.** Anything that belongs to macOS, runs as root or isn't clearly yours can't be stopped.
- **Administrator steps use macOS's own password prompt.** My Mac never sees your password.

The details are in [How My Mac works](docs/how-it-works.md).

## Contributing

Bug reports, ideas and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to build My Mac, the safety rules for code that deletes files, and how changes get from a pull request to a release.

## License

My Mac is open source under the [MIT License](LICENSE).
