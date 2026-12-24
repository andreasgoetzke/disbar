<p align="right"><a href="../README.md" title="English">EN</a> · <a href="README.zh-Hans.md" title="简体中文">简体</a> · 繁體 · <a href="README.ru.md" title="Русский">РУС</a></p>

<h1 align="center">
  <img src="../Assets/readme-header.svg" alt="Disbar" width="188" height="64">
</h1>

<p align="center">
  Disbar 可控制 macOS 27.3 以上版本中，App 使用<strong>「覆蓋系統與 App 防護」</strong>（System &amp; App Protection Override）時顯示的即時動態及替代選單列圖示。
</p>

<p align="center">
  <strong><a href="https://github.com/stuible/disbar/releases/latest">下載最新版</a></strong>
  &nbsp;·&nbsp; <a href="#使用-homebrew-安裝">使用 Homebrew 安裝</a>
  &nbsp;·&nbsp; Apple Silicon · macOS 27.3+
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../Assets/screenshots/main-dark.zh-Hant.png">
    <img src="../Assets/screenshots/main-light.zh-Hant.png" alt="Disbar 視窗：Disbar 已啟用，「覆蓋系統與 App 防護」指示器設為「無」，即時動態與選單列圖示皆已隱藏。" width="500">
  </picture>
</p>

繁體中文翻譯由 [and14122001](https://github.com/and14122001) 貢獻。

## 功能

- **「覆蓋系統與 App 防護」指示器：** 可設為「無」、「選單列圖示」或「即時動態」（在支援的 MacBook Pro 上會顯示於動態島）。
- **顯示對象：** 可選擇套用於所有 App，或只套用於未受信任的 App。
- **受信任的 App：** 將常用 App 設為信任，避免顯示指示器，也可以選擇自動信任新的 App。
- **自動信任新 App：** 決定 Disbar 尚未偵測過的 App 是否自動列為信任。
- **持續隱藏：** 重新開機、喚醒或解鎖後，若 macOS 再次顯示替代選單列圖示，Disbar 通常會在你看到之前就將它移除。未授予「覆蓋系統與 App 防護」權限時也能運作（[#25](https://github.com/stuible/disbar/issues/25)）。

## 系統需求與權限

- macOS 27.3 或更新版本、Apple Silicon Mac。
- 設定時需允許 Disbar 存取兩個指定的 macOS 設定檔／資料夾。
- 不需要「完全取用磁碟」（Full Disk Access）。
- 可選擇授予 Disbar 自身「覆蓋系統與 App 防護」權限，以便直接檢查選單列並確認圖示狀態。未授予時，Disbar 仍可透過系統日誌處理圖示，但無法直接確認螢幕上的狀態。
- **這是高權限授權，不是一般檔案存取權限。** Apple 說明此權限可能讓 App 控制 Mac 與其他 App，並存取受保護資料。只有在確認 App 來源可信、理解授權影響後，才應授予。Disbar 將它用於直接檢查選單列狀態；不需要另外授予「完全取用磁碟」。

## 下載與安裝

1. 從[最新版 Releases](https://github.com/stuible/disbar/releases/latest)下載 Disbar DMG。
2. 開啟 DMG，將 **Disbar** 拖曳到 **「應用程式」** 資料夾。
3. 從「應用程式」開啟 Disbar，依序完成設定：
   - 在歡迎畫面按 **「繼續」**。
   - **允許存取：** 對每個設定項目按 **「允許⋯」**，再於開啟的視窗中按 **「允許」**。Disbar 會自動選取正確的檔案或資料夾。若系統詢問是否允許存取其他 App 的資料，請按 **「允許」**。
   - **覆蓋系統與 App 防護（建議）：** 按 **「開啟系統設定⋯」**，在系統設定中使用 **「＋」** 加入 Disbar，逐一點選各項目旁的 **「好」**，再點選 **「允許覆蓋系統與 App 防護」**。此步驟讓 Disbar 能直接檢查選單列圖示是否隱藏，並在圖示再次出現時立即移除。
   - **選擇顯示方式：** 在「覆蓋系統與 App 防護」指示器中選擇 **「無」**、**「選單列圖示」** 或 **「即時動態」**。選擇「選單列圖示」或「即時動態」後，再於「顯示對象」選擇 **「所有 App」** 或 **「未受信任的 App」**。

## 使用方式

| 介面項目 | 說明 |
|---|---|
| 「覆蓋系統與 App 防護」指示器 | 設定 macOS 在 App 使用覆蓋系統與 App 防護時顯示什麼。 |
| 無 | 隱藏即時動態及替代選單列圖示。 |
| 選單列圖示 | 隱藏即時動態，只顯示 macOS 的選單列圖示。 |
| 即時動態 | 保留 macOS 原生即時動態。 |
| 顯示對象 | 選擇套用於所有 App，或只套用於未受信任的 App。 |
| 受信任的 App | 列出使用過覆蓋系統與 App 防護的 App；受信任的 App 不會顯示指示器。 |
| 自動信任新 App | 決定 Disbar 尚未偵測過的 App 是否自動列為信任。 |

在「受信任的 App」清單中開啟某個 App 的信任開關，即可將它設為受信任。若選擇「未受信任的 App」，Disbar 只會對未列為信任的 App 顯示所選指示器。清單會將最近使用過「覆蓋系統與 App 防護」的 App 排在最前面。可用 **＋** 加入 App。選擇「即時動態」時，還可用 **−** 將選取的 App 從清單移除。

## 為什麼需要 Disbar？

在 macOS 27.3 以上版本中，獲得「覆蓋系統與 App 防護」權限（舊版 macOS 稱為「輔助使用」）的 App 會觸發持續顯示的即時動態，在支援的 MacBook Pro 上則會顯示於動態島。有些人覺得這個介面元素不美觀，甚至令人反感。即使在「系統設定」中關閉個別 App 的即時動態，macOS 仍會改為顯示由 `AXVisualSupportAgent` 擁有的常駐選單列圖示，而且無法透過一般的 macOS 設定隱藏。

> [!NOTE]
> Apple，拜託把這個 App「[Sherlock](https://en.wikipedia.org/wiki/Sherlock_(software)#Sherlocked_as_a_term)」掉吧！（也就是由系統直接內建這項功能。）

## 安全性與運作原理

Disbar 會替你變更兩項 macOS 設定：一項隱藏即時動態，另一項從選單列移除替代圖示。Disbar 會在背景執行，若 macOS 重新開啟指示器，例如重新開機後或其他 App 開始使用「覆蓋系統與 App 防護」時，便會再次變更設定。

Disbar 只修改 macOS 用來控制即時動態及替代選單列圖示的設定，不修改系統檔案、不要求關閉系統完整性保護（SIP），也不會安裝 Disbar 以外的常駐程式。它會先保存原始設定，解除安裝時可還原。

- 控制中心選單列設定：`~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences`
- 即時動態設定：`~/Library/Preferences/com.apple.universalaccess.plist`

專注模式、時鐘、通知中心及其他 App 的即時動態不在修改範圍內。部分底層行為依賴 macOS 未公開 API 與偏好設定鍵，未來系統更新可能影響相容性。「系統設定」仍會顯示哪些 App 擁有「覆蓋系統與 App 防護」權限，你可以隨時查看。

<details>
<summary><strong>技術細節</strong></summary>

- **隱藏即時動態：** 對 macOS 列為使用「覆蓋系統與 App 防護」的 App，呼叫 `/usr/lib/libAccessibility.dylib` 中的 `_AXAPIUsageSetLiveActivityHiddenForClient`，範圍可為所有 App 或只限受信任的 App。若選擇對「所有 App」顯示「即時動態」，Disbar 只會還原自己所做的變更。只要有任何項目處於隱藏狀態，Disbar 就會監看 macOS 的「覆蓋系統與 App 防護」使用清單、新的 event tap，以及公開的統一日誌（`MenuBarAgent` 的即時動態事件），在一兩秒內偵測到新的 App，並每 15 秒檢查一次作為備援。
- **只為未受信任的 App 顯示選單列圖示：** 所有 App 的即時動態都維持隱藏，只有在「受信任的 App」清單以外的 App 正在使用「覆蓋系統與 App 防護」時，Disbar 才會再次顯示選單列圖示。
- **隱藏替代選單列圖示：** 使用 `CFPreferences`，在使用者層級與此 Mac 專屬的偏好設定中關閉 `AXVisualSupportAgent` 的狀態項目。在控制中心的 `trackedApplications` 清單中，Disbar 只變更現有項目的 `isAllowed`，並保留其他設定。`MenuBarAgent` 在喚醒、解鎖及登入後建立新圖示時會忽略該設定，只會回應圖示建立之後由「允許」變為「不允許」的變更，並將其視為使用者移除了圖示，因此不需要按住 ⌘ 拖移。所以在沒有圖示時，Disbar 會讓該項目維持「允許」；一旦統一日誌顯示 `MenuBarAgent` 正在建立圖示，便立即改為「不允許」，通常在圖示繪製之前就已完成。若圖示已經顯示，Disbar 會先短暫設為「允許」，再改回「不允許」。結束 Disbar 後，該項目會維持「不允許」。獲得「覆蓋系統與 App 防護」權限時，Disbar 會直接檢查選單列（輔助使用 API）。未獲得權限時，Disbar 會監看統一日誌中 `MenuBarAgent` 的狀態項目 scene 事件，並將變更後圖示的 scene 取消註冊視為已移除的確認。這是很有力的線索，但並非直接查看螢幕，因此視窗會顯示「無法確認」。
- **只存取兩個設定檔案：** 兩者都受 macOS 保護。在 Disbar 的檔案選擇視窗中逐一選取後，Disbar 只能存取該檔案或資料夾；控制中心的資料夾還需要 macOS 的「其他 App 的資料」權限。macOS 會記住這兩項授權，Disbar 也會為每一項保留 security-scoped bookmark。`AXVisualSupportAgent` 的此 Mac 專屬偏好設定不需要任何權限。
- **其他功能照常運作：** 專注模式、其他 App 的即時動態，以及「時鐘」與通知中心都能正常運作。
- **SIP 維持啟用：** Disbar 不會修改系統檔案，也不需要停用系統完整性保護。

</details>

## 疑難排解

**先查看狀態訊息**

- Disbar 視窗頂端會顯示 Disbar 已確認的狀態，或需要處理的問題。如果能直接在這裡處理，訊息下方會顯示按鈕。

**權限遺失或遭撤銷**

- 從 macOS 選單列的 **Disbar** 選單選擇 **「權限⋯」**。
- 重新執行權限設定，對每個項目按 **「允許⋯」**。

**重新開機後圖示又出現**

- 確認 Disbar 已完成設定，且「登入項目」允許 Disbar 在登入時開啟。
- 建議授予 Disbar 自身「覆蓋系統與 App 防護」權限，讓它能直接檢查選單列。
- 未授予時，Disbar 會透過系統日誌在登入、喚醒及 MenuBarAgent 重新啟動後處理圖示，但無法直接檢查螢幕。

**狀態顯示「無法確認」**

- 代表 Disbar 無法直接檢查選單列；不一定代表隱藏失敗。授予 Disbar 自身「覆蓋系統與 App 防護」權限，即可啟用直接檢查。即使已授權，macOS 有時仍無法回報圖示是否可見。此時 Disbar 會顯示問號；如果日誌顯示圖示剛出現，Disbar 會再次嘗試隱藏圖示。

**指示器顯示不符合預期**

- 檢查「覆蓋系統與 App 防護」指示器的模式。
- 檢查「顯示對象」的選擇。
- 若使用「未受信任的 App」，檢查「受信任的 App」清單及「自動信任新 App」設定。

## 解除安裝

開啟 Disbar，從 macOS 選單列的 **Disbar** 選單選擇 **「解除安裝 Disbar⋯」**。Disbar 會還原先前保存的選單列與即時動態設定、從「登入項目」移除自己，並將 App 移至垃圾桶。完成後，可到「系統設定」的「隱私權與安全性」撤銷授予 Disbar 的權限。

> **重要：** 請使用 Disbar 內建的解除安裝功能，不要只將 App 拖到垃圾桶。內建解除安裝程序會先還原 Disbar 保存的 macOS 原始設定。

## 使用 Homebrew 安裝

```bash
brew trust stuible/tap   # 較新版的 Homebrew 會要求先信任第三方 tap，只需執行一次
brew install --cask stuible/tap/disbar
```

接著從「應用程式」開啟 Disbar，並依照上方步驟完成設定。Disbar 內建自動更新，因此不需要執行 `brew upgrade`。解除安裝：

```bash
brew uninstall --cask disbar
```

## 開啟 Disbar 時不顯示視窗

**「登入時開啟」** 已會在背景啟動 Disbar。若使用其他方式啟動 Disbar，例如指令碼或其他啟動工具，請每次都使用以下指令：

```bash
open -gn -a Disbar --args --background
```

若要顯示視窗，照常再次開啟 Disbar 即可。

若 Disbar 已在執行，此指令會維持視窗目前的狀態。若您使用舊版指令，請加上 `-gn`，以免 macOS 忽略 `--background` 並開啟視窗。

## 協助翻譯 Disbar

歡迎透過 Pull Request 新增語言，或改進 Disbar 現有的翻譯。所有文字都在同一個檔案中，不需要 Xcode。**[如何翻譯 Disbar（英文）](../Localization/README.md)**

## 從原始碼建置

需求：macOS 27.3+、Apple Silicon，以及使用 `xcode-select` 選取的 Xcode 27.3+。只安裝 Command Line Tools 無法編譯 Disbar 的 SwiftUI 程式碼與翻譯。

```bash
git clone https://github.com/stuible/disbar.git
cd disbar
chmod +x build.sh
./build.sh
```

首次執行 `build.sh` 會下載 [Sparkle](https://sparkle-project.org)（用於自動更新）至 `Vendor/`。`build.sh` 也會將 macOS 27 的 Icon Composer 圖示（`Assets/AppIcon.icon`）與翻譯（`Localization/Localizable.xcstrings`）編譯至 App 中。建置完成後，可先從建置目錄測試：

```bash
open build/Disbar.app
```

若要安裝至「應用程式」，請先確認測試正常，再複製 App：

```bash
rm -rf /Applications/Disbar.app
ditto build/Disbar.app /Applications/Disbar.app
open /Applications/Disbar.app
```

建置腳本依序尋找 Developer ID Application、Apple Development，最後才使用 Ad-hoc 簽章。Ad-hoc 重新建置後，macOS 可能要求重新授權。可用以下方式指定簽章：

```bash
SIGN_IDENTITY="Your Cert" ./build.sh
```

macOS 會將 Disbar 的檔案存取權限與「覆蓋系統與 App 防護」權限綁定至其簽署身分與 bundle ID。若要從頭測試設定流程，又不影響已安裝版本的權限，請將建置完成的 App 複製到包含 `/build/` 的路徑（從其他位置開啟時，Disbar 會提議將自己移至「應用程式」），改用不同的 `CFBundleIdentifier`，再重新進行 Ad-hoc 簽章。Ad-hoc 版本隱藏及顯示選單列圖示的速度，會比 `/Applications` 中正式簽署的版本慢，因此請使用正式簽署的版本測試速度。

### 手動公證發行版本

若已有 `Developer ID Application` 憑證，並已設定 `notarytool` 鑰匙圈描述檔：

```bash
./build.sh
ditto -c -k --sequesterRsrc --keepParent build/Disbar.app /tmp/Disbar-notary.zip
xcrun notarytool submit /tmp/Disbar-notary.zip --keychain-profile "YOUR_PROFILE" --wait
xcrun stapler staple build/Disbar.app
spctl --assess --type execute --verbose=4 build/Disbar.app
```

## 致謝

- **隱藏選單列圖示：** `NSStatusItem VisibleCC Item-0` 設定由 [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/) 在[這則 r/MacOSBeta 討論串](https://www.reddit.com/r/MacOSBeta/comments/1yalagn/)中發現，更新後的指令[由 @itspdfu 分享](https://x.com/itspdfu/status/2127992406125498643)。控制中心的 `trackedApplications` 允許清單指令碼來自 [r/MacOSBeta](https://www.reddit.com/r/MacOSBeta/) 的 macOS 27.3 RC 討論串。
- **不需要「完全取用磁碟」的存取方式：** [@syscl](https://github.com/syscl) 的 [NoLive（`syscl/NoLive`）](https://github.com/syscl/NoLive)證明了逐一授權檔案可行。[@Ein-Tim](https://github.com/Ein-Tim) 向我們介紹了這個專案，[@adinklotz](https://github.com/adinklotz) 則在 [#11](https://github.com/stuible/disbar/issues/11) 中建議縮小權限範圍。
- **偵測新的即時動態：** 使用統一日誌的做法受到 [Dimble（`fif7y/dimble`）](https://github.com/fif7y/dimble)啟發。
- **自動更新：** [Sparkle](https://sparkle-project.org)。

## 授權

本專案採用 MIT License，詳見 [README](../README.md#license)。
