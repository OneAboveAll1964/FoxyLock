# Security

## Reporting a vulnerability

Please don't open a public issue. Use GitHub's private vulnerability reporting for this repository and include the steps to reproduce, the impact and, if you have one, a fix.

## Design

- **Offline**: FoxyLock makes no network connections and has no updater, analytics or package dependencies.
- **No stored password**: the FoxyLock password is kept only as a salted PBKDF2-SHA256 hash (310,000 rounds) in a file readable only by you.
- **Biometrics and Apple Watch** go through LocalAuthentication; FoxyLock never sees fingerprint data.
- **Typing stays private**: the lock screen takes keyboard focus away from the locked app and uses secure input while the password field is active.
- **Attempt limits**: repeated wrong passwords add a growing wait, and attempts can be logged and notified.
- **Self-protection**: settings, pausing and quitting can require authentication.
- **No lockout**: system tools such as Terminal, Activity Monitor and System Settings can never be locked.
- **Known limits**: notification banners come from macOS and can show previews unless you hide them in System Settings › Notifications; an administrator or anyone who can quit processes as you can stop FoxyLock.
