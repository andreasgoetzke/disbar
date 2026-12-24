<p align="right"><a href="../README.md" title="English">EN</a> · 简体 · <a href="README.zh-Hant.md" title="繁體中文">繁體</a> · <a href="README.ru.md" title="Русский">РУС</a></p>

<h1 align="center">
  <img src="../Assets/readme-header.svg" alt="Disbar" width="188" height="64">
</h1>

<p align="center">
  隐藏烦人的<strong>“系统与App保护覆盖”</strong>实时活动和菜单栏图标。向 Apple 的“保姆式”管控说不！
</p>

<p align="center">
  <strong><a href="https://github.com/stuible/disbar/releases/latest">下载 Disbar</a></strong>
  &nbsp;·&nbsp; <a href="#使用-homebrew-安装">使用 Homebrew 安装</a>
  &nbsp;·&nbsp; macOS 27.3 和 27.4
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../Assets/screenshots/main-dark.zh-Hans.png">
    <img src="../Assets/screenshots/main-light.zh-Hans.png" alt="Disbar 窗口：Disbar 已启用，保护覆盖指示器设为“不显示”，因此实时活动和菜单栏图标都不会出现。" width="500">
  </picture>
</p>

## 功能

- **选择 macOS 显示什么：** 当应用使用保护覆盖时，可以完全不显示、只显示一个小的菜单栏图标，或显示实时活动（在拥有灵动岛的 MacBook Pro 上会以胶囊形式显示在灵动岛上）。
- **受信任的应用：** 只对你尚未信任的应用显示指示器。常用应用保持静默。新应用也可以自动设为受信任。
- **持续生效：** 重启、唤醒或解锁后，如果 macOS 重新显示替代的菜单栏图标，Disbar 通常会在你看到之前就将其移除。未授予“系统与App保护覆盖”权限时同样有效（[#25](https://github.com/stuible/disbar/issues/25)）。

## 下载与安装

**[下载最新版本（`Disbar.dmg`）](https://github.com/stuible/disbar/releases/latest)**（macOS 27.3+，Apple 芯片）。

1. **安装：** 打开 DMG，将 **Disbar** 拖入 **“应用程序”** 文件夹。
2. **打开 Disbar**，在欢迎界面点击 **“继续”**。
3. **允许访问：** 点击每个设置文件旁边的 **“允许…”**，然后在弹出的窗口中点击 **“允许”**。如果 macOS 询问是否允许访问其他应用的数据，请点击 **“允许”**。无需“完全磁盘访问权限”。
   - **系统与App保护覆盖（推荐）：** 让 Disbar 能够确认菜单栏图标已消失，并在图标再次出现时立即移除。不授予此权限时，Disbar 仍会借助 macOS 日志隐藏图标，但无法在屏幕上确认结果。点击 **“打开设置…”**，用 **+** 添加 Disbar，依次点击每项旁边的 **“好”**，然后点击 **“允许系统与App保护覆盖”**。
4. 点击 **“继续”**，然后**选择显示方式：** **“不显示”**、**“菜单栏图标”** 或 **“实时活动”**。如果选择菜单栏图标或实时活动，可以在 **“显示对象”** 中选择 **“所有应用”** 或仅 **“未受信任的应用”**。最后点击 **“完成”**。

Disbar 只修改 macOS 自身的两处设置：控制中心的菜单栏图标列表（`~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences`），以及已隐藏实时活动的应用列表（`~/Library/Preferences/com.apple.universalaccess.plist`）。任何数据都不会离开你的 Mac。

### 使用 Disbar

- **保护覆盖指示器：** 应用使用保护覆盖时 macOS 显示的内容。
  - **不显示：** 什么都不显示。Disbar 会同时隐藏实时活动，以及 macOS 用来替代它的菜单栏图标。
  - **菜单栏图标：** 实时活动保持隐藏，只显示小的菜单栏图标。
  - **实时活动：** 按 macOS 的默认方式显示实时活动。
- **显示对象：** **“所有应用”**，或仅 **“未受信任的应用”**。选择 **“未受信任的应用”** 时，**“受信任的应用”** 列表会列出所有使用保护覆盖的应用，最近使用的排在最前面。打开某个应用的开关即表示信任它，受信任的应用永远不会显示指示器。**“自动信任新应用”** 决定是否同样信任 Disbar 尚未记录过的应用。可以用 **+** 添加应用并信任它。选择 **“实时活动”** 时，还可以用 **−** 将应用从列表中移除。

### 疑难解答

- **查看状态信息：** Disbar 窗口顶部会显示 Disbar 已确认的状态或需要处理的问题。如果可以在这里处理，消息下方会出现一个按钮。
- **访问权限缺失或被撤销：** 选择 **Disbar › 权限设置…** 重新打开授权步骤，然后再次点击 **“允许…”**。
- **重启后图标再次出现，或状态显示“无法直接确认”：** 授予“系统与App保护覆盖”权限，让 Disbar 能够查看菜单栏并确认图标已消失。即使已授权，macOS 有时仍无法报告图标是否可见。此时 Disbar 会显示问号。如果日志显示图标刚刚出现，Disbar 会再次尝试隐藏图标。不授予此权限时，Disbar 会在登录、唤醒和 MenuBarAgent 重新启动后借助 macOS 日志移除图标，但无法检查屏幕。

### 卸载

打开 Disbar，选择 **Disbar › 卸载 Disbar…**。Disbar 会还原修改前保存的菜单栏和实时活动设置，将自己从登录项中移除，并移至废纸篓。之后，你可以在 **系统设置 › 隐私与安全** 中移除它的访问权限。

## 为什么需要 Disbar？

在 macOS 27.3 及更高版本中，获得 **“系统与App保护覆盖”** 权限（在更早的 macOS 版本中称为“辅助功能”）的应用会触发一个常驻的实时活动，在拥有灵动岛的 MacBook Pro 上则会显示在灵动岛中。这个碍眼的界面元素，有人嫌它难看，有人觉得它令人反感。即使在“系统设置”中关闭了单个应用的实时活动开关，macOS 也会换上一个由 `AXVisualSupportAgent` 管理的常驻菜单栏图标，而且无法通过常规的 macOS 设置隐藏。

> [!NOTE]
> 嘿，Apple！求你们把这个应用“[Sherlock](https://en.wikipedia.org/wiki/Sherlock_(software)#Sherlocked_as_a_term)”掉吧！（也就是让系统直接内置这项功能，使 Disbar 不再有存在的必要。）

### Disbar 的工作原理

Disbar 会替你修改两项 macOS 设置：一项隐藏实时活动，另一项从菜单栏移除替代图标。如果 macOS 提供了相应的开关，你自己也能修改这类设置。Disbar 在后台安静运行；如果 macOS 重新启用指示器，例如在重启后或有其他应用开始使用保护覆盖时，它会再次修改这些设置。

**为什么安全**

- 系统完整性保护（SIP）保持开启。Disbar 不会修改系统文件，也不会在自身应用之外安装任何内容。
- Disbar 只修改与这两个指示器有关的设置。专注模式、时钟、通知中心和其他应用的实时活动均照常工作。
- Disbar 会先保存原始设置，**Disbar › 卸载 Disbar…** 会将其还原。
- “系统设置”仍会显示哪些应用拥有“系统与App保护覆盖”权限，你可以随时前往查看。

**运行条件**

- 搭载 Apple 芯片的 Mac，运行 macOS 27.3 或更高版本。
- 两处设置文件的访问权限。设置过程中由你逐一选择，macOS 只会授予 Disbar 对这两处的访问权限。无需“完全磁盘访问权限”。
- 可选：为 Disbar 自身授予“系统与App保护覆盖”权限，让它能够查看菜单栏并确认图标已消失。

<details>
<summary><strong>技术细节</strong></summary>

- **隐藏实时活动：** 对 macOS 列为保护覆盖客户端的应用，逐一调用 `/usr/lib/libAccessibility.dylib` 中的 `_AXAPIUsageSetLiveActivityHiddenForClient`，范围可以是所有应用，也可以仅限受信任的应用。如果对 **“所有应用”** 显示 **“实时活动”**，Disbar 只会撤销自己所做的修改。只要有内容处于隐藏状态，Disbar 就会监视 macOS 的保护覆盖使用列表、新的 event tap 以及公开的统一日志（`MenuBarAgent` 的实时活动事件），在一两秒内发现新应用，并以每 15 秒一次的检查作为后备。
- **为未受信任的应用显示菜单栏图标：** 所有应用的实时活动都保持隐藏，仅当“受信任的应用”列表之外的应用正在使用保护覆盖时，Disbar 才会重新显示菜单栏图标。
- **隐藏替代的菜单栏图标：** 使用 `CFPreferences`，在用户级偏好设置和这台 Mac 专属的偏好设置中关闭 `AXVisualSupportAgent` 的状态栏项目。在控制中心的 `trackedApplications` 列表中，Disbar 只修改现有条目的 `isAllowed`，并保留其他设置。`MenuBarAgent` 在唤醒、解锁和登录后创建新图标时会忽略该设置，只响应图标创建之后由“允许”变为“不允许”的更改，并将其视为用户移除了图标，因此无需按住 ⌘ 拖移。所以在没有图标时，Disbar 会让该条目保持“允许”；一旦统一日志显示 `MenuBarAgent` 正在创建图标，就立即将其标记为“不允许”，通常在图标绘制之前就已完成。如果图标已经显示，Disbar 会先将其短暂标记为“允许”，再改回“不允许”。退出 Disbar 后，该条目保持“不允许”。获得“系统与App保护覆盖”权限时，Disbar 会直接检查菜单栏（通过辅助功能 API）。没有该权限时，Disbar 会监视统一日志中 `MenuBarAgent` 的状态栏项目 scene 事件；修改后，如果图标的 scene 已被注销，则视为已隐藏。这是很有力的线索，但并非直接查看屏幕，因此窗口会显示“无法直接确认”。
- **只访问两处设置文件：** 两者都受 macOS 保护。在 Disbar 的“打开”面板中逐一选择后，Disbar 只能访问该文件或文件夹；控制中心的文件夹还需要 macOS 的“其他应用的数据”权限。macOS 会记住这两项授权，Disbar 也会为每一处保留一个 security-scoped bookmark。`AXVisualSupportAgent` 在这台 Mac 上的专属偏好设置无需任何权限。
- **其他功能照常工作：** 专注模式、其他应用的实时活动，以及点击时钟打开通知中心均正常工作。
- **SIP 保持启用：** Disbar 从不修改系统文件，也不要求停用系统完整性保护。

</details>

## 使用 Homebrew 安装

```bash
brew trust stuible/tap   # 较新版本的 Homebrew 会要求先信任第三方 tap，只需执行一次
brew install --cask stuible/tap/disbar
```

然后从“应用程序”中打开 Disbar，并按照上面的步骤完成设置。Disbar 会自行更新，因此无需执行 `brew upgrade`。如需移除，请使用 `brew uninstall --cask disbar`。

## 打开 Disbar 时不显示窗口

**“登录时打开”** 本身就会在后台启动 Disbar。如果你用其他方式启动 Disbar，例如脚本或其他启动工具，请每次都使用以下命令：

```bash
open -gn -a Disbar --args --background
```

如果 Disbar 已在运行，该命令不会影响它的窗口。如需查看窗口，正常打开 Disbar 即可。

如果你使用的是以前的命令，请在脚本中加上 `-gn`。`-g` 让 Disbar 留在后台，`-n` 确保 macOS 将 `--background` 传递给新进程。如果 Disbar 已在运行，新进程会自行退出。如果没有 `-n`，macOS 可能会丢弃该参数并打开窗口。

## 帮助翻译 Disbar

欢迎通过 Pull Request 添加你的语言，或改进 Disbar 已有的翻译。所有文本都在同一个文件中，而且不需要 Xcode。**[如何翻译 Disbar（英文）](../Localization/README.md)**

## 从源代码构建（面向开发者）

### 要求

- **macOS 27.3+**（Apple 芯片）
- **Xcode 27.3+**，并通过 `xcode-select` 选中。仅安装 Command Line Tools 无法编译 Disbar 的 SwiftUI 代码和翻译。
  - `build.sh` 首次运行时会将 [Sparkle](https://sparkle-project.org)（用于自动更新）下载到 `Vendor/`。
  - `build.sh` 会将 macOS 27 的 Icon Composer 图标（`Assets/AppIcon.icon`）和翻译（`Localization/Localizable.xcstrings`）编译到应用中。

### 在本地构建和运行

```bash
git clone https://github.com/stuible/disbar.git
cd disbar
chmod +x build.sh
./build.sh
```

将构建好的应用复制到 `/Applications` 并启动：

```bash
rm -rf /Applications/Disbar.app
ditto build/Disbar.app /Applications/Disbar.app
open /Applications/Disbar.app
```

### 代码签名与权限保留

`build.sh` 会按以下顺序在钥匙串中自动查找签名身份（也可以用 `SIGN_IDENTITY="Your Cert" ./build.sh` 指定）：

1. `Developer ID Application:` 使用 `--options runtime --timestamp` 签名（可直接用于公证）。
2. `Apple Development:` 在本地重新构建后仍保留 **“系统与App保护覆盖”** 权限。
3. Ad-hoc（`-`）：未安装证书时的后备方式（每次重新构建后，macOS 都会要求重新授权）。

macOS 会将 Disbar 的文件访问权限和“系统与App保护覆盖”权限与其签名身份和 bundle ID 绑定。如需从头测试设置流程，又不影响已安装版本的权限，请将构建好的应用复制到包含 `/build/` 的路径（从其他位置打开时，Disbar 会提示将自己移至“应用程序”），换用不同的 `CFBundleIdentifier`，并重新进行 ad-hoc 签名。Ad-hoc 签名的版本隐藏和显示菜单栏图标的速度比 `/Applications` 中正式签名的版本慢，因此请用正式签名的版本测试速度。

### 手动公证发布版本

如果你已有 `Developer ID Application` 证书，并配置了 `notarytool` 钥匙串描述文件：

```bash
./build.sh
ditto -c -k --sequesterRsrc --keepParent build/Disbar.app /tmp/Disbar-notary.zip
xcrun notarytool submit /tmp/Disbar-notary.zip --keychain-profile "YOUR_PROFILE" --wait
xcrun stapler staple build/Disbar.app
spctl --assess --type execute --verbose=4 build/Disbar.app
```

## 致谢

- **隐藏菜单栏图标：** `NSStatusItem VisibleCC Item-0` 设置由 [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/) 在[这个 r/MacOSBeta 帖子](https://www.reddit.com/r/MacOSBeta/comments/1yalagn/)中发现，更新后的命令[由 @itspdfu 分享](https://x.com/itspdfu/status/2127992406125498643)。控制中心 `trackedApplications` 允许列表的脚本来自 [r/MacOSBeta](https://www.reddit.com/r/MacOSBeta/) 的 macOS 27.3 RC 帖子。
- **无需“完全磁盘访问权限”的访问方式：** [@syscl](https://github.com/syscl) 的 [NoLive（`syscl/NoLive`）](https://github.com/syscl/NoLive)证明了逐个文件授权是可行的。[@Ein-Tim](https://github.com/Ein-Tim) 向我们介绍了这个项目，[@adinklotz](https://github.com/adinklotz) 则在 [#11](https://github.com/stuible/disbar/issues/11) 中建议缩小权限范围。
- **发现新的实时活动：** 使用统一日志的做法受到 [Dimble（`fif7y/dimble`）](https://github.com/fif7y/dimble)的启发。
- **自动更新：** [Sparkle](https://sparkle-project.org)。

## 许可证

[MIT](../LICENSE)
