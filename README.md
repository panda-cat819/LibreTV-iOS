# LibreTV iOS（原生 SwiftUI + 離線下載版）

專為 iPhone / iPad 打造的 **LibreTV 獨立單機原生 App**（SwiftUI + AVFoundation），免自架後端伺服器，直接相容 `LibreSpark/LibreTV` 的 Apple CMS 採集站、LibreTV-SourceList JSON 訂閱與 TVBox 配置，並內建 **iOS 原生背景離線下載與離線片庫**。

## 核心功能

- **純單機免部署**：不需架設 Docker / Vercel 伺服器，直接在 App 內匯入片源即可搜尋與播放。
- **完整相容 LibreTV 片源格式**：
  - 單一 Apple CMS v10 API（`.../api.php/provide/vod`）
  - LibreTV-SourceList v2 JSON 訂閱與剪貼簿匯入／匯出
  - TVBox 單倉配置 JSON（自動容錯 `//` 註解與尾隨逗號）
  - 介面目錄 (`source-catalog`) JSON
- **多源並行聚合搜尋**：同時搜尋所有已啟用片源，自動將同名影片合併為單張卡片，一鍵切換片源與線路。
- **iOS 原生離線下載（背景下載＋隨時無網觀看）**：
  - 針對 HLS (`.m3u8`) 串流使用 iOS 原生 `AVAssetDownloadURLSession` 下載為 `.movpkg`，支援背景下載、暫停／續傳、進度顯示與空間管理。
  - 針對直鏈 `.mp4` 影片支援背景下載並儲存於 `LibreTV/Downloads`，可直接透過 iOS「檔案」App 或分享選單匯出。
  - 支援 **單集下載** 與 **批次多選下載**；已下載的集數在播放時會自動優先走本機離線檔案，零流量消耗。
- **原生影音播放體驗**：內建 `AVPlayerViewController`，支援 **畫中畫 (PiP)**、**AirPlay**、**倍速播放 (0.75x–2.0x)**、**自動續播上次進度** 與 **自動連播下一集**。

---

## 安裝到 iPhone 的兩種方式

### 方式一：免 Mac！用 GitHub Actions 自動打包 IPA ＋ 側載安裝（推薦）

1. 在 GitHub 上建立一個新倉庫（例如 `LibreTV-iOS`），將本專案推送上去：
   ```bash
   git init
   git add .
   git commit -m "Initial LibreTV iOS app"
   git branch -M main
   git remote add origin https://github.com/<你的帳號>/LibreTV-iOS.git
   git push -u origin main
   ```
2. 推送完成後，前往 GitHub 倉庫的 **Actions** 分頁，等待 **Build iOS IPA** 執行完成（約 3–5 分鐘）。
3. 點進該次執行紀錄，在最下方的 **Artifacts** 下載 `LibreTV-iOS-IPA`，解壓取得 `LibreTV-unsigned.ipa`。
4. 使用以下任一工具將 `.ipa` 側載安裝到 iPhone：
   - **SideStore**（推薦，設定一次後可在 iPhone 上無電腦自動 7 天續簽）
   - **AltStore**（透過電腦與 Apple ID 免費安裝）
   - **Sideloadly**（Windows / macOS 皆可一鍵安裝）
   - **TrollStore**（若裝置系統版本支援，可永久免簽名安裝）

### 方式二：使用 Mac + Xcode 直接編譯到 iPhone

```bash
brew install xcodegen
xcodegen generate
open LibreTV.xcodeproj
```

在 Xcode 中：
1. 點選左側 `LibreTV` 專案 → **Signing & Capabilities** → 選擇你的 Apple ID 作為 **Team**。
2. 連接 iPhone，選擇你的實機，按下 **Run (⌘R)** 即可安裝。

---

## 首次使用設定片源

1. 開啟 App 後切換至 **「片源設定」** 分頁。
2. 選擇以下任一種方式匯入片源：
   - **訂閱遠端清單**：貼上你的 `LibreTV-SourceList` 或 TVBox JSON 網址。
   - **貼上 JSON 批次匯入**：直接從剪貼簿貼上 LibreTV 匯出的 JSON。
   - **手動新增**：輸入 Apple CMS 採集站 API（例如 `https://example.com/api.php/provide/vod`）。
3. 點選 **「一鍵測活」** 測試各片源延遲，即可開始搜尋、播放與下載離線影片！

---

## 免責聲明

本專案僅為開源影音聚合搜尋與播放客戶端，**不內建任何影視片源，亦不儲存、上傳或分發任何影片內容**。所有影片來源皆由使用者自行新增之第三方公開接口提供，請遵守當地相關法律法規。
