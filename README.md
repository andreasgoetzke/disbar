<p align="right">EN · <a href="docs/README.zh-Hans.md" title="简体中文">简体</a> · <a href="docs/README.zh-Hant.md" title="繁體中文">繁體</a> · <a href="docs/README.ru.md" title="Русский">РУС</a></p>

<h1 align="center">
  <img src="Assets/readme-header.svg" alt="Disbar" width="188" height="64">
</h1>

<p align="center">
  Hide the pesky <strong>System &amp; App Protection Override</strong> Live Activity and menu bar icon.  Resist the Apple nanny state!
</p>

<p align="center">
  <strong><a href="https://github.com/stuible/disbar/releases/latest">Download Disbar</a></strong>
  &nbsp;·&nbsp; <a href="#install-with-homebrew">Install with Homebrew</a>
  &nbsp;·&nbsp; macOS 27.3 and 27.4
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Assets/screenshots/main-dark.png">
    <img src="Assets/screenshots/main-light.png" alt="Disbar's window: Disbar is enabled, with the Protection Override Indicator set to None, so neither the Live Activity nor the menu bar icon appears." width="500">
  </picture>
</p>

## Features

- **Choose what macOS shows** when an app uses Protection Override: nothing, a small menu bar icon, or the Live Activity (the Dynamic Island pill on supported MacBook Pros).
- **Trusted Apps:** show that indicator only for apps you haven't trusted, so the apps you rely on stay quiet. New apps can be trusted automatically too.
- **Keeps it that way:** catches the fallback menu bar icon when macOS brings it back after a restart, wake or unlock, usually before you see it. Works without Protection Override too ([#25](https://github.com/stuible/disbar/issues/25)).

## Download & Install

**[Download the latest release (`Disbar.dmg`)](https://github.com/stuible/disbar/releases/latest)** (macOS 27.3+, Apple Silicon).

1. **Install:** open the DMG and drag **Disbar** to **Applications**.
2. **Open Disbar** and click **Continue** on the welcome screen.
3. **Allow access:** click **Allow…** next to each settings file, then **Allow** in the window that opens. If macOS asks about data from other apps, click **Allow**. No Full Disk Access needed.
   - **System & App Protection Override (recommended):** lets Disbar confirm the menu bar icon is gone and remove it again right away if it returns. Without it, Disbar still hides the icon using macOS's log, but can't confirm it on screen. Click **Open Settings…**, add Disbar with **+**, click **OK** next to each item, then **Allow System & App Protection Override**.
4. Click **Continue** and **choose what you see:** **None**, **Menu Bar Icon** or **Live Activity**. If you choose the icon or the Live Activity, use **Show it for** to pick **All Apps** or only **Untrusted Apps**. Then click **Done**.

Disbar only changes two of macOS's own settings files: Control Center's menu bar list (`~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences`) and the list of apps with a hidden Live Activity (`~/Library/Preferences/com.apple.universalaccess.plist`). Nothing leaves your Mac.

### Using Disbar

- **Protection Override Indicator:** what macOS shows while an app uses Protection Override.
  - **None:** nothing. Disbar hides both the Live Activity and the menu bar icon that macOS shows in its place.
  - **Menu Bar Icon:** Live Activities stay hidden, and only the small menu bar icon appears.
  - **Live Activity:** the Live Activity, as macOS shows it.
- **Show it for:** **All Apps**, or **Untrusted Apps** only. With **Untrusted Apps**, the **Trusted Apps** list shows every app that uses Protection Override, most recently used first. Turn an app on to trust it, and trusted apps never show an indicator. **Trust new apps automatically** decides whether apps Disbar hasn't seen yet are trusted too. **+** adds an app and trusts it. With **Live Activity**, **−** removes one from the list.

### Troubleshooting

- **Check the status line** at the top of Disbar's window. It says what Disbar has confirmed, or what needs attention. If there's something you can do from there, a button appears under the message.
- **Access missing or revoked:** choose **Disbar › Permissions…** to reopen the access step and click **Allow…** again.
- **Icon came back after a reboot, or the status says "can't confirm":** check whether System & App Protection Override is allowed for Disbar. Even with access, macOS sometimes can’t report whether the icon is visible. Disbar shows a question mark and retries hiding the icon if the log indicates it recently appeared. Without Protection Override, Disbar removes the icon after login, wake and MenuBarAgent restarts using macOS's log, but can't check the screen.

### Uninstalling

Open Disbar and choose **Disbar › Uninstall Disbar…**. Disbar restores the menu bar and Live Activity settings it saved before changing them, removes itself from Login Items, and moves itself to the Trash. Afterwards you can remove its access in **System Settings › Privacy & Security**.

## Why?

On macOS 27.3 and later, apps granted **System & App Protection Override** (formerly _Accessibility_ in earlier macOS versions) trigger a persistent Live Activity or Dynamic Island pill on supported MacBook Pros. This wart of a UI element is unbecoming to some and offensive to others.  Even after turning off the per-app Live Activity switch in System Settings, macOS replaces it with a permanent fallback menu bar icon owned by `AXVisualSupportAgent` that cannot be hidden through normal macOS settings.

> [!NOTE]
> Hey Apple!  Please [Sherlock](https://en.wikipedia.org/wiki/Sherlock_(software)#Sherlocked_as_a_term) this app!

### How Disbar Works

Disbar changes two macOS settings for you: one that hides the Live Activity, and one that removes the fallback icon from the menu bar. They're the same kind of settings you could change yourself if macOS had switches for them. Disbar runs quietly in the background and changes them again if macOS turns the indicator back on, for example after a restart or when another app starts using Protection Override.

**Why it's safe**

- System Integrity Protection stays on. Disbar doesn't change system files or install anything outside its own app.
- Disbar only touches the settings for these two indicators. Focus, Clock, Notification Center and other apps' Live Activities keep working normally.
- Disbar saves the original settings first. **Disbar › Uninstall Disbar…** puts them back.
- System Settings still shows which apps have Protection Override, so you can always check there.

**What it needs**

- macOS 27.3 or later on Apple Silicon.
- Access to two settings files. During setup you pick each one, and macOS gives Disbar access to just those. No Full Disk Access required.
- Optional: System & App Protection Override for Disbar itself, so it can see the menu bar and confirm the icon is gone.

<details>
<summary><strong>The Nerdy Details</strong></summary>

- **Hide Live Activity:** calls `_AXAPIUsageSetLiveActivityHiddenForClient` in `/usr/lib/libAccessibility.dylib` for each app macOS lists as a Protection Override client: every app, or only trusted ones. With **Live Activity** for **All Apps**, Disbar only undoes its own changes. While anything is hidden, Disbar watches macOS's list of apps using Protection Override, new event taps and the public unified log (`MenuBarAgent` Live Activity events) to catch new apps within a second or two, with a 15-second check as a backup.
- **Menu bar icon for untrusted apps:** Live Activities stay hidden for every app, and Disbar shows the menu bar icon again only while an app outside the Trusted Apps list is using Protection Override.
- **Hide Fallback Menu Bar Icon:** uses `CFPreferences` to turn off `AXVisualSupportAgent`’s status item in both user-wide and Mac-specific preferences. In Control Center’s `trackedApplications` list, Disbar changes only `isAllowed` for an existing entry, preserving its other settings. `MenuBarAgent` ignores that setting when it creates a new icon, as it does after wake, unlock and login. It only obeys a change from allowed to not allowed made after that, which it treats as the user removing the icon, so no ⌘-drag is needed. So while there's no icon, Disbar leaves the entry allowed, and marks it not allowed as soon as the unified log shows `MenuBarAgent` creating one, usually before it's drawn. If an icon is already showing, Disbar briefly marks it as allowed and then not allowed again. Quitting Disbar leaves the entry not allowed. With Protection Override allowed, Disbar checks the menu bar directly (Accessibility). Without it, Disbar watches `MenuBarAgent`'s status-item scene events in the unified log and treats the icon's scenes being unregistered after the flip as confirmation. That's a strong hint, not a look at the screen, so the window says "can't confirm".
- **Access to just two settings files:** both are protected by macOS. Choosing each one in an Open panel inside Disbar gives Disbar access to only that file or folder, and Control Center's folder also gets macOS's "data from other apps" permission. macOS remembers both, and Disbar also keeps a security-scoped bookmark for each. AXVisualSupportAgent's Mac-specific preferences need no permission.
- **Everything else keeps working:** Focus, Live Activities from other apps, and Clock → Notification Center all work normally.
- **SIP stays enabled:** Disbar never modifies system files or requires disabling System Integrity Protection.

</details>

## Install with Homebrew

```bash
brew trust stuible/tap   # newer Homebrew asks you to trust third-party taps once
brew install --cask stuible/tap/disbar
```

Then open Disbar from Applications and follow the setup above. Disbar updates itself, so `brew upgrade` isn't needed. Use `brew uninstall --cask disbar` to remove it.

## Opening Disbar Without Its Window

**Open at login** already starts Disbar in the background. If you start Disbar with something else, such as a script or another launcher, use this command each time:

```bash
open -gn -a Disbar --args --background
```

If Disbar is already running, the command leaves its window alone. To see the window, open Disbar normally.

If you used the previous command, add `-gn` to your script. The `-g` keeps Disbar in the background and `-n` ensures macOS passes `--background` to a new process. That process exits if Disbar is already running. Without `-n`, macOS can discard the argument and open the window.

## Help Translate Disbar

Add your language, or improve one Disbar already has, with a pull request. All the text is in one file, and you don't need Xcode. **[How to translate Disbar](Localization/README.md)**

## Building from Source (Developers)

### Requirements

- **macOS 27.3+** (Apple Silicon)
- **Xcode 27.3+**, selected with `xcode-select`. The Command Line Tools alone can't compile Disbar's SwiftUI code or its translations.
  - `build.sh` downloads [Sparkle](https://sparkle-project.org) (used for auto-updates) into `Vendor/` the first time it runs.
  - `build.sh` compiles the macOS 27 Icon Composer bundle (`Assets/AppIcon.icon`) and the translations (`Localization/Localizable.xcstrings`) into the app.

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

macOS ties Disbar's file access and Protection Override permission to its signing identity and bundle ID. To test setup from scratch without touching an installed copy's permissions, copy the build to a path containing `/build/` (Disbar offers to move itself to Applications from anywhere else), give it a different `CFBundleIdentifier`, and re-sign it ad hoc. Ad-hoc copies hide and show the menu bar icon more slowly than a signed build in /Applications, so check speed with a signed build.

### Notarizing a Release Build Manually

If you have a `Developer ID Application` certificate and a `notarytool` keychain profile configured:

```bash
./build.sh
ditto -c -k --sequesterRsrc --keepParent build/Disbar.app /tmp/Disbar-notary.zip
xcrun notarytool submit /tmp/Disbar-notary.zip --keychain-profile "YOUR_PROFILE" --wait
xcrun stapler staple build/Disbar.app
spctl --assess --type execute --verbose=4 build/Disbar.app
```

## Credits

- **Hiding the menu bar icon:** the `NSStatusItem VisibleCC Item-0` setting was found by [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/) in [this r/MacOSBeta thread](https://www.reddit.com/r/MacOSBeta/comments/1yalagn/), with an updated command [shared by @itspdfu](https://x.com/itspdfu/status/2127992406125498643). The Control Center `trackedApplications` allowlist script comes from the [r/MacOSBeta](https://www.reddit.com/r/MacOSBeta/) macOS 27.3 RC thread.
- **Access without Full Disk Access:** [NoLive (`syscl/NoLive`)](https://github.com/syscl/NoLive) by [@syscl](https://github.com/syscl) showed that per-file grants work. [@Ein-Tim](https://github.com/Ein-Tim) pointed us to it, and [@adinklotz](https://github.com/adinklotz) asked for narrower permissions in [#11](https://github.com/stuible/disbar/issues/11).
- **Spotting new Live Activities:** the unified-log approach is inspired by [Dimble (`fif7y/dimble`)](https://github.com/fif7y/dimble).
- **Auto-updates:** [Sparkle](https://sparkle-project.org).

## License

[MIT](LICENSE)
