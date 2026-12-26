# 歌詞翻譯（Spotify 同步歌詞＋繁中翻譯）免費試作版

顯示同步歌詞，英文／日文／韓文等外文歌詞下方多一行繁體中文翻譯；支援 iPhone 主畫面小工具、即時動態（Live Activity），以及 iOS 26 以上 CarPlay 的小工具／即時動態。

**預設是免費的「手動同步模式」：不需要 Spotify Premium，也不需要建立 Spotify Developer App。** 你搜尋歌曲、選好同步歌詞，在 Spotify 播放的同時按「開始同步」，App 就用本機時鐘跟著換句。0.2.0 新增「自動聽歌辨識」：按一個按鈕聽歌辨識，自動搜尋、自動選同步版並跳到目前進度開始同步；免費簽署若無法用 App 內辨識，可用 iOS 捷徑備援（見步驟 6.5）。自動讀取 Spotify 播放狀態是進階選配（見文末），因為 Spotify 目前要求 Development Mode 的 Developer App 擁有者必須有 Premium。

- 目標裝置：iPhone（iOS 27 已驗證為目標環境；專案 deployment target 設 **iOS 26.0**，因為 CarPlay 小工具與 CarPlay 即時動態是 iOS 26 才加入的功能，iOS 27 可直接執行，iOS 26 也能用）
- 你不需要 Mac，也不需要電腦來編譯：GitHub Actions 的 macOS runner 會借你一台雲端 Mac 編譯
- **但「安裝到 iPhone」是整個流程最麻煩的一步**，請先讀下面「先講結論」

> ⚠️ 安全原則：不要把 Apple ID 密碼、Spotify 密碼、Client Secret 或任何 token 貼給助理、任何網站或任何人。登入只在你自己的 iPhone 上、官方或你信任的 App 裡完成。本專案不含任何真實憑證。手動模式完全不用填 Client ID；只有進階自動模式才需要，而且 Client ID 由你自己填。

---

## 先講結論：只有 iPhone、沒有電腦，裝得起來嗎？

編譯沒問題（雲端 Mac），下載 IPA 也沒問題（iPhone Safari＋檔案 App）。卡點是**免費簽署安裝（sideload）**：

| 路徑 | 需要電腦？ | 費用 | 可靠度 |
|---|---|---|---|
| **A. iOS 27 on-device 安裝 SideStore（SideInstaller）** | 不用 | 免費 | 中：第三方工具，步驟會變，需自己判斷來源真偽 |
| B. 借一台電腦一次，用官方 SideStore 安裝 | 第一次要，之後不用 | 免費 | 高：官方路徑，之後 iPhone 自己續簽 |
| C. Apple Developer Program＋TestFlight（雲端編譯上傳） | 不用 | US$99／年 | 最高：官方管道，每個版本可用 90 天 |
| D. 直接用 App Store 現成的歌詞小工具 App | 不用 | 免費～付費 | 最高，但功能／介面照別人的 |

### 路徑 A 說明（iOS 27、iPhone-only）

SideStore 官方的安裝方式原本需要電腦先做一次配對（pairing）。iOS 27 讓 iPhone 可以和自己配對，因此出現了能在手機上直接安裝 SideStore 的第三方工具 SideInstaller（開源，作者 FrizzleM）。大致流程是：從 App Store 安裝 a-Shell mini 與 WireGuard、開啟開發者模式、依官方頁面步驟執行安裝、登入你自己的 Apple ID 安裝 SideStore，之後就能在手機上安裝／續簽 IPA。

**安全警告（很重要）：**

- 只從 SideInstaller 自己的官方來源取得：`https://sideinstaller.net/` 或 GitHub 上的 `FrizzleM/SideInstaller`。**`sideinstaller.com` 是假網站，不要用。**也不要從 Telegram、Discord、不明 AltStore 來源或「一鍵安裝」網站下載同名工具——這類工具會要求你輸入 Apple ID，惡意版本可以直接偷走帳號密碼。
- 步驟中包含在 a-Shell 執行指令、開啟開發者模式、輸入 Apple ID 密碼。這些都是高權限操作；如果你看不懂自己在執行什麼，建議改走路徑 B 或 C。
- 免費 Apple ID 簽署的限制仍然存在：App **7 天**要續簽一次（SideStore 可在手機上續簽，需要 Wi-Fi 與其 VPN 機制）、同時最多 **3 個** sideload App（SideStore 本身佔 1 個，本 App 佔 1 個）、每週最多 10 個 App ID（主 App＋小工具擴充各算 1 個）。
- 工具與 iOS 版本相依性高，Apple 改版後可能失效；安裝前請以官方頁面當下步驟為準，本 README 不複製貼上指令，避免過期指令造成問題。

### 路徑 B 說明（借電腦一次）

跟朋友借 Windows／Mac／Linux 電腦約 15 分鐘，照 SideStore 官方文件（`https://docs.sidestore.io`）用 iloader 以 USB 安裝 SideStore 並完成配對。之後安裝本 App、每 7 天續簽都在 iPhone 上完成，不再需要電腦。這是免費路徑裡最穩的一種。

### 路徑 C／D

不想碰 sideload 的話：付 US$99／年加入 Apple Developer Program 後，可用雲端 CI（GitHub Actions／Codemagic）編譯並上傳 TestFlight，全程 iPhone 操作、無 7 天限制；或直接用 App Store 現成的 CarPlay 歌詞小工具 App（先確認支援 Spotify 與翻譯需求）。

---

## 功能與架構

- **自動聽歌辨識（0.2.0 新增）**：手動模式上方「聽歌辨識並自動同步」按鈕用 ShazamKit（`SHManagedSession`）聽正在播放的音樂，取得歌名、歌手與辨識進度（`predictedCurrentMatchOffset`）後，自動搜尋 LRCLIB、自動選最佳同步版本、跳到辨識進度（加搜尋耗時校正）開始同步，寫入小工具／即時動態／CarPlay。**重要限制**：Shazam 目錄辨識需要付費 Apple Developer Program 為 App ID 啟用 ShazamKit App Service（沒有可自行加入的 entitlement 鍵）；免費 SideInstaller／SideStore 簽署很可能辨識失敗，App 會顯示說明並引導改用下方捷徑備援，不會閃退。
- **捷徑備援（免費）**：App 支援 `lyricstranslator://recognize?title=...&artist=...&offset=秒數` 深連結（offset 選用）。iOS 捷徑用系統「辨識音樂」動作取得歌名／歌手，URL 編碼後開啟此連結，App 自動搜尋、選版並開始同步。捷徑辨識不提供歌曲進度，同步從開頭（或 offset）開始。
- **手動同步模式（預設、免費）**：輸入歌名＋歌手（專輯／長度選用）或貼上 Spotify 歌曲連結，App 用 LRCLIB 搜尋候選歌詞，你選正確版本後按「開始同步」，本機時鐘（`ManualSyncClock`）推進歌詞；可暫停／繼續、倒退／快進 5 秒、±0.5 秒微調 offset、點任一句跳到該句。開始同步後同樣寫入小工具 timeline 與即時動態／CarPlay。
- **Spotify 連結解析**：只用 Spotify 公開 oEmbed（`GET https://open.spotify.com/oembed?url=...`，不需登入／token／Developer App）取得歌名與封面。注意 oEmbed **不回傳歌手**，所以歌手要從 LRCLIB 候選確認或自己補上；解析失敗就退回手動輸入。不使用任何未公開 API。
- **Spotify 自動模式（進階選配）**：Authorization Code + PKCE 登入（不需要 Client Secret），每 3 秒輪詢 `GET /v1/me/player/currently-playing`。需要 Developer App 且擁有者有 Premium，或被加入 allowlist。
- **歌詞**：LRCLIB 社群資料庫（`/api/get` 精確查詢，失敗再 `/api/search`），LRC 解析支援多時間戳與 offset。Spotify 官方 Web API **沒有歌詞接口**；本專案不使用任何未公開的 Spotify 歌詞 API。
- **翻譯**：Apple Translation 裝置端翻譯，目標固定繁體中文（zh-Hant）。逐句偵測語言（假名→日文、諺文→韓文、漢字→中文跳過不翻、拉丁字母→語言辨識），同語言分批翻譯並快取，整首歌只翻一次。第一次用某語言時系統可能詢問下載語言包。
- **小工具**：`systemSmall`（CarPlay 相容）＋ `systemMedium`（主畫面）。透過 App Group 共享完整時間軸 snapshot，小工具預先排好每一句的 timeline entry，App 被系統暫停時也能自己換句。
- **即時動態**：鎖定畫面、動態島、CarPlay Dashboard（small family）。App 在前景或開啟「背景保持更新」時換句最準。
- **背景保持更新（選用，預設關）**：靜音音訊 session 讓 App 在背景繼續輪詢，改善即時動態；會增加耗電，且若要上架 App Store 必須移除或改用正當背景用途。

### 版權與上架限制

歌詞是受版權保護的內容。LRCLIB 是社群貢獻資料庫，適合**個人試作**；要公開發行／上架 App Store，需要向歌詞權利方或授權供應商（例如 Musixmatch 等）取得授權。翻譯結果同樣是衍生內容，公開使用前請自行確認權利。

---

## 步驟 1：先確認你走免費路徑（不用做任何 Spotify 設定）

手動同步模式不需要 Spotify Premium、不需要 Developer App、不需要 Client ID，也不用登入 Spotify（播放音樂照常在 Spotify App 裡用免費帳號即可）。直接跳到步驟 2 改 Bundle ID、步驟 3 上傳 GitHub 編譯、步驟 5 安裝，裝好就能用步驟 6 的手動流程。

只有想用「自動模式」的人才需要看文末「進階選配：Spotify 自動模式」。

## 步驟 2：改成你自己的 Bundle ID 與 App Group

本專案已預先換成一組較獨特的 Bundle ID／App Group（`com.yuyuan.lyricstranslator.x7k2p9`），一般情況不用再改。只有簽署時提示已被占用，才把專案裡的 `com.yuyuan.lyricstranslator.x7k2p9` 全部換成另一組你自己的反向網域，出現位置：

- `project.yml`（bundleIdPrefix、三個 target 的 PRODUCT_BUNDLE_IDENTIFIER、APP_GROUP_ID、entitlements）
- `App/LyricsTranslator.entitlements`、`Widgets/LyricsTranslatorWidgets.entitlements`
- `App/Info.plist` 的 CFBundleURLName（可改可不改）

App Group 格式：`group.` 開頭，例如 `group.com.你的名字.lyricstranslator.shared`，主 App 與小工具必須完全相同。AltStore／SideStore 重簽時可能改寫 App Group 並記錄在 `ALTAppGroups`，本 App 執行時會自動嘗試被授權的 group；安裝時若工具問要不要保留 app extensions，**要保留**，不然小工具與即時動態會消失。

## 步驟 3：把專案上傳 GitHub（iPhone 操作）

1. iPhone Safari 開 `https://github.com`，登入你自己的帳號，建立新 repository（公開 repo 的 Actions macOS 分鐘數免費；私有 repo 有免費額度，超過會計費）。
2. 上傳專案檔案，**保持資料夾結構**（`.github/workflows/ios.yml`、`project.yml`、`App/`、`Shared/`、`Widgets/`、`Tests/`）。iPhone 上可用 GitHub 網頁的 Upload files，或用 Working Copy 之類的 Git App 匯入專案 zip 後 push。
3. 不要把任何密碼、token、Client Secret 放進 repo。手動模式不需要任何 Client ID。

## 步驟 4：跑 GitHub Actions 雲端編譯

1. 在 repo 的 **Actions** 分頁，選 **Build iOS (unsigned IPA)**，按 **Run workflow**（push 到 main 也會自動跑）。
2. 等 macOS runner 完成：安裝 XcodeGen → 產生 Xcode 專案 → 未簽署編譯 → 打包 `LyricsTranslator-unsigned.ipa`。
3. 完成後在該次執行頁下載 artifact **LyricsTranslator-unsigned-ipa**，用「檔案」App 解壓，得到 `.ipa`。

這個 IPA **未簽署**，不能直接點開安裝，必須經 sideload 工具用你自己的免費 Apple ID 重簽。

## 步驟 5：安裝到 iPhone

先完成 SideStore 安裝（路徑 A 或 B，見上方「先講結論」），然後：

1. iPhone 連 Wi-Fi，開啟 SideStore 需要的 VPN（依其官方說明）。
2. SideStore → My Apps → ＋ → 選剛下載的 `LyricsTranslator-unsigned.ipa`。
3. 若工具詢問保留 app extensions，選保留。
4. 安裝後到「設定 → 一般 → VPN 與裝置管理」信任你的 Apple ID 開發者憑證；若系統要求，開啟「設定 → 隱私權與安全性 → 開發者模式」並重新開機。
5. 每 7 天在 SideStore 裡續簽（Refresh）一次，過期 App 會打不開但資料還在，續簽後恢復。

若你有電腦可用（路徑 B 的借用電腦，或日後買了電腦），AltStore／Sideloadly 也能安裝同一份 IPA，限制相同（7 天、3 個 App）。

## 步驟 6：第一次使用（手動同步，免費預設）

1. 開 App，確認上方選的是「手動同步（免費）」。不需要登入任何帳號。
2. 輸入**歌名＋歌手**（專輯、長度選用，填了比較準），按「搜尋歌詞」。或貼上 Spotify 歌曲連結按「解析連結」：App 會用公開 oEmbed 填入歌名與封面（oEmbed 沒有歌手資訊），再從候選清單選正確歌手／版本，優先選有「同步」標示的。
3. 選好後先不要按開始。切到 Spotify 播放這首歌，在歌曲真正開始的同時切回本 App 按「開始同步」。歌詞會跟著換句，原文下方一行繁體中文翻譯；第一次翻譯某語言時系統可能詢問下載語言包，請允許並保持 App 在前景。
4. 對不準時：差一點點用「歌詞太晚 +0.5／歌詞太早 -0.5」微調；差很多就點「全部歌詞」裡目前唱到的那一句，直接跳過去；也可以倒退／快進 5 秒。
5. 中文歌只顯示原文（標示「中文歌詞，不需翻譯」），這是預期行為。

### 手動模式的限制（先講清楚）

- **換歌要重來**：App 不知道 Spotify 換歌了。每首新歌都要重新搜尋／選歌詞，並在播放時按「開始同步」。
- **廣告、暫停、跳歌會偏移**：免費 Spotify 的廣告、你按暫停或拖進度，都會讓本機時鐘和實際播放對不上。暫停 Spotify 時記得也按「暫停同步」，回來再繼續；廣告結束後用微調或點歌詞句修正。
- 同步精度取決於你按「開始同步」的時機，通常差 0.5～1 秒，用微調即可修正。
- 歌詞來自 LRCLIB 社群資料庫，冷門歌、現場版可能沒有同步歌詞或版本對不上。


## 步驟 6.5：自動聽歌辨識（0.2.0，換歌不用搜尋）

### 方法一：App 內辨識（先試這個）

1. Spotify 播放音樂（音量調大、手機靠近喇叭；在車上請停好再操作）。
2. 開「歌詞翻譯」，確認上方是「手動同步（免費）」，按 **聽歌辨識並自動同步**。
3. 第一次會問麥克風權限，選允許。聆聽約幾秒後，App 會自動搜尋歌詞、選好同步版，並跳到辨識到的進度開始同步；小工具、即時動態、CarPlay 會跟著顯示。
4. 換歌時再按一次辨識即可。對不準用「歌詞太早／太晚」微調，或點目前唱到的那一句。

**若顯示「App 內辨識無法使用」**：這是預期內的免費簽署限制——Shazam 目錄辨識需要付費 Apple Developer Program（US$99／年）為 App ID 啟用 ShazamKit App Service，免費簽署沒有這個權限。請改用方法二，一樣自動。

### 方法二：iOS 捷徑備援（免費，設定一次）

全部在 iPhone 上操作，不需要電腦：

1. 打開「捷徑」App，點右上角 **＋** 新增捷徑，命名「歌詞辨識」。
2. 點「加入動作」，搜尋 **辨識音樂** 並加入。
3. 加入「URL 編碼」動作：點它輸入欄，改選「辨識音樂」的 **標題**。
4. 再加入一個「URL 編碼」動作：輸入改選「辨識音樂」的 **藝人**。
5. 加入「文字」動作，內容填（括號處用鍵盤上方變數列插入對應的 URL 編碼結果）：
   `lyricstranslator://recognize?title=（第一個 URL 編碼結果）&artist=（第二個 URL 編碼結果）`
6. 加入「開啟 URL」動作，輸入選上一步的「文字」。點完成。
7. （選用）長按這個捷徑 → 分享 → 加入主畫面，之後一按就執行；也可以加到控制中心。

使用：音樂播放中執行「歌詞辨識」捷徑 → 系統辨識歌曲 → 自動打開「歌詞翻譯」、找同步歌詞、選好版本並開始同步。捷徑辨識不提供歌曲進度，所以同步從開頭開始；如果歌已經唱到一半，點 App 裡目前唱到的那一句歌詞跳過去即可（或用倒退／快進、微調）。

## 更新到新版（已安裝舊版的人）

1. 在 Working Copy 裡更新有變動的檔案（或重新匯入新版 zip 覆蓋），commit 後 push 到 GitHub `main`。
2. 等 GitHub Actions **Build iOS (unsigned IPA)** 跑完綠色勾勾，下載 artifact **LyricsTranslator-unsigned-ipa**，在「檔案」App 解壓得到新的 `.ipa`。
3. 連上 Wi-Fi、開啟 Loopback（WireGuard），用 SideInstaller → 安裝 → 自定義 .ipa → 導入新的 IPA **覆蓋安裝**；問保留 app extensions 選保留。
4. **不要刪除舊 App**（刪掉資料就沒了；覆蓋安裝會保留資料與設定）。免費簽署仍是 7 天續簽一次。

## 步驟 7：加入小工具與 CarPlay

- **主畫面小工具**：長按主畫面 → ＋ → 搜尋「歌詞翻譯」→ 選小或中尺寸加入。
- **CarPlay 小工具**（iOS 26+）：iPhone「設定 → 一般 → CarPlay → 你的車 → Widgets／小工具」→ 加入「同步歌詞＋翻譯」。在車上滑到小工具頁即可看到目前原文＋繁中翻譯。
- **即時動態**：App 設定裡開啟「即時動態」，並確認「設定 → 歌詞翻譯 → 即時動態」已允許。播放歌曲後，鎖定畫面／動態島／CarPlay Dashboard 會出現目前歌詞。
- 開車時請勿盯著歌詞看；顯示是給乘客或停車時用的。

---

## 常見錯誤

| 症狀 | 可能原因與處理 |
|---|---|
| App 內辨識顯示「無法使用」 | 免費簽署沒有 ShazamKit 目錄權限（需付費 Developer Program 啟用 App Service）。改用步驟 6.5 方法二捷徑備援 |
| 辨識不到／聽不清楚 | 音量調大、手機靠近喇叭、避開人聲干擾再試；現場版／翻唱可能辨識不到 |
| 麥克風權限被拒絕 | 設定 → 歌詞翻譯 → 麥克風，開啟後再試 |
| 捷徑同步從開頭跑 | 正常：捷徑辨識不提供進度。點目前唱到的那一句歌詞跳過去 |
| 手動模式歌詞快／慢半拍 | 按「歌詞太晚 +0.5／歌詞太早 -0.5」微調；差很多就點目前唱到的那一句 |
| 廣告後歌詞對不上 | 免費 Spotify 廣告期間本機時鐘還在走：廣告時按「暫停同步」，或廣告後點歌詞句修正 |
| 貼連結解析不出歌手 | 正常：公開 oEmbed 只給歌名與封面。從候選清單選正確歌手，或自己補上歌手再搜 |
| 連結解析失敗 | 只支援歌曲連結（track）；專輯／播放清單連結不行。改手動輸入歌名＋歌手 |
| 找不到歌詞 | LRCLIB 沒有這首歌（冷門、現場版）；改歌名寫法、補歌手／專輯／長度再搜，或換一首 |
| （自動模式）登入後跳不回 App | Redirect URI 不一致：Dashboard 與 App 內必須都是 `lyricstranslator://callback` |
| （自動模式）登入成功但一直 403 | Development Mode 擁有者沒有 Premium，或你的帳號不在 User Management 清單。沒有 Premium 請用手動模式 |
| （自動模式）顯示「尚未登入／登入過期」 | refresh token 過期或被撤銷，重新登入即可 |
| 只有純文字歌詞 | LRCLIB 該筆沒有同步時間軸，App 會顯示全文但無法換句 |
| 翻譯一直「翻譯中／逾時」 | 語言包未下載：保持 App 在前景，按「重新翻譯這首」，允許系統下載 |
| 翻譯語言判斷錯 | 設定頁把「原文語言」改成英文／日文／韓文強制指定，再重新翻譯 |
| 小工具不更新 | 確認安裝時保留了 extension；開一次 App 播放歌曲讓它寫入 snapshot；檢查 App Group 是否一致 |
| CarPlay 看不到小工具 | 需要 iOS 26+；在 CarPlay 設定裡手動加入小工具；部分車機需滑到小工具頁 |
| 即時動態停在上一句 | App 被系統暫停：開啟設定「背景保持更新」，或改看 CarPlay 小工具（時間軸預排，不受影響） |
| App 7 天後打不開 | 免費簽署過期：到 SideStore 續簽，不要刪除 App（刪除會清資料） |
| 安裝時說 App 數量上限 | 免費帳號同時 3 個 sideload App（含 SideStore 本身），移除不用的再裝 |
| Actions 編譯失敗 | 下載失敗時上傳的 build-log artifact 看錯誤；常見是改 Bundle ID 時漏改某處 |

## 進階選配：Spotify 自動模式（需要 Premium 的 Developer App）

自動模式會自己讀取 Spotify 正在播放的歌曲，換歌不用手動搜尋。但 Spotify 目前要求 Development Mode 的 Developer App **擁有者必須有 Spotify Premium**，每個 Client ID 最多 5 位授權使用者，refresh token 約 6 個月過期。**你自己沒有 Premium、也沒有人把你加入 allowlist 的話，這條路走不通，請用手動同步模式**——翻譯、小工具、即時動態、CarPlay 都一樣有，差別只是每首歌要自己搜尋並按開始。

符合資格時設定方式：

1. iPhone Safari 開 `https://developer.spotify.com/dashboard`，用擁有者帳號登入，Create app，API 勾 **Web API**。
2. Redirect URI 填入並儲存（必須一字不差）：`lyricstranslator://callback`
3. 複製 **Client ID**（不要複製／外流 Client Secret，本 App 不需要）。
4. 到該 App 的 **User Management**，把要使用的 Spotify 帳號加入允許清單。
5. 在本 App 上方切到「Spotify 自動（進階）」，右上角齒輪填入 Client ID，回主畫面登入授權（只要求讀取目前播放狀態兩個權限）。

## 開發者備註

- 專案由 XcodeGen `project.yml` 產生，主 App＋Widget Extension＋單元測試三個 target；`Shared/` 同時編入 App 與小工具。
- 單元測試在 `Tests/`（LRC parser、同步索引、語言偵測、snapshot 內插、手動時鐘 offset／seek、Spotify 連結解析、辨識結果／URL 解析、offset 校正、自動選版排序）。雲端 workflow 只做未簽署編譯與 IPA 打包，不跑模擬器測試；有 Mac 時可用 Xcode 跑測試。
- Apple Translation 在模擬器不可用，翻譯功能需真機驗證。
- 本專案未在真機／真車驗證；第一次安裝若遇到編譯或簽署錯誤，把錯誤訊息（不要含密碼／token）貼回來即可協助修正。
