# OpenSmartBatt

> 社群自助 · 維修權 · 獨立淨室重製
> Android／iOS App（Flutter）+ 通訊協定文件，用於在原廠雲端關閉後繼續監看 RCE 智慧電容／電池。

**English version → [README.en.md](./README.en.md)**

---

## 這是什麼

這是一個由硬體**車主／持有者**自發組成的社群維修專案。原廠 **RCE 低碳動能開發股份有限公司**（iBatt 品牌）已於其[官方 Facebook 宣布停業](https://www.facebook.com/rce168/posts/pfbid08erjAACc445fd3eZargF8EnF84wBeP22cwutPyhwSguDDKPbLsGR6wJzXhVx5LE7l?locale=zh_TW)，官方 App 與雲端服務隨之無人維護，導致大量**已購買**的硬體無法正常設定、監看或使用。本專案提供一個**全新撰寫**的客戶端，讓這些硬體可以繼續被合法擁有者使用。

## 重要聲明

- 本專案是**獨立淨室（clean-room）重製**，僅根據**公開可觀察的通訊協定事實**重新撰寫，並非複製原廠程式碼。
- 本專案**與 RCE 低碳動能開發股份有限公司、其關係企業或繼承者無任何關聯、背書或授權**。
- 本專案為**非商業性質**，目的純粹是協助**已購買** RCE 硬體的擁有者行使維修權（right-to-repair）。
- 我們**不散布**原廠 App 的任何程式碼、素材、圖示或字串。
- 通訊協定的事實與資料格式屬功能性事實，依一般理解不受著作權保護；詳見 [`COPYRIGHT.md`](./COPYRIGHT.md)。

## 命名說明

專案與 App 共用一個中性名稱：**OpenSmartBatt**（repo `open-smart-batt`、bundle id／applicationId `com.winepaster.openSmartBatt`、Dart 套件 `open_smart_batt`）。名稱刻意中性、非商標化，以避免 App Store／TestFlight 審查就廠商商標（Guideline 4.1／5.2）駁回非品牌持有者。

**「RCE」是硬體，不是 App。** OpenSmartBatt 是一個**相容 RCE**（RCE 低碳動能開發股份有限公司／iBatt 品牌）低碳動能電容／電池的社群客戶端。程式與文件中對 `RCE` 的引用（藍牙裝置名比對、非關聯免責聲明、「相容 RCE 裝置」）皆為功能性／指名性合理使用——描述相容硬體，非主張廠商品牌。本專案與 RCE 低碳動能開發股份有限公司、其關係企業或繼承者無任何關聯、背書或授權。

## 倉庫結構

```
open-smart-batt/
├── README.md / README.en.md      說明（中／英）
├── LICENSE / COPYRIGHT / CLEANROOM / CONTRIBUTING
├── docs/
│   ├── PROTOCOL.md               通訊協定索引（§ → 檔案；本身不放事實）
│   ├── protocol/                 通訊協定規格九個主題檔（事實，淨室分析角色整理）
│   └── VERSIONING.md             版號規則
├── app_flutter/                  ★ Android／iOS App（Flutter，依規格全新撰寫）
├── tools/parse_btsnoop.py        btsnoop → GATT 萃取器（去識別化）
├── mockup/index.html             UI 設計預覽
└── .github/workflows/            CI（Android + iOS 編譯煙霧測試）+ 自動版號 APK / IPA release
```

`docs/` 為協定規格與驗證文件（**事實**）。`app_flutter/`、`app/` **僅**依 `docs/` 撰寫，未接觸原廠 App。

## 現況（2026-08-31）

- ✅ Android／iOS App 已實作：BLE 連線、即時遙測儀表板、裝置清單＋別名、歷史＋CSV 匯出、設定（含預設關閉的診斷日誌）。`flutter analyze` 乾淨、**單元測試全數通過**（每次更新由 CI 執行）、release APK 與 iOS archive 皆可編。
- ✅ **監看不需任何密碼**：連線後即可看電壓／溫度／SOH／檢測電容（遙測串流不需認證）。
- ⚠️ **超級電容**：主打監看＋檢測電容。`斷電／防盜`屬電池型功能；電容的「異常鎖定保護」解除尚未實作（需故障單位的 HCI 擷取）。
- 🧪 解除指令支援「輸入斷電密碼」與「直接輸入驗證值（cb／pwSum）」兩種路徑（指令一律帶驗證送出）；實際是否解除請以硬體電氣行為驗證。

## 安裝

### Android

- ✅ **Google Play（建議，目前僅台灣）**：[https://play.google.com/store/apps/details?id=com.winepaster.openSmartBatt](https://play.google.com/store/apps/details?id=com.winepaster.openSmartBatt)。需要 Android 7.0 以上，之後會自動更新。
- **不能用 Google Play 時**（手機沒有 Google 服務，或人不在台灣）：從 [GitHub Releases](https://github.com/WinePaster/open-smart-batt/releases/latest) 下載 APK（不需要任何帳號；由 CI 建置並附 SHA256）。這裡停在 `v0.7.50`，之後的新版本只在 Google Play 發布。
- **兩邊可以互換，不必先移除。** Google Play 版與 GitHub 的 APK 用同一把金鑰簽署，安裝較新的那一份會直接更新，紀錄會保留。唯一的例外是 `v0.6.9` 以前的舊 APK：簽章不同，要先移除才能安裝，手機裡的紀錄會跟著消失，想留的請先匯出。
- **自行編譯**：安裝 Flutter，`cd app_flutter && flutter build apk --release`，APK 於 `build/app/outputs/flutter-apk/`。自己編譯的 APK 不是用本專案的金鑰簽的，不能蓋過上面兩種。
- 🔑 **側載時請核對簽章憑證，不只是檔案雜湊。** 自 `v0.6.10` 起每一版都以**同一把穩定的 release 金鑰**簽署（先前是每次建置隨機產生的 debug 金鑰，導致每一版憑證都不同、Android 拒絕就地更新，只能解除安裝——而那會清掉歷史紀錄）：

  ```
  apksigner verify --print-certs open-smart-batt-<版本>.apk
  # 憑證 SHA-256 應為
  # eabe10efb4512cef6debdd171e2bb07ff95e54eccc2702ffaa6d6b94302b8063
  ```

  **憑證每一版都相同，檔案雜湊每一版都不同** ⇒ 對「這個檔是不是本專案發的」而言，憑證是比雜湊更強的判準。CI 也會在發版時斷言 APK 不是 debug 簽章，是的話直接讓建置失敗。
- Android 可在**任意裝置免帳號側載**。

### iOS

> **App 上架名稱：`OpenSmartBatt`**（bundle id `com.winepaster.openSmartBatt`）。
> iOS 版刻意採用中性、非商標化的 app 身分，避免 App Store 審查就廠商品牌（RCE／iBatt）駁回非品牌持有者（Guideline 4.1／5.2）。本專案（repo `open-smart-batt`）仍是相容 **RCE 低碳動能** 硬體的社群客戶端——「相容 RCE 裝置」屬指名性合理使用，與 app 身分中性並不衝突。

- iOS 需在 **macOS + Xcode** 上自原始碼建置：`cd app_flutter && flutter build ios`（貢獻者本機驗證可用 `--no-codesign`，無需 Apple 帳號）。
- **iOS 沒有 Android 的免帳號安裝路徑。** Apple 平台不允許任意裝置免帳號側載：
  - **TestFlight**：需維護者的**付費 Apple Developer 帳號**、通過 Beta App Review，每個 build 90 天到期，外部測試上限 10000 人。
  - **App Store**：✅ **已上架（目前僅台灣）**：[https://apps.apple.com/tw/app/opensmartbatt/id6785719483](https://apps.apple.com/tw/app/opensmartbatt/id6785719483)。需完整審查 + 每年 99 美元帳號（由維護者負擔）。
  - TestFlight 公開連結（試新版用）：[https://testflight.apple.com/join/jt4dWjgn](https://testflight.apple.com/join/jt4dWjgn)。
  - 免費 Apple ID 本機側載僅 7 天有效，且要求**使用者自己**擁有 Mac + Xcode 重新簽章。
- 簡言之：**台灣的 iPhone 使用者直接從 App Store 安裝即可**；其他地區目前請用上面的 TestFlight 公開連結。只有自行編譯才需要 Mac + Xcode。詳見 [`docs/VERSIONING.md`](./docs/VERSIONING.md) 的 iOS 版號／IPA 說明。

## 安全須知

- **請只從 Google Play、App Store、TestFlight 或本專案的 GitHub Releases 安裝**，或自行從原始碼編譯。不要安裝別處轉傳的 APK。
- 本軟體與電池硬體互動，請在了解風險下使用；錯誤設定可能影響電池行為。
- 解除斷電／鎖定後**請勿重新上鎖**；電容本身的過壓／低壓／過溫保護仍持續有效。
- 本軟體不提供任何擔保，詳見 [`LICENSE`](./LICENSE)。

## 授權

本專案程式碼採 **GNU GPLv3**（見 [`LICENSE`](./LICENSE)）。散布衍生版或改裝 APK 時**必須一併以 GPLv3 開源**——確保這個社群自救工具永遠對社群開放、不會被閉源或商業化關起來。協定文件（`docs/`）為功能性事實、不受著作權限制。

> **iOS / App Store 散佈：** 為讓 iOS 版（`OpenSmartBatt`）能合法透過 Apple App Store／TestFlight（以及 Google Play）散佈（純 GPLv3 與 Apple 的 Usage Rules／DRM 衝突），唯一著作權人已依 GPLv3 §7 授予 **App Store 附加許可**；原始碼仍完整以 GPLv3 公開。詳見 [`COPYRIGHT.md`](./COPYRIGHT.md) 的「App Store 散佈例外」。

## 協定文件

完整規格見 [`docs/PROTOCOL.md`](./docs/PROTOCOL.md)（索引；規格本體在 [`docs/protocol/`](./docs/protocol/) 底下九個主題檔）。

---

*「RCE」與「iBatt」為其各自所有者之商標，此處僅作描述硬體相容性之指稱性使用。詳見 [`COPYRIGHT.md`](./COPYRIGHT.md)。*
