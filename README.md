<p align="center">
  <img src="Assets/icon.png" alt="Disbar App Icon" width="128" height="128">
</p>

# Disbar

A tiny, native macOS 27.3+ utility to hide the persistent **System & App Protection Override** Live Activity and fallback menu bar icon, without disabling SIP or leaving an icon in your Dock or menu bar.


## Download & Install

**[Download the latest release (`Disbar.dmg`)](https://github.com/stuible/disbar/releases/latest)** (macOS 27.3+, Apple Silicon).

Prefer Homebrew? See [Install with Homebrew](#install-with-homebrew).

1. **Install:** Open the DMG and drag **Disbar** onto **Applications**. If you open Disbar from anywhere else, it offers to move itself there.
2. **Open Disbar** and follow the short setup:
   - **Full Disk Access (required):** macOS keeps its "Allow in the Menu Bar" list in a protected Control Center preferences file, and Disbar needs access to mark the Protection Override icon as not allowed. As soon as you turn it on, Disbar turns everything on by itself. No restart is needed.
   - **System & App Protection Override (recommended):** lets Disbar check whether the icon is still showing (for example after a reboot) and remove it automatically.
3. **Check the status panel** at the top of the window. Three green checks mean the Live Activities are hidden, the menu bar icon is hidden, and Disbar starts at login. Anything that still needs attention shows in orange or red, with a **Fix…** button where Disbar can help.
4. **Updates** are checked automatically (v1.3.0 and later). Use **Check for Updates…** to check now.
5. **Close the window:** Disbar keeps running invisibly, with no Dock or menu bar icon. Reopen it from Applications anytime to change settings.

### Uninstalling
Open Disbar and click **Uninstall…**. Disbar restores the menu bar and Live Activity settings it saved before changing them, removes itself from Login Items, and moves itself to the Trash.

---

## Why?

In macOS 27.3, apps granted **System & App Protection Override** (formerly *Accessibility* in earlier macOS versions) trigger a persistent Live Activity (and Dynamic Island pill on supported MacBook Pros). Even after turning off the per-app Live Activity switch in System Settings, macOS replaces it with a permanent fallback menu bar icon owned by `AXVisualSupportAgent` that cannot be hidden through normal macOS settings.

Older versions did not save original settings. Disbar leaves settings without a saved original alone.

### How Disbar Works
- **Hide Live Activity:** calls `_AXAPIUsageSetLiveActivityHiddenForClient` in `/usr/lib/libAccessibility.dylib` for every app macOS lists as a Protection Override client. Turning this option off keeps Live Activities visible across checks and launches. When enabled with menu bar hiding, Disbar follows the public unified log (`MenuBarAgent` Live Activity events) to catch new apps within a second or two, with a 15-second check as a backup.
- **Hide Fallback Menu Bar Icon:** sets `NSStatusItem VisibleCC Item-0 = false` for `AXVisualSupportAgent` and adds it to Control Center's `trackedApplications` list (System Settings → Menu Bar → Allow in the Menu Bar) as not allowed. If the icon still shows, Disbar briefly marks it as allowed and then not allowed again while `MenuBarAgent` is running. `MenuBarAgent` treats that change as the user removing the icon, so no ⌘-drag is needed.
- **Everything else keeps working:** Focus, Live Activities from other apps, and Clock → Notification Center all work normally.
- **SIP stays enabled:** Disbar never modifies system files or requires disabling System Integrity Protection.

---

## Install with Homebrew

```bash
brew trust stuible/tap   # newer Homebrew asks you to trust third-party taps once
brew install --cask stuible/tap/disbar
```

Then open Disbar from Applications and follow the setup above. Disbar updates itself, so `brew upgrade` isn't needed. Use `brew uninstall --cask disbar` to remove it. Casks newer than 1.3.3 run Disbar’s restore command before removal. For older casks, use **Uninstall…** in Disbar first.

---

## Building from Source (Developers)

### Requirements
- **macOS 27.3+** (Apple Silicon)
- **Xcode Command Line Tools** (`xcode-select --install`) for `swiftc` and `clang`
  - `build.sh` downloads [Sparkle](https://sparkle-project.org) (used for auto-updates) into `Vendor/` the first time it runs.
  - *Note:* If full Xcode is installed, `build.sh` compiles the native macOS 27 Icon Composer bundle (`Assets/AppIcon.icon`) via `actool` into `Assets.car` + `AppIcon.icns`. On CLT-only machines, it falls back to the prebuilt `Assets/AppIcon.icns`.

### Build & Run Locally
```bash
git clone https://github.com/stuible/disbar.git
cd disbar
chmod +x build.sh
./build.sh
```

Copy the built app to `/Applications` and launch it:
```bash
rm -rf /Applications/Disbar.app
ditto build/Disbar.app /Applications/Disbar.app
open /Applications/Disbar.app
```

### Code Signing & Persistent Permissions
`build.sh` automatically looks for a signing identity in your keychain in this order (or you can override with `SIGN_IDENTITY="Your Cert" ./build.sh`):
1. `Developer ID Application:` signs with `--options runtime --timestamp` (ready for notarization).
2. `Apple Development:` keeps **System & App Protection Override** permission intact across local rebuilds.
3. Ad-hoc (`-`): fallback if no certificate is installed (macOS will require re-granting permission after each rebuild).

### Publishing a Release
`scripts/release.sh` builds the app, notarizes it, creates the DMG and zip, publishes the GitHub release, updates the Sparkle `appcast.xml`, and bumps the cask in [`stuible/homebrew-tap`](https://github.com/stuible/homebrew-tap). It uses the version in `Info.plist` and optional notes from `scripts/notes/<version>.md`. It needs a `notarytool` keychain profile (default `disbar-notary`) and Sparkle's EdDSA key in the keychain (`generate_keys --account disbar`).

### Notarizing a Release Build Manually
If you have a `Developer ID Application` certificate and a `notarytool` keychain profile configured:
```bash
./build.sh
ditto -c -k --sequesterRsrc --keepParent build/Disbar.app /tmp/Disbar-notary.zip
xcrun notarytool submit /tmp/Disbar-notary.zip --keychain-profile "YOUR_PROFILE" --wait
xcrun stapler staple build/Disbar.app
spctl --assess --type execute --verbose=4 build/Disbar.app
```

---

## Credits

- **Hiding the menu bar icon:** the `NSStatusItem VisibleCC Item-0` setting was found by [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/) in [this r/MacOSBeta thread](https://www.reddit.com/r/MacOSBeta/comments/1yalagn/), with an updated command [shared by @itspdfu](https://x.com/itspdfu/status/2127992406125498643). The Control Center `trackedApplications` allowlist script comes from the [r/MacOSBeta](https://www.reddit.com/r/MacOSBeta/) macOS 27.3 RC thread.
- **Spotting new Live Activities:** the unified-log approach is inspired by [Dimble (`fif7y/dimble`)](https://github.com/fif7y/dimble).
- **Auto-updates:** [Sparkle](https://sparkle-project.org).

## License

MIT
