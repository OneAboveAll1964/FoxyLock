# Contributing to FoxyLock

## Building

- macOS 14 or later, Xcode 26 or later.
- `open FoxyLock.xcodeproj` and press ⌘R, or build with `xcodebuild -project FoxyLock.xcodeproj -scheme FoxyLock build`.
- FoxyLock has no package dependencies and must never need the network to build or run.

## Project layout

```
FoxyLock/
  App/        Entry point and app delegate
  Core/       Engine, window tracking, authentication, storage, services (no UI)
  Lock/       The covers laid over locked windows
  Models/     Codable settings and data types
  UI/         Menu bar, settings and onboarding
  Resources/  Assets, Info.plist, entitlements
```

## Conventions

- Swift with main-actor isolation by default; mark plain data types `nonisolated`.
- SwiftUI for windows and views, AppKit where it's needed (panels, the status item, window levels).
- Follow Apple's design: system materials, SF Symbols, standard controls, sentence-case help text.
- Commit messages in the imperative, one logical change per commit, each commit building.

## Safety while developing

Terminal, Activity Monitor, System Settings and other system tools can never be locked, so a bug can't lock you out of the tools you'd use to fix it. There is deliberately no key that dismisses lock screens: it would let anyone past them.

## Reporting issues

Open an issue in this repository with the steps to reproduce, your macOS version and the FoxyLock version.
