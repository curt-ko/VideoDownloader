# 影片下載器 VideoDownloader

**貼上連結就下載的 Mac App**：把影片存成剪輯軟體直接能開的 H.264 MP4，不用再開終端機打指令。

*A small native macOS app (SwiftUI) that wraps [yt-dlp](https://github.com/yt-dlp/yt-dlp) and [FFmpeg](https://ffmpeg.org/): paste a link, get an H.264 MP4 that QuickTime and Premiere open right away. UI is in Traditional Chinese.*

<p align="center"><img src="Resources/AppIcon.png" width="128" alt="影片下載器 icon"></p>

## 為什麼做這個

剪片的時候常常需要把參考影片、自己發過的影片存下來。yt-dlp 很好用，但每次都要開終端機打指令；而且很多網站提供的是 VP9 或 AV1 編碼，下載下來 QuickTime 打不開、Premiere 也讀不了，還要再轉一次檔。

所以把這些步驟包成一個 App：複製連結、切回來按 Enter，存下來的檔案就能直接拿去剪。

## 功能

| 功能 | 說明 |
|---|---|
| 貼上就下載 | 一次可以貼好幾個連結，會排隊一個一個下載 |
| 自動帶入剪貼簿 | 在瀏覽器複製連結後切回 App，連結會自動填進輸入框 |
| 拖曳連結 | 把網址列的連結直接拖進視窗 |
| 自動轉成 H.264 | 選 1080p 以下的畫質時，優先下載 H.264；網站只給 VP9／AV1 就下載完自動轉檔 |
| 畫質選項 | 貼上連結後列出這支影片實際有的畫質；原始＝最高畫質不轉檔，較低畫質轉成 H.264 |
| Google Drive 原始檔 | 公開分享的 Drive 連結直接下載原始檔，不經過播放器壓縮，也不轉檔 |
| 背景下載 | 關掉視窗不會中斷，Dock 圖示顯示還在進行的數量，完成時播放音效 |
| 使用瀏覽器登入狀態 | 可以選 Chrome、Safari、Firefox、Edge、Brave 的登入狀態，拿到需要登入才有的畫質 |

可以下載的網站就是 yt-dlp 支援的網站（例如 YouTube、Instagram、Facebook、X、Bilibili），加上 Google Drive。完整清單見 [yt-dlp supported sites](https://github.com/yt-dlp/yt-dlp/blob/master/supportedsites.md)。

**不支援**：有 DRM 加密的串流平台、付費或會員限定內容。這個 App 不會、也不打算繞過任何加密或付費機制。

## 畫質選項

貼上連結後，App 會先讀取這支影片實際有哪些畫質，再列出可以選的選項：

- **原始**：最高畫質（例如 YouTube 的 4K），保留網站原本的編碼（常見是 VP9 或 AV1），不轉檔。
- **較低的畫質**（例如 1080p、720p）：只列出這支影片真的有的畫質，下載後如果不是 H.264，會自動轉成 H.264，剪輯軟體直接開。

**播放清單／合輯**：貼上帶有 `list=` 的連結時，會多一列「清單」或「合輯」，可以選「只下載這一支」或「整個清單（N 支）」，支數會在背景算好再顯示。

> YouTube 的 H.264 版本最高只到 1080p，2K／4K 只有 VP9 或 AV1。所以 4K 會是「原始」，QuickTime 可能打不開，可以用 IINA、VLC 播放，或在剪輯軟體裡轉檔。

## 系統需求

- macOS 13 以上（在 macOS 26 Tahoe 上開發與使用）
- Xcode Command Line Tools（安裝時如果沒有，會自動跳出安裝視窗）
- [Homebrew](https://brew.sh)：用來安裝 yt-dlp 和 FFmpeg（安裝程式會自動處理）

## 安裝

```bash
git clone https://github.com/curt-ko/VideoDownloader.git
cd VideoDownloader
./install.sh
```

安裝程式會在你的 Mac 上編譯，裝到「應用程式」資料夾。

**想用瀏覽器的登入狀態下載**（例如 Instagram、Bilibili 的高畫質）：到 **系統設定 › 隱私權與安全性 › 完整磁碟取用權限**，加入「影片下載器」。沒有這個權限時，App 會自動改用未登入模式下載。

> 因為是在本機重新編譯（沒有 Apple 開發者簽章），每次更新後可能要重新打開這個權限。

**更新**：`git pull` 之後再執行一次 `./install.sh`。如果某個網站突然一直下載失敗，通常是網站改版了，先更新 yt-dlp：`brew upgrade yt-dlp`。

## 移除

```bash
./install.sh uninstall
```

## 實作說明

- 單一 Swift 檔（SwiftUI + AppKit），沒有第三方 Swift 套件。只裝命令列工具、沒有完整 Xcode 也能編譯。
- 下載交給 `Resources/download.sh`：影片網站用 yt-dlp（`-S vcodec:h264` 優先選 H.264），下載完用 ffprobe 檢查編碼，不是 H.264 就用 FFmpeg 轉檔。
- 貼上連結時先用 `Resources/probe.sh`（yt-dlp `-j`）讀取可用畫質，再決定選項。
- Google Drive 連結直接向 Drive 下載原始檔，從回應標頭取得原本的檔名。
- 圖示（黑底、拉絲鋁質感的下載符號）由 `scripts/make_icon.py` 產生，做成完全不透明的正方形，讓 macOS 26 自己裁圓角。

## 使用規範與免責聲明

這是一個個人做的開源工具，作者不是律師，以下不是法律意見。

- **請只下載你有權利下載的內容**：你自己的作品、權利人授權你下載的內容，或你所在地法律允許你個人保存的內容。以台灣為例，著作權法第 51 條允許「供個人或家庭為非營利之目的，在合理範圍內」重製已公開發表的著作，但範圍有限，個案仍要依合理使用的標準判斷。
- **不要散布下載的內容**：重新上傳、分享檔案、拿來營利，都可能侵害著作權。
- **平台服務條款**：多數影音平台的服務條款不允許用自動化工具下載或存取內容。使用這個工具（特別是使用登入狀態）可能違反這些條款，帳號可能因此受限，風險由使用者自行判斷。
- **不繞過保護措施**：這個 App 不處理 DRM 加密內容，也不提供付費內容的下載方式。
- 本軟體依 MIT 授權「按現狀」提供，作者不對使用者的使用方式負責。

## 隱私

- 所有處理都在你的 Mac 上進行，App 本身不連到任何作者的伺服器，也不收集任何資料。
- 選了瀏覽器登入狀態時，yt-dlp 會在本機讀取該瀏覽器的 cookies，只用來向你要下載的網站證明你已登入。選「不使用登入」就不會讀取。

## 第三方元件

這個 App 不內含、也不散布以下軟體，而是呼叫你用 Homebrew 安裝在電腦上的版本：

- [yt-dlp](https://github.com/yt-dlp/yt-dlp)（Unlicense）
- [FFmpeg](https://ffmpeg.org/)（LGPL／GPL，依編譯設定）

## 授權

[MIT](LICENSE)
