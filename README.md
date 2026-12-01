<p align="center"><img src="Clarify/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" alt="Clarify app icon"></p>

<h1 align="center">Clarify</h1>

<p align="center"><b>Keep your Mac clean, fast and safe.</b><br>
Find the junk, leftovers, duplicates and large files that fill your disk, check for unwanted background items, and see what your Mac is doing, all in one native app for macOS 26 and later.</p>

<p align="center">
  <a href="https://github.com/lucasvu1302/clarify/releases/latest"><img src="https://img.shields.io/github/v/release/lucasvu1302/clarify?label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-0071E3" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon%20%7C%20Intel-universal-555555" alt="Apple silicon and Intel">
  <a href="https://github.com/lucasvu1302/clarify/actions/workflows/ci.yml"><img src="https://github.com/lucasvu1302/clarify/actions/workflows/ci.yml/badge.svg?branch=develop" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-555555" alt="MIT License"></a>
</p>

<p align="center">
  <a href="#install"><b>Download</b></a> ·
  <a href="#features">Features</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#troubleshooting">Help</a> ·
  <a href="docs/development.md">Build from source</a>
</p>

<p align="center">
  <img src="docs/images/checkup.jpg" width="760" alt="Clarify's Checkup after a scan: cards for Junk Sweep, Security, Upkeep, Apps and File Review, and a Run button">
</p>

> [!NOTE]
> Clarify is in early development. Its builds are signed ad hoc and not notarized by Apple, and it has been tried only on Apple silicon Macs with macOS 27 so far. The pictures show example data.

## Features

Files Clarify removes go to your Trash, and only those you ticked, so you can put them back.

### One scan for the whole Mac

Checkup scans junk, threats, maintenance tasks, app updates and large files at once and shows what each part found. Review any card, untick what you want to keep, and press Run to clean the ticked junk.

### Clean up junk

Junk Sweep finds caches, logs, Xcode's build data and simulators, broken downloads and other files your Mac can do without, and shows each item's size before you clean it.

<p align="center"><img src="docs/images/junk-sweep.jpg" width="680" alt="Clarify's Junk Sweep listing the junk it found by kind, with sizes"></p>

### Check for threats and privacy traces

Security looks through launch agents, launch daemons, login items and browser extensions for adware and unwanted background items. It counts your browsers' privacy traces, removes the Recent Items lists and Google Chrome's cookies and downloads history, and lists the apps macOS allows to use the camera and the microphone.

<p align="center"><img src="docs/images/security.jpg" width="680" alt="Clarify's Security after a scan"></p>

### Speed up your Mac

Upkeep runs maintenance tasks such as flushing the DNS cache and reindexing Spotlight, lists the background services that start with your Mac with a switch for each, opens your login items in System Settings, and manages extensions such as Quick Look plug-ins and screen savers.

<p align="center"><img src="docs/images/upkeep.jpg" width="680" alt="Clarify's Upkeep with its maintenance tasks, login items and background items"></p>

### Uninstall and update apps

Apps removes an app together with the files it left around your Mac, finds leftovers of apps you already deleted, resets an app to a fresh start, checks your apps for updates and sets your default apps. When you drag an app to the Trash yourself while Clarify is open, it offers to move the leftovers it finds in your home folder too.

<p align="center"><img src="docs/images/apps.jpg" width="680" alt="Clarify's Apps with the list of installed apps"></p>

### Find large, old and duplicate files

File Review finds duplicates, look-alike photos, large unopened files and what your browser downloaded, so you can decide what to keep.

<p align="center"><img src="docs/images/file-review.jpg" width="680" alt="Clarify's File Review with duplicates, look-alike photos, large unopened files and browser downloads"></p>

### See what fills your disk

Storage Map draws your disk as bubbles you can open, folder by folder, so the biggest folders stand out.

<p align="center"><img src="docs/images/storage-map.jpg" width="680" alt="Clarify's Storage Map showing folders as bubbles sized by how much they hold"></p>

### Watch your Mac from the menu bar

Clarify's menu bar item opens a panel with your Mac's CPU load, memory pressure, battery, free disk space and network speed, and the apps that use the most CPU.

<p align="center"><img src="docs/images/menu-bar.jpg" width="680" alt="Clarify's menu bar panel with CPU, memory, battery, disk and network, and the apps that use the most CPU"></p>

### And more

- Cloud Files lists the large files of iCloud Drive and your other cloud drives, and frees their downloaded copies while the files stay in the cloud.
- Quick Tools lists Clarify's tools, with favorites and search, and Live Monitor shows your Mac's CPU, memory and startup disk in one gauge.
- A background helper that removes root-owned files without asking for your password each time, in builds signed with a team ([SECURITY.md](SECURITY.md) explains when it runs).
- English and Vietnamese, following your Mac or the language you pick in Settings.
- No account, no analytics. Clarify goes online only to check your apps for updates.

[What Clarify does](docs/behavior.md) describes every module in detail.

## Install

Clarify needs macOS 26 or later.

### 1. Download

Open the [latest release](https://github.com/lucasvu1302/clarify/releases/latest) and, under Assets, download `Clarify_<version>_universal.dmg`. It runs on Apple silicon and Intel Macs. The same app also comes as `Clarify_<version>_universal.zip`, and `SHA256SUMS.txt` holds the checksums of both files.

### 2. Install

Open the disk image, drag Clarify onto Applications, and eject the disk image. With the zip, double-click it and move Clarify.app into Applications. Open Clarify from Applications, not from the disk image or Downloads.

### 3. Open it the first time

Clarify's builds are signed ad hoc and not notarized by Apple, so the first time you open a new download, macOS refuses because it cannot verify Clarify. To open it anyway:

1. Choose Done.
2. Open System Settings › Privacy & Security, scroll down to Security, and click Open Anyway beside the line about Clarify.
3. Enter your password or use Touch ID, then choose Open Anyway.

macOS remembers your choice for that copy. Instead, before the first open, you can clear the quarantine flag the download carries:

```bash
xattr -dr com.apple.quarantine /Applications/Clarify.app
```

### Check a download

In the folder that holds the files you downloaded and `SHA256SUMS.txt`, run:

```bash
shasum -a 256 -c SHA256SUMS.txt --ignore-missing
```

Each file you have prints `OK`.

### Download with the GitHub CLI

```bash
gh release download --repo lucasvu1302/clarify --pattern 'Clarify_*_universal.dmg' --pattern SHA256SUMS.txt
```

`gh` does not mark the files it downloads with the quarantine flag, so step 3 is not needed for them.

## Quick start

1. **Open Clarify** from Applications. Onboarding asks for Full Disk Access, which lets Clarify see the folders it cleans: press Grant Full Disk Access, then turn Clarify on in the list System Settings opens. You can skip it and grant it later in Settings › Permissions.
2. **Run Checkup:** press Scan, look through what each card found, untick what you want to keep, and press Run.
3. **Open a module** from the sidebar for a closer look: each one scans, shows what it found with a tick beside each item, and acts only on the ticked items.
4. **Check the menu bar:** Clarify's item there opens the health panel; Settings › Menu turns it off.

When a step needs root, such as removing an app's files from `/Library`, macOS asks for an administrator's password. When a step would close an app, such as Google Chrome before Security removes its cookies, Clarify asks you first.

## Update

Clarify does not update itself. To update it:

1. Quit Clarify.
2. Download the new version as in [Install](#install), and replace Clarify in Applications with it.
3. Open it, and approve it as in step 3 of Install.

Your settings stay. Every build is signed ad hoc, so macOS treats each update as a new app for its permissions: Clarify may say it has no Full Disk Access while System Settings still shows it on. Open System Settings › Privacy & Security › Full Disk Access, select Clarify and remove it with −, then press Grant Full Disk Access in Clarify's Settings › Permissions and add it again. Do the same for App Management and Automation if you use them.

## Uninstall

1. Quit Clarify.
2. Move Clarify from Applications to the Trash.
3. Remove Clarify from System Settings › Privacy & Security › Full Disk Access, App Management and Automation with −, or in Terminal:

   ```bash
   tccutil reset All com.lucasvu-labs.clarify
   ```

4. To remove its settings too, run `defaults delete com.lucasvu-labs.clarify`.

If you built Clarify yourself and turned on its background helper, turn it off in System Settings › General › Login Items & Extensions before you move Clarify to the Trash.

## Troubleshooting

- **macOS says Clarify is damaged or cannot be opened.** Download it again and [check it](#check-a-download) against `SHA256SUMS.txt`. If it matches, open it as in [step 3 of Install](#3-open-it-the-first-time).
- **System Settings shows Full Disk Access on, but Clarify says it is not allowed.** This happens after an update, since each build is signed ad hoc. Remove Clarify from the list with −, then add it again: turning the switch off and on is not enough.
- **Clarify asks for an administrator's password for every root step.** Builds from GitHub Releases are signed ad hoc, so they cannot use the background helper, which serves only a copy signed with a team. The password prompt is how they work.
- **An Intel Mac, or macOS 26.** Clarify has been tried only on Apple silicon Macs with macOS 27 so far. If something goes wrong there, [open an issue](https://github.com/lucasvu1302/clarify/issues) with your Clarify and macOS versions.

## For developers

Clarify is a native Swift app, AppKit and SwiftUI, with no third-party dependency. With Xcode 27.1 on macOS 26 or later:

```bash
git clone https://github.com/lucasvu1302/clarify.git
cd clarify
make run
```

- [Developing Clarify](docs/development.md): what you need, signing local builds, every `make` command and how releases are made.
- [What Clarify does](docs/behavior.md): every module in detail.
- [Contributing](CONTRIBUTING.md): how to report a bug, suggest a feature or send a pull request, and the [Code of Conduct](CODE_OF_CONDUCT.md).
- [Architecture](docs/architecture.md) · [Product spec](docs/specs/clarify-v1.md) · [Decisions](DECISIONS.md) · [Changelog](CHANGELOG.md) · [Security](SECURITY.md)

## License

Clarify's code and documentation are available under the [MIT License](LICENSE), © 2026 Lucasvu Labs, except [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md), which is the Contributor Covenant 2.0 under its own licence, CC BY 4.0.

The licence covers neither the Clarify name nor its artwork: the app icon in `Clarify/Assets.xcassets/AppIcon.appiconset/` and the pictures in `docs/images/` are © 2026 Lucasvu Labs, all rights reserved, while the icons and names of other apps that appear in the pictures belong to their owners. A fork or a copy that you distribute needs a name and an icon of its own ([ADR-CLARIFY-2026-11-30-004](decisions/ADR-CLARIFY-2026-11-30-004-mit-licence-with-the-name-and-artwork-kept-out.md)).
