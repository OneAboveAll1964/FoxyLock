<p align="center">
  <img src="Resources/icon.png" width="160" height="160" alt="FoxyLock icon">
</p>

<h1 align="center">FoxyLock</h1>

<p align="center">
  <b>A native app locker for your Mac.</b><br>
  Lock WhatsApp, Messages, Photos or any other app behind Touch ID, your Apple Watch or a password.<br>
  It covers only the locked app's windows and works entirely offline.
</p>

<p align="center">
  <a href="https://github.com/OneAboveAll1964/FoxyLock/releases/latest"><img src="https://img.shields.io/github/v/release/OneAboveAll1964/FoxyLock?style=flat&color=f8651a&label=release" alt="Latest release"></a>
  <a href="https://github.com/OneAboveAll1964/FoxyLock/releases"><img src="https://img.shields.io/github/downloads/OneAboveAll1964/FoxyLock/total?style=flat&color=f8651a&label=downloads" alt="Downloads"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?style=flat&logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-f05138?style=flat&logo=swift&logoColor=white" alt="Swift, SwiftUI and AppKit">
  <img src="https://img.shields.io/badge/network-none-2ea44f?style=flat" alt="No network access">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat" alt="MIT License"></a>
</p>

<p align="center">
  <a href="https://github.com/OneAboveAll1964/FoxyLock/releases/latest"><b>Download FoxyLock</b></a>
  &nbsp;·&nbsp;
  <a href="#features">Features</a>
  &nbsp;·&nbsp;
  <a href="#install">Install</a>
  &nbsp;·&nbsp;
  <a href="#build-from-source">Build</a>
  &nbsp;·&nbsp;
  <a href="CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <img src="docs/screenshots/lock-screen.png" width="840" alt="A locked TextEdit window covered by FoxyLock's lock screen, with its window buttons, Unlock with Touch ID and a password field">
</p>

## Why FoxyLock

Your Mac is open on the desk, and WhatsApp is open on your Mac. FoxyLock puts a lock screen exactly where the locked app's windows are, and nowhere else. You keep working in every other app while anyone walking by sees a frosted lock screen instead of your chats. Unlock with a touch, and FoxyLock locks the app again when you leave it, go idle, close it or walk away.

## Features

### Locks just the app

- **Per-window lock screens** that follow the app's windows as they move, resize, change Spaces or go full screen.
- **Window buttons** on every lock screen: close, hide or zoom the locked window, drag it by its top edge, or quit the app with ⌘Q, all without unlocking it.
- **Nothing peeks through.** Locked apps are kept hidden in the background, so Mission Control, App Exposé, window previews and screen sharing show only their lock screens.
- **Helpers are covered too**: Open and Save dialogs, Quick Look and other windows a locked app shows through another process.
- **Three lock styles**: cover the app's windows, hide the app until it's unlocked, or cover the whole screen.

### Locks again when it should

| Rule | Choices |
| --- | --- |
| After switching to another app | Never, at once, or after 30 seconds up to an hour |
| After the Mac is inactive | Never, or 1 minute up to an hour (5 minutes by default) |
| Unlock lasts at most | No limit, or 5 minutes up to 8 hours |
| When its windows close | Also for apps that keep running without a window, like WhatsApp |
| When the app is hidden | On or off |
| Sleep, screen lock, user switching | On or off for each |
| When your Apple Watch moves away | On or off |

Quitting a protected app always locks it, and so does restarting FoxyLock. Rules can be shared by all apps or set per app, and an app that stays locked can be quit automatically so its notifications stop too.

### Unlocks your way

- **Touch ID**, on the Mac or a Magic Keyboard with Touch ID. It can start by itself as soon as a locked app comes forward.
- **Apple Watch**: double-click the side button of your unlocked watch.
- **Your Mac login password**, or a **separate FoxyLock password** for when others can see your screen.
- **One unlock for all**: optionally unlock every locked app at once.
- **Attempt limits**: wrong passwords add a growing wait, and failed attempts can be logged and notified.

### Feels like part of macOS

- Settings in the style of System Settings, a menu bar menu with every app's state, and a lock screen in a Frosted, Dark or Solid style that picks up the app's colors and follows Light and Dark Mode.
- Global keyboard shortcuts, with no extra permission needed.
- Pause protection for a while, until tomorrow or until you resume it.
- FoxyLock can protect itself: opening its settings, pausing protection and quitting can ask for authentication.
- An activity log of locks, unlocks and failed attempts, kept on this Mac only.

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/general.png" alt="General settings: protection status, startup and alerts"></td>
    <td><img src="docs/screenshots/apps.png" alt="Apps settings: the protected apps and their states"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/locking.png" alt="Locking settings: lock style and lock again rules"></td>
    <td><img src="docs/screenshots/unlocking.png" alt="Unlocking settings: Touch ID, Apple Watch and passwords"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/appearance.png" alt="Appearance settings: lock screen preview and background"></td>
    <td><img src="docs/screenshots/shortcuts.png" alt="Shortcuts settings: global keyboard shortcuts"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/activity.png" alt="Activity settings: the log of locks and unlocks"></td>
    <td align="center"><img src="docs/screenshots/menu.png" width="300" alt="The FoxyLock menu with each protected app's state"></td>
  </tr>
</table>

## Keyboard shortcuts

Shortcuts work in every app. Change them in **Settings › Shortcuts**.

| Action | Default |
| --- | --- |
| Lock All Apps | ⌃⌥⌘L |
| Lock the App in Front | none |
| Pause or Resume Protection | none |
| Show the FoxyLock Menu | none |
| Open FoxyLock Settings | none |

On a lock screen, ⌘W closes the window, ⌘H and ⌘M hide the app, and ⌘Q quits it.

## Install

1. Download the **FoxyLock** `.dmg` from the [latest release](https://github.com/OneAboveAll1964/FoxyLock/releases/latest).
2. Open it and drag **FoxyLock** to **Applications**.
3. Open FoxyLock. It isn't notarized by Apple, so the first time macOS says it can't check it. Open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.
4. The welcome window helps you choose the apps to lock and how to unlock them.

FoxyLock lives in the menu bar. If the notch or a full menu bar hides its icon, set the **Show the FoxyLock Menu** shortcut, or open FoxyLock from Applications to see its settings.

FoxyLock has no updater, by design. Watch this repository's releases to hear about new versions.

## Permissions

| Permission | What it's for | Needed? |
| --- | --- | --- |
| Accessibility | Closing, zooming and moving locked windows from their lock screens, covering a window the instant it opens, and noticing when a hidden locked app closes one | Optional |
| Notifications | Alerts about failed unlock attempts | Optional |
| Bluetooth | Locking apps when your Apple Watch moves away | Optional |
| Screen Recording | FoxyLock reads where windows are, never what's in them | Never |

macOS ties the Accessibility permission to the signature of the copy you gave it to. Releases from 1.0.3 on are all signed with the same FoxyLock certificate, so the permission carries over when you update. Coming from 1.0.2 or earlier, or from a copy you built yourself, macOS stops counting it once, even though System Settings still shows it switched on. Click **Allow** in FoxyLock's About pane: FoxyLock clears the old entry and macOS asks again. If it still shows Allow, remove FoxyLock from the Accessibility list with the − button and click Allow again.

## Privacy

FoxyLock makes no network connections. It has no updater, analytics, accounts or package dependencies, and everything stays on your Mac:

- Settings and the list of protected apps live in FoxyLock's preferences.
- The FoxyLock password is never stored. Only a salted PBKDF2-SHA256 hash is kept, in a file only you can read.
- Touch ID and Apple Watch go through macOS, so FoxyLock never sees fingerprint data.
- The activity log is a local file you can turn off, export and clear.

## Good to know

- **Notifications** come from macOS, not the app, so their banners can show message previews while an app is locked. Set the app's previews to *When Unlocked* or *Never* in System Settings › Notifications, or let FoxyLock quit the app while it's locked.
- **You can't lock yourself out.** Terminal, Activity Monitor, System Settings and other system tools can never be locked.
- **Lock screens never show a blurred copy of the window.** That would take Screen Recording, which FoxyLock never asks for, so Frosted and Dark use the colors of the app's icon instead.
- **An app lock is not encryption.** Anyone who can quit processes as you can stop FoxyLock, so keep a login password and FileVault on, and turn on *Ask before quitting FoxyLock*.
- **Stage Manager** shows small live thumbnails of other apps. Use the Hide App style for apps you lock while using Stage Manager.
- **Minimized windows** keep their own picture in the Dock, where no lock screen can cover it. Close a locked app's windows instead of minimizing them.
- **Mission Control**: clicking a locked app's Dock icon while Mission Control is open can show its window for a frame or two as Mission Control closes. macOS shows the app before FoxyLock can hide it again.

## Build from source

You need macOS 14 or later and Xcode 26 or later. FoxyLock has no packages to download, so it builds without a network connection.

```bash
git clone https://github.com/OneAboveAll1964/FoxyLock.git
cd FoxyLock
xcodebuild -project FoxyLock.xcodeproj -scheme FoxyLock -configuration Release -derivedDataPath build build
open build/Build/Products/Release/FoxyLock.app
```

Or open `FoxyLock.xcodeproj` and press ⌘R. See [CONTRIBUTING.md](CONTRIBUTING.md) for the project layout and conventions, and [SECURITY.md](SECURITY.md) to report a vulnerability.

### Making a release

`scripts/release.sh` builds FoxyLock for Apple silicon and Intel, signs it, and packs the DMG, the ZIP and their SHA-256 checksums into `build/release`.

It signs with a self-signed certificate, so no Apple developer account is needed. Run `scripts/create-signing-identity.sh` once on the Mac that makes releases. It keeps the certificate in `~/Library/Keychains/FoxyLock-Signing.keychain-db` and saves that keychain's password in your login keychain as *FoxyLock Signing Keychain*. Back both up, and never make a new certificate: releases signed with another one ask everyone for Accessibility again.

## Author

FoxyLock is made by **[OneAboveAll1964](https://github.com/OneAboveAll1964)**.

## License

FoxyLock is released under the MIT License. See [LICENSE](LICENSE).
