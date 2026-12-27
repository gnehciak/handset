# Handset

Use a phone as the Mac's trackpad, keyboard, slide remote and media remote. The phone needs no app: scan the code from the menu bar icon and the controls open in its browser.

## Install

Download Handset.zip from [Releases](https://github.com/gnehciak/handset/releases/latest), unzip it and move Handset to Applications. It isn't notarized, so the first time macOS blocks it: choose Open Anyway in System Settings, Privacy & Security. It keeps itself up to date from the releases here.

Or build it:

    ./build.sh --install     # builds, installs to /Applications, opens

Needs macOS 13 or later. macOS asks once for Accessibility. The signing key in `.signing` keeps that granted across rebuilds.

Trackpad: tap to click, two fingers to scroll, two-finger tap to right-click, pinch to zoom (⌘+ and ⌘−), tap then slide to drag, three fingers for Spaces, Mission Control and App Exposé.

- `Server.swift`: page and WebSocket on port 47800. Messages are ChaCha20-Poly1305, keyed from the part of the link after `#`, which never crosses the network. New Code in the menu shuts out phones that had the old one. The page itself is plain http, so this protects against listening in, not against someone who can alter traffic on the network.
- `Input.swift`: messages to mouse, scroll and key events
- `Laser.swift`: the red dot
- `web/`: the phone page

`./release.sh [version]` publishes a new version.

Slow moments seen by the phone are timed in `~/Library/Logs/Handset.log`. `tests/lag.js` measures the installed app and moves the real pointer.

Tests: `node tests/secure.test.js`, and `node tests/e2e.js pad|keys|rest` (side by side; see its header). They use `HANDSET_DRY=1`, which prints events instead of posting them.

MIT licence.
