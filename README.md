# CFT Player

跨平台影音播放器，支援 **彈幕 (XML)**、**資料夾播放清單**、**進度條預覽縮圖** 與 **手機背景播放**。

使用 Flutter 與 [media_kit](https://github.com/media-kit/media-kit)（libmpv）製作，支援 Windows、macOS、Linux、Android、iOS / iPadOS。

## 功能

### 播放
- 支援常見影音格式：`mp4` `mkv` `avi` `flv` `mov` `webm` `mp3` `flac` `wav` `m4a` `aac` `ogg` `opus`
- 倍速播放（0.1x ~ 10x）、音量調整、全螢幕
- 循環模式：資料夾循環 / 單曲循環 / 播完即停
- 隨機播放（偽隨機：整個資料夾輪過一遍才會重抽，不會連續重複）
- 自動記錄播放進度，下次從上次的位置繼續
- 影片資訊面板：檔名、路徑、解析度、檔案大小、長度（可一鍵複製）

### 彈幕
- 匯入與影片同名的 `.xml` 彈幕檔，自動載入
- 彈幕開關與設定面板
- 進度條上方以波形顯示彈幕密度，一眼看出高潮段落

### 播放清單
- 以資料夾分組管理影片
- 長按拖移：調整資料夾順序、調整影片順序，影片可以拖到別的資料夾
- 資料夾可重新命名、移除；影片可單獨從清單移除（不會刪除實際檔案）
- 每部影片下方顯示播放進度與最後觀看時間，例如 `12:34 / 24:10 · 52% · 3 hr ago`
- 檔案被移動或刪除時不會直接消失，會以灰色標示「File missing」，可一鍵清除
- 依檔名排序（升冪 / 降冪）

### 進度條
- 滑鼠 hover 或拖曳時顯示時間氣泡與預覽縮圖（桌面與平板）
- 手機只顯示時間氣泡，節省資源

### 手機
- 背景播放：切到別的 App 或鎖定螢幕後繼續播放
- 通知列 / 鎖定畫面 / 控制中心的播放控制（上一首、播放暫停、下一首、拖進度）
- 手勢：單擊顯示或隱藏控制列、雙擊暫停或播放、橫向滑動快進快退（有方向判定閾值，斜滑或縱滑不會誤觸）

### 設定
- 顯示或隱藏清單中的進度小字
- 啟動時自動播放上次的影片
- 一律從頭播放（忽略已存的進度）
- 清空全部資料夾

## 快捷鍵（桌面）

快捷鍵依「實體按鍵位置」判斷，切換成中文輸入法或其他鍵盤配置也能用。

| 按鍵 | 功能 |
| --- | --- |
| `Space` | 播放 / 暫停 |
| `F` | 全螢幕 |
| `D` | 彈幕開關 |
| `J` | 開關播放清單側欄 |
| `I` | 影片資訊 |
| `M` | 靜音 / 取消靜音 |
| `Q` / `R` | 速度 −1.0 / +1.0 |
| `W` / `E` | 速度 −0.1 / +0.1 |
| `↑` / `↓` | 音量 +5 / −5 |
| `←` / `→` | 快退 / 快進 5 秒 |
| 按住 `→` | 3 倍速播放，放開恢復 |
| `[` / `]` | 上一首 / 下一首 |

滑鼠單擊畫面可暫停或播放；也可以直接把檔案或資料夾拖進視窗匯入。

## 安裝

到 [Releases](../../releases) 頁面下載：

| 平台 | 檔案 | 說明 |
| --- | --- | --- |
| Android | `app-arm64-v8a-release.apk` | 大多數手機選這個；舊機型請選 `armeabi-v7a` |
| iOS / iPadOS | `app-release.ipa` | **未簽章**，需用 [SideStore](https://sidestore.io/) 或 [LiveContainer](https://github.com/khanhduytran0/LiveContainer) 等工具安裝 |
| 桌面 | 從原始碼建置 | 見下方 |

### Android 權限
- **所有檔案存取**：匯入資料夾並讀取同資料夾的 `.xml` 彈幕檔需要。第一次按「Add folder」時會跳到系統設定頁，開啟後回到 App 再按一次。
- **通知**：Android 13 以上，背景播放的控制通知需要。
- 部分手機（例如小米 / HyperOS）省電管理很積極，若背景播放被中斷，請把本 App 的電池用量設為「無限制」並允許自動啟動。

## iOS / iPadOS 已知限制

- **SideStore 安裝的版本無法使用「Add folder」**：系統沙盒不允許讀取所選資料夾的內容。請改用「Add files」多選影片（會歸到 `Imported` 資料夾），再用資料夾選單的 **Rename** 改名。
- **LiveContainer** 下「Add folder」按鈕選不了資料夾；但在「Add files」的選取畫面中，**不選任何檔案直接按確定**，會當成匯入整個資料夾，並保留資料夾名稱。
- 用「Add files」匯入的影片是複製到 App 暫存區的副本，系統空間不足時可能被清除。
- 在 LiveContainer 內執行時，背景播放是否有效取決於宿主 App 的設定。

## 從原始碼建置

需求：[Flutter](https://docs.flutter.dev/get-started/install)（stable）。

```bash
git clone https://github.com/coffeecat123/cft_player.git
cd cft_player
flutter pub get
flutter run
```

### Android 發行版

1. 準備金鑰檔，放到 `android/app/`。
2. 建立 `android/key.properties`（不要提交到 git）：
   ```properties
   storePassword=你的金鑰庫密碼
   keyPassword=你的金鑰密碼
   keyAlias=你的金鑰別名
   storeFile=你的金鑰檔名.jks
   ```
3. 打包：
   ```bash
   flutter build apk --release --split-per-abi
   ```
   產出位於 `build/app/outputs/flutter-apk/`。

沒有 `key.properties` 時，release 版會退回 debug 簽章，僅供自己測試。

### iOS 發行版（未簽章 IPA）

沒有 Mac 時可使用 GitHub Actions：在儲存庫的 **Actions** 頁面執行 `Build iOS IPA`，完成後從 Artifacts 下載 `app-release.ipa`。

在 Mac 上也可以直接：

```bash
flutter build ios --release --no-codesign
cd build/ios/iphoneos
mkdir Payload && cp -r Runner.app Payload/
zip -r app-release.ipa Payload
```

## 已知限制

- 播放進度以檔案完整路徑記錄，影片被移動後重新匯入會從頭開始。
- 預覽縮圖會額外開一個解碼器，因此手機預設不啟用。
- Android 的「所有檔案存取」權限若要上架 Google Play 需另外申請審核。

## 授權

本專案以 [MIT License](LICENSE) 授權。

本專案使用的第三方套件（例如 media_kit 及其內含的 libmpv / FFmpeg）各自適用其原本的授權條款。
