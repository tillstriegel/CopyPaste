# CopyPaste

A local clipboard manager for macOS 14 or later. Built with Swift, AppKit and SwiftUI. No third-party dependencies.

Run `./scripts/build.sh` with Apple's command line tools installed. Open `dist/CopyPaste.app`.

## Design constraints

- Store history in Application Support on this Mac. Do not send clips, preview links online or sync projects.
- Capture new changes only. Skip concealed and transient items. Let the user pause recording and ignore apps.
- Keep the previous app ready for paste. If direct paste is unavailable, leave the selected content on the clipboard.
- Keep items saved in projects when history expires.
