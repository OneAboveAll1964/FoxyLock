# Changelog

All notable changes to FoxyLock are listed here. FoxyLock follows [Semantic Versioning](https://semver.org).

## [1.0.6] - 2026-12-22

### Changed

- Frosted and Dark lock screens have their own soft background, made from the colors of the app's icon. Before, they were see-through glass that showed whatever was behind the locked app.

### Fixed

- The lock screen's background no longer flickers or changes a moment after an app locks. It looks the same from the first frame until you unlock.
- The close, minimize and zoom buttons show their symbols while the pointer is over them and hide them when it leaves, as in any Mac window. They also work on a lock screen in the background without bringing it forward.
- Opening a locked app from another desktop or from a full-screen app no longer covers the whole screen before the lock screen moves to the window. Lock screens stay on their window's desktop and slide with it.
- Starting FoxyLock, opening its Settings or clicking it in the Dock no longer brings every locked app to the front.
- With two locked apps open, clicking one brings only that one to the front.
- Opening a locked app while another one is unlocked in front no longer ends at the other app's lock screen.
- Leaving a lock screen right after it opened no longer leaves it on top of the app you went to, or brings you back to it.
- ⌘Tab at a lock screen goes back to the app you came from. Before, you stayed at the same lock screen.
- Opening an app from the Dock or a launcher while a lock screen is in front now brings that app forward. macOS kept it behind the lock screen, because of the password field.
- Closing Mission Control at a lock screen leaves you at that lock screen.
- Unlocking an app always brings that app to the front. Once in a while, another one came forward instead.
- Quitting or updating FoxyLock no longer leaves an app it was hiding hidden.
- Hiding FoxyLock with ⌘H, or with Hide Others in another app, no longer uncovers locked windows.
- Lock screens come forward about 15 ms sooner when you switch to a locked app, so the app's window can't flash by first when the Mac is busy.
- An app you hid yourself no longer shows for a moment before its lock screen when you open it.
- An app set to lock some time after you leave it now also locks while you're at another app's lock screen.
- Your typing can no longer go to another app for a moment while you enter your password.
- If FoxyLock stops unexpectedly, the apps it was hiding get their lock screens back when it starts again, and apps you hid yourself stay hidden.
- Settings › Activity lists the newest events first. It listed the oldest first, and stopped showing new ones after 300.
- Settings › Unlocking no longer asks you to add a fingerprint when Touch ID is only unavailable because the lid is closed.

## [1.0.5] - 2026-12-22

### Fixed

- With "After switching to another app" set to at once and "Keep locked apps hidden" on, switching from WhatsApp to another app no longer brings its lock screen over the app you switched to. WhatsApp, like other Mac Catalyst apps, can be reported as inactive only after the app you switched to, and FoxyLock then hid it straight away and put its lock screen in front of every window. The lock screen now stays where WhatsApp's window was, behind the app you're using.
- A locked app is now hidden only once it has noticed you switched away, whatever order macOS reports the switch in.
- The lock screen of a hidden app no longer comes forward when the front window of the app you're using has just closed.

## [1.0.4] - 2026-12-22

### Fixed

- With "After switching to another app" set to at once, going from an app such as WhatsApp to FoxyLock's Settings no longer brings its lock screen over Settings or takes the keyboard. The app locks behind Settings, and Settings keeps the front.
- An app that locks as you switch away is now hidden only once macOS has finished switching. Hiding it sooner could bring Finder or another app forward for a moment.
- Opening FoxyLock's menu no longer counts as switching away, so the app you're using doesn't lock behind the menu.
- Clicking Cancel or Use Password on the Touch ID prompt keeps the lock screen in front, with the password field ready for typing. Before, macOS could hand the front to another app as the prompt closed, so the lock screen went behind it and your typing went there. The prompt also no longer reopens by itself right after you close it.

## [1.0.3] - 2026-12-21

### Changed

- Closing an unlocked app's last window, such as WhatsApp's, locks the app about half a second later instead of up to two and a half seconds later. Most of that half second is the window's own closing animation.
- An app whose windows were minimized, or that keeps its closed windows hidden, still locks after a second. So does an app opened in the last 15 seconds, since some apps swap a splash window for their main one.
- Releases are now signed with one FoxyLock certificate, so the Accessibility permission carries over to updates. Coming from 1.0.2 or earlier, allow it once more.

## [1.0.2] - 2026-12-21

### Added

- Back and Forward buttons in Settings, as in System Settings, also with ⌘[ and ⌘].

### Fixed

- Closing a locked app's last window, such as WhatsApp's, no longer brings its lock screen back a moment later or over the app you switch to. An app that locks with nothing on screen steps aside instead.
- A lock screen whose window closes, from its close button, ⌘W or the app itself, goes away and gives the front back to the app you were using. Some apps keep a closed window in memory; for those FoxyLock needs Accessibility to notice. Quitting with ⌘Q or hiding with ⌘H from a lock screen does the same.
- Opening a locked app from the Dock and leaving it at once no longer leaves its lock screen over the app you went to.
- Switching to a locked app, or opening App Exposé or Mission Control over it, no longer shows its window for a split second above its lock screen.
- Clicking a locked app's Dock icon in Mission Control hides the app again at once, so at most a few frames of its window show as Mission Control closes.
- Reopening a locked app with Accessibility on no longer shows its first window before its lock screen.
- A thin band of a locked app's new window no longer shows around its lock screen while the window opens.
- The window buttons in Settings no longer move between panes with and without toolbar buttons.
- FoxyLock notices the moment you allow Accessibility and starts using it, with no restart.
- After an update, FoxyLock could keep showing Allow for Accessibility while System Settings showed it switched on. Clicking Allow now clears the old entry, so macOS asks again.

## [1.0.1] - 2026-12-21

### Fixed

- A hidden locked app that showed itself without coming forward, while you were at another app's lock screen, could appear for a frame or two before its lock screen covered it again. Its lock screen now stays on top until you leave the lock screen.

## [1.0.0] - 2026-12-21

The first release.

### Locking

- Lock screens cover only a locked app's windows and follow them as they move, resize, change Spaces or go full screen. The rest of the screen stays usable.
- Three lock styles, for all apps or per app: Cover Windows, Hide App and Cover Screen.
- Locked apps are kept hidden in the background, so Mission Control, App Exposé, window previews and screen sharing show only their lock screens.
- Lock screens have real window buttons: close, hide or zoom a locked window, drag it by its top edge, and quit the app with ⌘Q.
- Open and Save dialogs, Quick Look and other windows a locked app shows through a helper are covered too.
- An app asks again after you quit and reopen it, and after FoxyLock restarts.

### Locking again

- After you switch to another app, at once or after a delay.
- After the Mac is inactive for a while, 5 minutes by default.
- After an unlock time limit, when the app's windows close, when it's hidden, on sleep, screen lock or user switching, and when your Apple Watch moves away.
- Rules can be shared by all apps or set per app.
- An app that stays locked can be quit automatically, so its notifications stop too.

### Unlocking

- Touch ID, Apple Watch, your Mac login password or a separate FoxyLock password, which is kept only as a salted hash.
- Touch ID can start as soon as a locked app comes forward, and one unlock can open every locked app.
- Repeated wrong passwords add a growing wait, with optional alerts and an activity log.

### Shortcuts and menu

- Global shortcuts: Lock All Apps (⌃⌥⌘L), Lock the App in Front, Pause or Resume Protection, Show the FoxyLock Menu and Open FoxyLock Settings.
- A menu bar menu with each protected app's state, quick locking and pausing for a set time.

### Privacy and safety

- Works fully offline: no network connections, updater, analytics, accounts or package dependencies.
- Needs no Screen Recording access. Accessibility is optional.
- Opening settings, pausing protection and quitting FoxyLock can ask for authentication.
- System tools such as Terminal, Activity Monitor and System Settings can never be locked, so you can't lock yourself out.

### Design

- Settings in the style of System Settings, a lock screen with a Frosted, Dark or Solid background, and a native icon for macOS 26 and later.

[1.0.6]: https://github.com/OneAboveAll1964/FoxyLock/releases/tag/v1.0.6
[1.0.5]: https://github.com/OneAboveAll1964/FoxyLock/releases/tag/v1.0.5
[1.0.4]: https://github.com/OneAboveAll1964/FoxyLock/releases/tag/v1.0.4
[1.0.3]: https://github.com/OneAboveAll1964/FoxyLock/releases/tag/v1.0.3
[1.0.2]: https://github.com/OneAboveAll1964/FoxyLock/releases/tag/v1.0.2
[1.0.1]: https://github.com/OneAboveAll1964/FoxyLock/releases/tag/v1.0.1
[1.0.0]: https://github.com/OneAboveAll1964/FoxyLock/releases/tag/v1.0.0
