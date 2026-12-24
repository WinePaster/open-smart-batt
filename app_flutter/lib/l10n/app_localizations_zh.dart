// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get commonCancel => '取消';

  @override
  String get commonConfirm => '確定';

  @override
  String get commonContinue => '繼續';

  @override
  String get commonClose => '關閉';

  @override
  String get commonNormal => '正常';

  @override
  String get commonWarning => '警告';

  @override
  String get commonCutOff => '斷電';

  @override
  String get commonAntiTheft => '防盜';

  @override
  String get commonReleaseCutOff => '復電';

  @override
  String get commonNoRecordsToExport => '沒有可匯出的紀錄';

  @override
  String commonExportFailed(String error) {
    return '匯出失敗：$error';
  }

  @override
  String commonOpenBrowserFailed(String url) {
    return '無法開啟瀏覽器，已複製連結：$url';
  }

  @override
  String get relativeNever => '從未連線';

  @override
  String get relativeJustNow => '剛剛';

  @override
  String relativeSecondsAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 秒前',
    );
    return '$_temp0';
  }

  @override
  String relativeMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 分鐘前',
    );
    return '$_temp0';
  }

  @override
  String relativeHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 小時前',
    );
    return '$_temp0';
  }

  @override
  String relativeDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 天前',
    );
    return '$_temp0';
  }

  @override
  String get navHome => '主頁';

  @override
  String get navDevices => '裝置';

  @override
  String get navDashboard => '裝置';

  @override
  String get navHistory => '歷史';

  @override
  String get navSettings => '設定';

  @override
  String get disclaimerCommunityEdition => '社群自救版 · COMMUNITY EDITION';

  @override
  String get disclaimerProEdition => '專業版 · PRO EDITION';

  @override
  String get disclaimerBodyPara1 =>
      '本 App 為社群獨立開發的開源工具，基於公開逆向研究，透過藍牙與您已購買的 RCE 智慧電容／電池通訊。';

  @override
  String get disclaimerBodyPara2 =>
      '本專案非 RCE 官方產品、與原廠無任何關係，僅供已購買硬體之車主個人、非商業用途。';

  @override
  String get disclaimerDoNotRelock => '解除斷電後請勿重新上鎖；裝置本身的過壓／低壓／過溫保護仍持續有效。';

  @override
  String get disclaimerAcknowledgeButton => '我了解，開始使用';

  @override
  String get disclaimerViewGithub => '查看 GitHub 專案與文件';

  @override
  String get updateAlreadyLatest => '已是最新版本（或暫時無法連線）';

  @override
  String updateAvailableTitle(String tag) {
    return '有新版本 $tag';
  }

  @override
  String updateAvailableBody(String version) {
    return '目前版本 v$version。前往 GitHub 下載最新版 APK，直接安裝就會覆蓋舊版，歷史紀錄與設定都會保留。';
  }

  @override
  String updateAvailableBodyIos(String version) {
    return '目前版本 v$version。前往 GitHub release 頁面查看最新版本與安裝說明。';
  }

  @override
  String get updateLaterButton => '稍後';

  @override
  String get updateDownloadButton => '前往下載';

  @override
  String get storeMovedTitle => '新版改在 Google Play 發布';

  @override
  String get storeMovedBody =>
      '這個版本是從 GitHub 安裝的，之後不會再收到更新。請改用 Google Play 安裝新版：兩邊用同一把簽章金鑰，直接安裝就會覆蓋更新，不需要先解除安裝，歷史紀錄與設定都會保留。';

  @override
  String get storeMovedOpenButton => '前往 Google Play';

  @override
  String dashboardDeviceTypeDetected(String type) {
    return '偵測到：$type';
  }

  @override
  String get dashboardDeviceTypeSupercapacitor => '超級電容';

  @override
  String get dashboardDeviceTypeSmartBattery => '智慧電池';

  @override
  String get dashboardDeviceTypeBlackBox => '黑盒子';

  @override
  String get dashboardDeviceTypePowerBank => '行動電源';

  @override
  String get dashboardDeviceTypeRceDevice => 'RCE 裝置';

  @override
  String dashboardDeviceTypeWithName(String type, String name) {
    return '$type（$name）';
  }

  @override
  String get dashboardReadoutsHeading => '即時讀數';

  @override
  String get dashboardReadoutTemperatureLabel => '溫度';

  @override
  String get dashboardReadoutSvltLabel => '次電壓';

  @override
  String get dashboardReadoutCurrentLabel => '主電流';

  @override
  String get dashboardReadoutSohLabel => '健康 SOH';

  @override
  String get dashboardSerialLabel => '產品序號';

  @override
  String get dashboardDvolHeading => '分串電壓';

  @override
  String get dashboardDvolPendingNote =>
      '已收到分串電壓資料，但尚未收到電壓校正係數（VADJ），待其送達後即顯示校正後數值。';

  @override
  String dashboardTelemetryStale(String age) {
    return '資料已暫停更新 · 上次更新$age';
  }

  @override
  String get captureMarkHeading => '標記你正在做的事';

  @override
  String get captureMarkSub => '在日誌標記現在的情境，方便對照讀數。';

  @override
  String captureMarkSaved(String label) {
    return '已標記：$label';
  }

  @override
  String get captureMarkPbOutA => '只插 Type-A 輸出';

  @override
  String get captureMarkPbOutC5v => '只插 Type-C（5V）';

  @override
  String get captureMarkPbOutCPd => '只插 Type-C（PD）';

  @override
  String get captureMarkPbOutBoth => '兩個埠都插';

  @override
  String get captureMarkPbIn => '只接輸入充電';

  @override
  String get captureMarkPbIdle => '全部拔除';

  @override
  String get captureMarkPackIdle => '靜置（未充未放）';

  @override
  String get captureMarkPackCharging => '充電中';

  @override
  String get captureMarkPackLoad => '帶負載放電';

  @override
  String get captureMarkNote => '自訂備註';

  @override
  String get captureWizardTitle => '引導式擷取';

  @override
  String get captureWizardSub => '帶你走完標準劇本，每個狀態停留足夠長的時間才前進。';

  @override
  String captureWizardStep(int n, int total) {
    return '步驟 $n / $total';
  }

  @override
  String captureWizardHold(int seconds) {
    return '請保持此狀態… $seconds 秒';
  }

  @override
  String get captureWizardHoldDone => '時間足夠，可以前進';

  @override
  String get captureWizardNext => '我做好了';

  @override
  String get captureWizardSkip => '略過';

  @override
  String get captureWizardAbort => '中止';

  @override
  String get captureWizardFinished => '擷取完成。按「立即回報」把紀錄傳給我們。';

  @override
  String get dashboardProtectionHeading => '防護狀態 / 模式';

  @override
  String get gaugePvltLabel => '主電壓';

  @override
  String get blackBoxVoltageLabel => '電瓶電壓';

  @override
  String get gaugeSohUnknown => 'SOH --';

  @override
  String gaugeSohValue(int soh, String label) {
    return 'SOH $soh% · 健康$label';
  }

  @override
  String get gaugeSohLabelGood => '良好';

  @override
  String get gaugeSohLabelFair => '普通';

  @override
  String get gaugeSohLabelDegraded => '衰退';

  @override
  String get disconnectedTitle => '尚未連線裝置';

  @override
  String get disconnectedBody => '選擇已儲存的裝置快速重連，或掃描附近的 RCE 裝置。';

  @override
  String get disconnectedQuickSelectHeading => '快速選擇';

  @override
  String get disconnectedScanButton => '掃描其他裝置';

  @override
  String get disconnectedConnecting => '連線中…';

  @override
  String disconnectedRetrying(int attempt, int max) {
    return '重新連線中…（第 $attempt 次，共 $max 次）';
  }

  @override
  String get disconnectedRetryingBody => '裝置沒有回應，正在等待下一次嘗試。剛斷線時這是正常的。';

  @override
  String get disconnectedAutoConnecting => '等待裝置回來…';

  @override
  String disconnectedAutoConnectingBody(int minutes) {
    return '連線中斷了，iOS 正在等這台裝置出現，一進入範圍就會自動連上。最多需要 $minutes 分鐘。你可以繼續等，也可以直接用下面的掃描自己找它。';
  }

  @override
  String get disconnectedStalledTitle => '已連上，但讀不到資料';

  @override
  String disconnectedStalledBody(int attempts) {
    return '已試過 $attempts 次。';
  }

  @override
  String get disconnectedStalledHint => '切出去再回來會自動再試。仍然不行就把 App 關掉重開。';

  @override
  String get disconnectedStalledRetry => '重新連線';

  @override
  String get disconnectedGaveUpTitle => '連不上這台裝置';

  @override
  String get disconnectedGaveUpBody => '試了幾次都沒有連上，已經停止嘗試。';

  @override
  String get disconnectedGaveUpHint =>
      '接下來不會再自動重試。請確認裝置在附近、電源正常，再試一次 —— 或用下面的按鈕重新掃描。';

  @override
  String get disconnectedGaveUpAutoConnect => '已經在等這台裝置自己回來，但它一直沒有再出現，所以停止等待了。';

  @override
  String get disconnectedGaveUpRadioHint =>
      '接下來不會再自動重試。請先把上面說的藍牙問題處理好 —— 在那之前，連線和掃描都一樣不會成功。';

  @override
  String get disconnectedWrongDeviceHint =>
      '這筆儲存的紀錄指到了另一台同名的裝置。請重新掃描並選擇正確的那一台，或把這筆紀錄移除後重新加入。';

  @override
  String quickPickLastSoc(String value) {
    return '上次 $value%';
  }

  @override
  String quickPickLastValue(String value) {
    return '上次 $value V';
  }

  @override
  String get statusBadgeRunModeLabel => '運行模式';

  @override
  String get statusBadgeCapacitorLabel => '電容狀態';

  @override
  String get statusBadgeCapacitorUnknown => '無法辨識';

  @override
  String get statusBadgeCapacitorSelfCheck => '檢測中';

  @override
  String get statusBadgeCapacitorSelfCheckFailed => '檢測未通過';

  @override
  String get statusBadgeCutOffOn => '啟用';

  @override
  String get statusBadgeCutOffOff => '關閉';

  @override
  String get controlDetectCapacitor => '檢測電容';

  @override
  String get statusAdvisoryCapacitorUnknown =>
      '本機回報了 App 尚未認得的狀態，未必代表異常。請到「設定」匯出診斷日誌並回報給我們 —— 判斷所需的細節都在日誌裡。';

  @override
  String get statusAdvisoryThresholdBreach =>
      '目前讀數已超出警示範圍（過壓／低壓／過溫）。此為 App 自行計算，並非裝置回報的故障。';

  @override
  String get statusAdvisoryCapacitorSelfCheck =>
      '正在進行電容自檢。檢測期間此機的電壓讀數會明顯下降，App 不會把它當成故障。請維持連線。';

  @override
  String get statusAdvisoryCapacitorSelfCheckFailed =>
      '電容回報自檢沒有通過，目前它的輸出是切斷的，沒有在幫車子供電。可以按「恢復電容輸出」把它接回；建議送經銷商檢查這顆電容。';

  @override
  String get capacitorSelfCheckDialogTitle => '開始電容自檢';

  @override
  String get capacitorSelfCheckDialogBody =>
      '這會把電容切入自檢模式 —— 是真的向裝置送出指令，不是重新整理畫面。\n\n檢測期間電容電壓會明顯下降，而且 App 無法預先告訴你會持續多久 —— 實測既有幾秒就結束的，也有一直停在這個模式不回來的。\n\n若檢測未通過，App 會把電容恢復成正常輸出，並告訴你結果。\n\n請不要在車輛正需要靠這顆電容啟動時執行。';

  @override
  String get capacitorSelfCheckDialogConfirm => '我了解，開始檢測';

  @override
  String get capacitorSelfCheckNotReady => '尚未收到本機授權指令所需的資料，請稍候再試一次。';

  @override
  String get capacitorSelfCheckDoneSnack => '檢測結束 —— 裝置已回報正常。';

  @override
  String get capacitorSelfCheckFailedResultSnack =>
      '檢測未通過，而且電容沒有回到正常輸出。可以按「恢復電容輸出」再試一次；若一直無法恢復，裝置可能已因連續未通過而自行鎖定，App 無法解除，請送經銷商檢查。';

  @override
  String get capacitorSelfCheckFailedRestoredSnack =>
      '檢測未通過 —— 已恢復電容輸出。請不要反覆檢測：連續未通過數次後，裝置可能會自行鎖定，鎖定後 App 無法解除。建議送經銷商檢查這顆電容。';

  @override
  String get capacitorSelfCheckRepeatDialogTitle => '這顆電容上次檢測未通過';

  @override
  String get capacitorSelfCheckRepeatDialogBody =>
      '這顆電容上一次檢測沒有通過。\n\n連續未通過數次後，裝置可能會自行鎖定：輸出保持切斷，而且 App 無法解除。\n\n除非問題已經排除，否則不建議再檢測；建議先送經銷商檢查。';

  @override
  String get capacitorSelfCheckRepeatDialogConfirm => '仍要再檢測';

  @override
  String capacitorSelfCheckLastPassed(String date) {
    return '上次檢測：$date 通過';
  }

  @override
  String capacitorSelfCheckLastFailed(String date) {
    return '上次檢測：$date 未通過';
  }

  @override
  String capacitorSelfCheckLastFailedStreak(String date, int count) {
    return '上次檢測：$date 未通過（連續 $count 次）';
  }

  @override
  String get capacitorSelfCheckLastSource => '這支手機記錄的結果';

  @override
  String get controlRestoreCapacitorOutput => '恢復電容輸出';

  @override
  String get capacitorRestoreDialogTitle => '恢復電容輸出';

  @override
  String get capacitorRestoreDialogBody =>
      '這顆電容回報自檢沒有通過，目前它的輸出是切斷的，沒有在幫車子供電。\n\n恢復後會把它重新接回車上。沒通過檢測可能代表電容容量變差，建議送經銷商檢查。';

  @override
  String get capacitorRestoreDialogConfirm => '恢復輸出';

  @override
  String get capacitorRestoreDoneSnack => '已恢復電容輸出。';

  @override
  String get capacitorRestoreNoResponseSnack => '指令已送出，但電容沒有回到正常模式。';

  @override
  String get capacitorSelfCheckStillRunningSnack =>
      '裝置還沒有回報恢復正常，可能仍在檢測模式；App 沒有送出任何把它拉回正常模式的指令。請繼續看上方的狀態。';

  @override
  String get capacitorSelfCheckFlagNotBackSnack =>
      '裝置已回報正常模式，但它另一個狀態旗標還沒回到檢測開始前的值。這通常會在數秒內自行恢復。請等它回來再依賴這顆電容 —— App 沒有送出任何改變它的指令。';

  @override
  String get capacitorSelfCheckNoResponseSnack =>
      '指令已送出，但裝置沒有進入檢測模式，什麼都沒有改變。引擎運轉、充電中或電壓不穩時裝置可能不接受，請熄火靜置約一分鐘後再試。';

  @override
  String capacitorSelfCheckFailedSnack(String error) {
    return '自檢指令送不出去：$error';
  }

  @override
  String get releaseSentNoAuthSnack => '已送出解除指令（實驗：未帶驗證）';

  @override
  String get releaseSentSnack => '已送出解除斷電指令';

  @override
  String releaseFailedSnack(String error) {
    return '解除失敗：$error';
  }

  @override
  String get commonCutOffAction => '斷電';

  @override
  String modeSentSnack(String action, String status) {
    return '已送出$action指令。裝置目前回報：$status。本機型不會回覆確認，請觀察實際狀態。';
  }

  @override
  String modeSentNoAuthSnack(String action, String status) {
    return '已送出$action指令（實驗：未帶驗證）。裝置目前回報：$status。';
  }

  @override
  String modeChangedSnack(String action, String status) {
    return '$action完成 —— 裝置現在回報：$status。';
  }

  @override
  String modeUnchangedSnack(String action, String status) {
    return '已送出$action指令，但裝置狀態沒有變更（仍為：$status）。';
  }

  @override
  String modeUnchangedNoAuthSnack(String action, String status) {
    return '已送出$action（實驗：未帶驗證），裝置狀態沒有變更（仍為：$status）。';
  }

  @override
  String modeLinkLostSnack(String action) {
    return '$action結果無法確認 —— 等待裝置回報時藍牙連線中斷了。請重新連線後查看裝置狀態。';
  }

  @override
  String modeTargetChangedSnack(String action) {
    return '$action已停止 —— 進行中連線有變動，後面的指令都沒有送出。請先查看裝置狀態再重試。';
  }

  @override
  String modeGateChangedSnack(String action) {
    return '$action沒有送出：確認期間裝置的狀態變了。';
  }

  @override
  String modeUnchangedRetriedSnack(String action, int count, String status) {
    return '已送出$action共 $count 次，裝置仍回報：$status。有時需多試幾次或重新連線後才生效，請稍後再試。';
  }

  @override
  String get cutOffDialogTitle => '送出斷電指令';

  @override
  String get cutOffDialogBody =>
      '斷電會切斷輸出，車輛將無法啟動，要按「復電」才會恢復。\n\n復電不保證每次成功；失敗時本 App 無法恢復供電，請先確認有其他復電手段（原廠工具／經銷商）。風險自負。\n\n送出前請熄火、關閉電源，並確認人員已離車。';

  @override
  String get cutOffDialogConfirm => '我了解，仍要送出';

  @override
  String cutOffFailedSnack(String error) {
    return '斷電指令失敗：$error';
  }

  @override
  String get cutOffDisabledNote => '只有在裝置回報運行正常時，才能送出斷電指令。';

  @override
  String get cutOffLinkLostSnack =>
      '斷電結果無法確認 —— 等待回報時藍牙斷線。裝置可能已經斷電，斷線後仍會保持。請重新連線；若顯示斷電，按「復電」。';

  @override
  String get cutOffGenerationNote => '斷電只開放序號 0168、0169 開頭的電池。';

  @override
  String get commonLockAction => '上鎖';

  @override
  String get lockDialogTitle => '送出上鎖指令';

  @override
  String get lockDialogBody =>
      '上鎖（防盜）會切斷輸出，車輛將無法啟動，要按「復電」才會恢復。\n\n復電不保證每次成功；失敗時本 App 無法恢復供電，請先確認有其他復電手段（原廠工具／經銷商）。風險自負。\n\n送出前請熄火、關閉電源，並確認人員已離車。';

  @override
  String get lockDialogConfirm => '我了解，仍要上鎖';

  @override
  String lockFailedSnack(String error) {
    return '上鎖指令失敗：$error';
  }

  @override
  String get lockLinkLostSnack =>
      '上鎖結果無法確認 —— 等待回報時藍牙斷線。裝置可能已經上鎖，斷線後仍會保持。請重新連線；若顯示防盜，按「復電」。';

  @override
  String get lockDisabledNote => '只有在裝置回報運行正常時，才能送出上鎖指令。';

  @override
  String get lockGenerationNote => '上鎖只開放序號 0168、0169 開頭的電池。';

  @override
  String get cutOffLockDisabledNote => '只有在裝置回報運行正常時，才能送出斷電或上鎖指令。';

  @override
  String get cutOffLockGenerationNote => '斷電與上鎖只開放序號 0168、0169 開頭的電池。';

  @override
  String get releaseDisabledNote => '裝置目前回報運行正常，不在斷電或防盜模式，沒有需要恢復的對象。';

  @override
  String get lowVoltageProtectionActive => '低壓保護中';

  @override
  String get antiTheftDialogTitle => '啟用防盜模式';

  @override
  String get antiTheftDialogBody => '防盜模式尚未經完整驗證，僅在支援的型號顯示。確定要送出防盜指令嗎？';

  @override
  String get antiTheftSentSnack => '已送出防盜指令';

  @override
  String antiTheftFailedSnack(String error) {
    return '指令失敗：$error';
  }

  @override
  String get releaseConfirmTitle => '恢復正常運作';

  @override
  String get releaseConfirmBody =>
      '此功能用於：如果你的電池處於防盜或斷電模式，可以恢復正常。\n\n目前還是實驗功能，請小心使用。';

  @override
  String get releaseConfirmContinue => '復電';

  @override
  String get releaseDialogErrorAuthFormat => '驗證值格式錯誤（用十進位或 0x 十六進位）';

  @override
  String get releaseDialogErrorDealerLength => '代理碼需至少 8 碼';

  @override
  String get releaseDialogBody => '送出「解除斷電」指令。可用斷電密碼，或直接輸入你的驗證值。';

  @override
  String get modeAuthDialogBody => '可用斷電密碼，或直接輸入你的驗證值。';

  @override
  String get releaseDialogAuthModePassword => '密碼';

  @override
  String get releaseDialogAuthModeCode => '進階：我的碼';

  @override
  String get releaseDialogDealerCodeHint => '代理碼 (Dealer code, 連線時自動帶入)';

  @override
  String get releaseDialogPasswordHint => '斷電密碼';

  @override
  String get releaseDialogCbHint => 'cb (代理碼數值, 例 168 或 0xA8)';

  @override
  String get releaseDialogPwSumHint => 'pwSum (密碼校驗值, 例 204 或 0xCC)';

  @override
  String get releaseDialogWarnBox => '解除後請勿重新上鎖；裝置本身的過壓／低壓／過溫保護仍持續有效。';

  @override
  String get releaseDialogConfirm => '確認解除';

  @override
  String get devicesConnectFailed => '連線失敗，請再試一次';

  @override
  String get devicesConnectFailedBluetoothOff => '藍牙已關閉，請先開啟藍牙';

  @override
  String get devicesConnectFailedBluetoothUnauthorized =>
      '本 App 沒有藍牙權限，請到系統設定開啟';

  @override
  String get devicesConnectFailedPermission => '缺少藍牙權限，請到系統設定授權';

  @override
  String get devicesConnectFailedStale => '找不到這台裝置，請重新掃描後再連一次';

  @override
  String get devicesConnectFailedUnreachable => '找不到這台裝置，請確認它在附近並已開機';

  @override
  String get devicesConnectFailedWrongDevice => '連上的不是你儲存的那一台（硬體位址對不上），已中斷連線';

  @override
  String get devicesRemoveTitle => '移除裝置';

  @override
  String devicesRemoveBody(String alias) {
    return '將「$alias」從已儲存清單移除？（不影響裝置本身）';
  }

  @override
  String get devicesRemove => '移除';

  @override
  String get devicesSavedSection => '已儲存裝置';

  @override
  String devicesSavedCount(int count) {
    return '已儲存 · $count 台';
  }

  @override
  String get deviceBadgeConnected => '已連線';

  @override
  String get deviceBadgeConnecting => '連線中';

  @override
  String get deviceBadgeOffline => '未連線';

  @override
  String get deviceBadgeFailed => '連線失敗';

  @override
  String get deviceBadgeNotAnswering => '沒有回應';

  @override
  String get homeAddFirstDevice => '加入第一台裝置';

  @override
  String homeUnsavedConnected(String name) {
    return '已連線：$name（尚未儲存）';
  }

  @override
  String get homeUnsavedConnectedSub => '儲存後會出現在主頁';

  @override
  String get homeUnsavedView => '查看';

  @override
  String get homeDemoNotOnHome => '示範裝置不會留在主頁';

  @override
  String get homeDemoOpenDashboard => '查看示範儀表板';

  @override
  String get homeModuleSpeed => '速度';

  @override
  String get homeEditTitle => '編輯主頁';

  @override
  String get homeEditAddCard => '新增卡片';

  @override
  String get homeEditRestoreDefaults => '回復預設版面';

  @override
  String get homeEditTidy => '一鍵整理';

  @override
  String get homeEditTidyConfirmTitle => '要一鍵整理嗎？';

  @override
  String homeEditTidyConfirmBody(int sizes, int columns) {
    return '你自己設定過的 $sizes 張卡的大小、$columns 張卡的位置，會改回自動。整理完可以馬上復原。';
  }

  @override
  String get homeEditTidyDone => '已整理';

  @override
  String get homeEditUndo => '復原';

  @override
  String get homeTileSizeAuto => '自動';

  @override
  String get homeTileSizeUser => '你設定的';

  @override
  String get homeTileResetAuto => '改回自動';

  @override
  String get homeModuleClock => '時鐘';

  @override
  String get homeStyleTitle => '卡片外觀';

  @override
  String get homeStyleShellSection => '外框';

  @override
  String get homeStyleViewSection => '內容';

  @override
  String get homeStyleApplyShellToAll => '外框套用到所有卡片';

  @override
  String get cardShellStandard => '標準';

  @override
  String get cardShellMinimal => '極簡';

  @override
  String get cardShellDense => '緊湊';

  @override
  String get cardViewReadoutsGrid => '格狀';

  @override
  String get cardViewReadoutsBig => '大數字';

  @override
  String get cardViewGaugeDial => '錶盤';

  @override
  String get cardViewGaugeNumeric => '數字';

  @override
  String get cardViewClockDigital => '數位';

  @override
  String get homeEditTutorialTitle => '編輯主頁怎麼用';

  @override
  String get homeEditTutorialDragLead => '只有左上角的握把可以拖';

  @override
  String get homeEditTutorialDragBody =>
      '按住卡片左上角的六點握把才能搬動它。直接按卡片本身不會有反應，那是留給上下捲動的。把卡片拖到畫面上緣或下緣不放，清單會自己跟著捲。';

  @override
  String get homeEditTutorialDropLead => '放開的位置決定結果';

  @override
  String get homeEditTutorialDropBody =>
      '放在另一張卡片上，兩張就互換位置，各自保留原本的寬度。放在兩列之間的細線上，這張卡就自己占一整列。放進虛線的空格，它會和旁邊那格並排，並自動變成半寬。';

  @override
  String get homeEditTutorialShapeLead => '形狀鈕切換整寬與半寬';

  @override
  String get homeEditTutorialShapeBody =>
      '卡片右上角的方框鈕，在整寬和半寬之間切換。卡片變成半寬時，旁邊會多出一個虛線空格，等你放第二張卡進去。';

  @override
  String get homeEditTutorialManageLead => '刪除、新增，改完就已經存好';

  @override
  String get homeEditTutorialManageBody =>
      '打叉可以移除卡片；只剩一張時它會變灰，因為主頁不能空著。下方的「新增卡片」會列出你的裝置真的有的卡片，「回復預設版面」則回到 App 自己排出來的樣子。沒有儲存鈕 —— 每改一次就已經存好了。';

  @override
  String get homeEditTutorialDontShowAgain => '下次不再顯示';

  @override
  String get homeEditTutorialGotIt => '知道了';

  @override
  String get devicesNoSaved => '尚無已儲存裝置';

  @override
  String get devicesUnnamed => '未命名裝置';

  @override
  String get devicesScanning => '掃描中…';

  @override
  String get devicesScanNotStarted => '搜尋沒有開始，請按「重新掃描」再試一次。';

  @override
  String get devicesNearbyNotFound => '附近找不到裝置（確認裝置已上電、藍牙開啟，並靠近一點）';

  @override
  String devicesNearbyNoneVendor(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '附近有 $count 個藍牙裝置，但沒有一個看起來是 RCE 裝置。若你的裝置沒有出現，點上方「顯示全部」。',
    );
    return '$_temp0';
  }

  @override
  String get devicesUnknownName => 'Unknown';

  @override
  String get devicesShowRceOnly => '只顯示 RCE 裝置';

  @override
  String devicesShowAllWithHidden(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '顯示全部 BLE 裝置（隱藏了 $count 個非 RCE）',
    );
    return '$_temp0';
  }

  @override
  String get devicesShowAll => '顯示全部 BLE 裝置';

  @override
  String devicesHiddenWeak(int count, String dbm) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已隱藏 $count 個訊號弱於 $dbm dBm 的裝置（設定 → 搜尋訊號門檻）',
    );
    return '$_temp0';
  }

  @override
  String devicesNearbyAllWeak(int count, String dbm) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '附近有 $count 個裝置，但訊號都弱於 $dbm dBm。請靠近一點，或到「設定 → 搜尋訊號門檻」放寬。',
    );
    return '$_temp0';
  }

  @override
  String devicesMetaLastSeen(String time) {
    return '上次 $time';
  }

  @override
  String get devicesSheetTitle => '選擇裝置';

  @override
  String get devicesRescan => '重新掃描';

  @override
  String get devicesNearbyScanning => '附近掃描中…';

  @override
  String get devicesNearby => '附近裝置';

  @override
  String get devicesDisconnect => '中斷';

  @override
  String get devicesConnect => '連線';

  @override
  String get devicesAdapterOff => '藍牙未開啟，請先開啟藍牙再掃描';

  @override
  String get devicesAliasSuggestion1 => '電容 #1（前車）';

  @override
  String get devicesAliasSuggestion2 => '電容 #2（後備）';

  @override
  String get devicesAliasSuggestion3 => '機車電容';

  @override
  String get devicesAliasRenameTitle => '重新命名';

  @override
  String get devicesAliasSaveTitle => '儲存裝置';

  @override
  String get devicesAliasRenameBody => '為這顆裝置設定新的別名。';

  @override
  String get devicesAliasSaveBody => '已連線成功。為這顆裝置取一個好記的別名，下次可在「已儲存裝置」快速重連。';

  @override
  String get devicesAliasSave => '儲存';

  @override
  String get devicesAliasSaveAlias => '儲存別名';

  @override
  String get devicesAliasSkip => '略過';

  @override
  String get devicesAliasHint => '例如：電容 #1（前車）';

  @override
  String get historyFilterAll => '全部';

  @override
  String get historyFilterToday => '今天';

  @override
  String get historyScopeAllDevices => '全部裝置';

  @override
  String historyScopeHiddenNote(int count) {
    return '另有 $count 筆紀錄未顯示：它們是在 App 尚未辨識出裝置之前存下的。';
  }

  @override
  String get historyFilterWarning => '警告';

  @override
  String get historyExportCsv => '匯出 CSV';

  @override
  String historyExportSubject(String appName) {
    return '$appName 歷史紀錄';
  }

  @override
  String get historyChartTodayTitle => '今日電壓趨勢';

  @override
  String get historyChartTitle => '電壓趨勢';

  @override
  String get historyChartCurrentTitle => '電流趨勢';

  @override
  String get historyChartTodayCurrentTitle => '今日電流趨勢';

  @override
  String get historyChartBothTitle => '電壓／電流趨勢';

  @override
  String get historyChartTodayBothTitle => '今日電壓／電流趨勢';

  @override
  String get historyChartSeriesBothName => '電壓＋電流';

  @override
  String get historyRangeToday => '今天';

  @override
  String get historyRangeWeek => '近 7 天';

  @override
  String get historyRangeAll => '全部';

  @override
  String get historyRangeCustom => '自訂';

  @override
  String get historyCustomRangeTitle => '選擇時間區間';

  @override
  String get historyCustomRangeFrom => '起';

  @override
  String get historyCustomRangeTo => '迄';

  @override
  String get historyCustomRangeApply => '套用';

  @override
  String historyCustomRangeLabel(String from, String to) {
    return '$from – $to';
  }

  @override
  String get historyCustomRangeNoData => '這台裝置還沒有任何紀錄';

  @override
  String get deviceHistoryMore => '更多';

  @override
  String get historyLegendVoltage => '電壓';

  @override
  String get historyLegendCurrent => '電流';

  @override
  String get historyChartSeriesToggle => '切換電壓／電流';

  @override
  String get historyChartSeriesSwitchLabel => '切換';

  @override
  String get historyChartAllDevicesNoCurrentNote =>
      '選「全部裝置」時不顯示電流：電池與行動電源的電流正負號相反，混在一起平均會把方向抵消掉。改選單一裝置就看得到。';

  @override
  String get historyLegendTemperature => '溫度';

  @override
  String get historyLegendRange => '區間範圍（最小–最大）';

  @override
  String get historyStatMin => '最小';

  @override
  String get historyStatAvg => '平均';

  @override
  String get historyStatMax => '最大';

  @override
  String historyDetailSamples(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 筆',
    );
    return '$_temp0';
  }

  @override
  String historyLoadFailed(String error) {
    return '讀取歷史失敗：$error';
  }

  @override
  String get historyEmptyToday => '今天還沒有紀錄。\n連線裝置後就會開始累積。';

  @override
  String historyEmptyWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '最近 $count 筆紀錄中沒有警告或事件。',
      zero: '沒有載入任何紀錄，所以沒有警告可以顯示。',
    );
    return '$_temp0';
  }

  @override
  String get historyEmptyAll => '尚無歷史紀錄。\n連線裝置後就會開始累積。';

  @override
  String get historyEmptyNoDevices => '尚無裝置紀錄。\n連線並命名裝置後就會開始累積。';

  @override
  String get historyEmptyDeviceRange => '這台裝置在此範圍內沒有紀錄。';

  @override
  String get deviceDetailTabLive => '即時監控';

  @override
  String get deviceDetailTabHistory => '歷史資料';

  @override
  String get deviceHistorySectionTitle => '這台裝置的紀錄';

  @override
  String get deviceHistoryEmpty => '這台裝置還沒有紀錄。\n連上之後就會開始累積。';

  @override
  String deviceHistoryEmptyWarningOffline(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '最近 $count 筆紀錄裡沒有警示或事件。未連線，只能依裝置自己回報的狀態判定。',
      zero: '沒有載入任何紀錄，因此沒有警示可顯示。',
    );
    return '$_temp0';
  }

  @override
  String get deviceHistoryLoading => '正在讀取這台裝置的紀錄…';

  @override
  String deviceHistoryShowMore(int count) {
    return '再顯示 $count 筆';
  }

  @override
  String get deviceHistoryRefresh => '重新整理';

  @override
  String get historyListMinuteNote => '清單以每分鐘一列顯示；點一列可以看那一分鐘的每一秒。';

  @override
  String historySecondsSheetTitle(String time) {
    return '$time 的每一秒';
  }

  @override
  String historySecondsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '記錄到 $count 秒',
    );
    return '$_temp0';
  }

  @override
  String historySecondsSamples(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '共 $count 筆遙測',
    );
    return '$_temp0';
  }

  @override
  String get historySecondsLegacyOnly =>
      '這一分鐘是在 App 還沒逐秒記錄之前錄的，只有分鐘平均。資料沒有遺失，是那時候本來就沒有逐秒的讀數。';

  @override
  String get historySecondsLegacyRow => '分鐘平均 —— 逐秒記錄之前錄的';

  @override
  String get historySecondsInProgress => '這一分鐘還在記錄中。';

  @override
  String get historySecondsEmpty => '這一分鐘沒有任何紀錄。';

  @override
  String get historyChartExpand => '全螢幕';

  @override
  String historyChartGapMinutes(num count) {
    final intl.NumberFormat countNumberFormat = intl.NumberFormat.compact(
      locale: localeName,
    );
    final String countString = countNumberFormat.format(count);

    return '未連線 $countString 分鐘';
  }

  @override
  String historyChartGapHours(num count) {
    final intl.NumberFormat countNumberFormat = intl.NumberFormat.compact(
      locale: localeName,
    );
    final String countString = countNumberFormat.format(count);

    return '未連線 $countString 小時';
  }

  @override
  String historyChartBucketMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '圖上每一點是 $count 分鐘的平均',
    );
    return '$_temp0';
  }

  @override
  String historyChartBucketHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '圖上每一點是 $count 小時的平均',
    );
    return '$_temp0';
  }

  @override
  String historyChartBucketShortMinutes(int count) {
    return '每點 $count 分鐘';
  }

  @override
  String historyChartBucketShortHours(int count) {
    return '每點 $count 小時';
  }

  @override
  String historyFooter(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '共 $countString 筆 · 本機 SQLite · 可匯出 CSV / 分享',
    );
    return '$_temp0';
  }

  @override
  String get historyRowEventCutOff => '斷電模式已啟動';

  @override
  String get historyRowEventAntiTheft => '防盜模式已啟動';

  @override
  String get historyRowEventCutOffAndAntiTheft => '這一分鐘內斷電與防盜都啟動過';

  @override
  String historyRowSoh(int percent) {
    return 'SOH $percent%';
  }

  @override
  String historyRowCurrent(String amps) {
    return '電流 ${amps}A';
  }

  @override
  String historyRowCurrentDirected(String amps, String direction) {
    return '電流 ${amps}A $direction';
  }

  @override
  String get historyRowThresholdWarning => '警示門檻';

  @override
  String get historyStatusEvent => '事件';

  @override
  String get historyChartInsufficientData => '時間跨度還不夠，畫不出曲線';

  @override
  String get settingsConnectionHeading => '連線';

  @override
  String get settingsInfoButtonLabel => '說明';

  @override
  String get settingsAutoReconnectLabel => '自動連線';

  @override
  String get settingsAutoReconnectInfo =>
      '開 App 時要不要自動連，看下面的「多裝置連接管理」。簡易模式例外：會連上次那台。';

  @override
  String get settingsAutoReconnectSub => '斷線自動重連、點進裝置自動連；關閉則只連你按的。';

  @override
  String get settingsBackgroundMonitorLabel => '背景持續監看';

  @override
  String get settingsBackgroundMonitorInfoAndroid =>
      '連線時會有一則常駐通知。若資料仍會停更，請到系統設定把本 App 排除在電池最佳化之外。';

  @override
  String get settingsBackgroundMonitorSubAndroid => '關螢幕或切到其他 App 時仍繼續記錄。';

  @override
  String get settingsBackgroundMonitorInfoIos =>
      '受 iOS 排程與低耗電模式影響，不保證一直連著；斷線的時段不會有紀錄。';

  @override
  String get settingsBackgroundMonitorSubIos => '在背景時，連線可維持的時段照常記錄；較耗電。';

  @override
  String get settingsKeepAwakeLabel => '連線時保持螢幕喚醒';

  @override
  String get settingsKeepAwakeSub => '螢幕不自動關閉，方便邊騎邊看（連線時生效）';

  @override
  String get settingsScanRssiLabel => '搜尋訊號門檻';

  @override
  String get settingsScanRssiInfo => '只影響搜尋清單；已存裝置與自動連線不受影響。數字越接近 0，訊號越強。';

  @override
  String get settingsScanRssiSub => '比門檻弱的裝置不列入搜尋清單。';

  @override
  String get settingsScanRssiOff => '不限制';

  @override
  String settingsScanRssiValue(String dbm) {
    return '$dbm dBm';
  }

  @override
  String monitorNotificationTitle(String appName) {
    return '$appName · 監看中';
  }

  @override
  String monitorNotificationTitleConnecting(String appName) {
    return '$appName · 連線中…';
  }

  @override
  String monitorNotificationTitleStalled(String appName) {
    return '$appName · 無資料';
  }

  @override
  String get monitorNotificationStop => '停止監看';

  @override
  String get monitorChannelName => '背景監看';

  @override
  String get monitorChannelDescription => '連線期間顯示即時電壓與電量的常駐通知';

  @override
  String get settingsDisplayHeading => '顯示';

  @override
  String get settingsAppModeLabel => '模式';

  @override
  String get settingsAppModeSub => '簡易模式沒有主頁，速度與 G 值錶停用。';

  @override
  String get settingsAppModePersonal => '個人';

  @override
  String get settingsAppModeAdvanced => '簡易';

  @override
  String get settingsDisabledByAdvancedMode => '簡易模式已停用這項功能。切回個人模式即可恢復你原本的設定。';

  @override
  String get settingsThemeLabel => '主題';

  @override
  String get settingsThemeSub => '介面配色（自動：跟隨系統）';

  @override
  String get settingsThemeLight => '淺色';

  @override
  String get settingsThemeDark => '深色';

  @override
  String get settingsThemeAuto => '自動';

  @override
  String get settingsTextSizeLabel => '字體大小';

  @override
  String get settingsTextSizeSub => '大：比系統字體再大一些；小：與系統字體相同';

  @override
  String get settingsTextSizeLarge => '大';

  @override
  String get settingsTextSizeSmall => '小';

  @override
  String get settingsAllowLandscapeLabel => '允許橫式畫面';

  @override
  String get settingsAllowLandscapeInfo => '平板和多數車機的大螢幕本來就能橫放。';

  @override
  String get settingsAllowLandscapeSub => '讓手機或小車機也能橫放。';

  @override
  String get settingsAccentThemeLabel => '主題色彩';

  @override
  String get settingsAccentThemeSub => '一組兩色 —— 第二個顏色是圖表畫溫度用的';

  @override
  String get accentThemeAmber => '琥珀';

  @override
  String get accentThemeAzure => '天藍';

  @override
  String get accentThemeViolet => '紫羅蘭';

  @override
  String get accentThemeMagenta => '洋紅';

  @override
  String get accentThemeLime => '萊姆';

  @override
  String get accentThemeTeal => '青綠';

  @override
  String get settingsSpeedDetectionLabel => '速度偵測';

  @override
  String get settingsSpeedDetectionSub => '在主頁加上一張 GPS 速度卡。預設關閉。';

  @override
  String get settingsSpeedUnitLabel => '速度單位';

  @override
  String get speedConsentTitle => '開啟速度偵測？';

  @override
  String get speedConsentIntro => '這個功能會用到手機的定位。開啟前請先確認以下四件事：';

  @override
  String get speedConsentPointForeground => '只在儀表板畫面、App 位於前景時使用 GPS；退到背景就停止。';

  @override
  String get speedConsentPointRecorded => '連線期間的速度會寫入紀錄，並包含在你匯出的診斷檔裡。';

  @override
  String get speedConsentPointNoLocationStored => '位置座標永遠不會被儲存，也不會出現在任何匯出檔中。';

  @override
  String get speedConsentPointBattery => '會增加電池消耗。';

  @override
  String get speedConsentEnable => '啟用';

  @override
  String get speedCardWaitingTitle => '等待定位';

  @override
  String get speedCardWaitingBody => '正在取得第一筆 GPS 讀數。剛開始或在室內可能要等幾秒。';

  @override
  String get speedCardPermissionDeniedTitle => '沒有定位權限';

  @override
  String get speedCardPermissionDeniedBody => '系統尚未允許本 App 取得定位，因此無法顯示速度。';

  @override
  String get speedCardPermissionPermanentBody =>
      '定位權限已被永久拒絕，系統不會再詢問。請到系統設定開啟「使用 App 期間」的定位權限。';

  @override
  String get speedCardOpenSystemSettings => '前往系統設定';

  @override
  String get speedCardHeld => '保持中';

  @override
  String get speedCardNoSignal => '無訊號';

  @override
  String speedCardAccuracy(String value, String unit) {
    return '誤差 ±$value $unit';
  }

  @override
  String speedCardLastMeasured(String value, String unit, int seconds) {
    return '最後量到 $value $unit，$seconds 秒前';
  }

  @override
  String get speedCardAccelLabel => '加速度';

  @override
  String get speedQualityGood => '訊號好';

  @override
  String get speedQualityFair => '訊號普通';

  @override
  String get speedQualityPoor => '訊號差';

  @override
  String get speedQualityNone => '無訊號';

  @override
  String get gForceCardHeading => 'G 值錶';

  @override
  String get gForceLongLabel => '前後';

  @override
  String get gForceLatLabel => '橫向';

  @override
  String get gForcePeakLabel => '峰值';

  @override
  String get gForceAccel => '加速';

  @override
  String get gForceBrake => '煞車';

  @override
  String get gForceLeft => '左';

  @override
  String get gForceRight => '右';

  @override
  String get gForceResetPeakHint => '點峰值可歸零';

  @override
  String get settingsGMeterLabel => 'G 值錶';

  @override
  String get settingsGMeterSub => '主頁加一張 G 值卡，需先校準。預設關閉。';

  @override
  String get settingsGCalibrationLabel => '校準車架';

  @override
  String get settingsGCalibrationNever => '尚未校準 —— 卡片不會出現';

  @override
  String get settingsGCalibrationInvalid => '校準已失效 —— 手機位置似乎被移動過';

  @override
  String settingsGCalibrationDone(String when) {
    return '上次校準：$when';
  }

  @override
  String get settingsGCalibrationClear => '校準歸零';

  @override
  String get settingsGCalibrationCleared => '已清除校準。';

  @override
  String get gConsentTitle => '要開啟 G 值錶嗎？';

  @override
  String get gConsentRecorded => '前後與橫向 G 值會寫入紀錄，並隨每一份診斷匯出檔一起送出。';

  @override
  String get gConsentCalibration => '完成手機與車架的校準之前，功能不會啟用。同意後會直接進入校準。';

  @override
  String get gConsentEnable => '啟用';

  @override
  String get gConsentCancel => '取消';

  @override
  String get gWizardTitle => '校準 G 值錶';

  @override
  String get gWizardMountTitle => '先把手機固定好';

  @override
  String get gWizardMountBody =>
      '請照平常騎乘的方式把手機固定在車架上。校準記住的就是這個位置 —— 之後移動手機就要重做一次。';

  @override
  String get gWizardStart => '開始';

  @override
  String get gWizardStillTitle => '保持靜止';

  @override
  String get gWizardStillBody => '把車扶正、停在中柱或平地上（不要用側柱），然後保持靜止。正在量測哪一邊是上。';

  @override
  String get gWizardMovedTitle => '偵測到晃動';

  @override
  String get gWizardMovedBody => '量測過程中有東西動了，這樣量到的就不只是重力。請重來一次。';

  @override
  String get gWizardRetry => '重來一次';

  @override
  String get gWizardLaunchTitle => '接著直線起步';

  @override
  String get gWizardLaunchBody =>
      '請緩緩地、直線向前騎兩秒左右。App 就是靠這一段學會哪邊是前 —— 起步時如果帶轉向，前方會被指歪。';

  @override
  String get gWizardDoneTitle => '校準完成';

  @override
  String get gWizardDoneBody => '驗證一下：加速時打點應該往正上方跑，煞車往正下方。如果會偏，就再校準一次。';

  @override
  String get gWizardSave => '儲存';

  @override
  String get gWizardRecalibrate => '重新校準';

  @override
  String get settingsTempUnitLabel => '溫度單位';

  @override
  String get settingsLanguageLabel => '語言';

  @override
  String get settingsLanguageSub => '介面語言（系統：跟隨裝置）';

  @override
  String get settingsLanguageZhHant => '繁體中文';

  @override
  String get settingsLanguageEnglish => 'English';

  @override
  String get settingsLanguageSystem => '跟隨系統';

  @override
  String get settingsDataHeading => '資料';

  @override
  String get settingsRetentionLabel => '歷史保留期限';

  @override
  String get settingsRetentionInfo => '連線時一定會記錄；這裡只決定留多久。';

  @override
  String get settingsRetentionSub => '舊紀錄留多久。調短會立刻刪除，無法復原。';

  @override
  String get retention30Days => '30 天';

  @override
  String get retention90Days => '90 天';

  @override
  String get retention365Days => '1 年';

  @override
  String get retentionForever => '永久';

  @override
  String get settingsRetentionShrinkTitle => '縮短保留期限？';

  @override
  String settingsRetentionShrinkBody(String period, int count, String cutoff) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '改成「$period」會立刻刪除 $cutoff 以前的 $countString 筆紀錄。此動作無法復原。',
    );
    return '$_temp0';
  }

  @override
  String get settingsRetentionShrinkConfirm => '刪除';

  @override
  String get settingsHistorySizeLabel => '歷史紀錄佔用';

  @override
  String settingsHistorySizeSub(String used, String perYear) {
    return '目前 $used，約每年增加 $perYear。';
  }

  @override
  String settingsHistorySizeSubShort(String used) {
    return '目前 $used。上面的保留期限可以控制它。';
  }

  @override
  String get settingsExportAllLabel => '匯出全部資料 (CSV)';

  @override
  String get settingsClearHistoryLabel => '清除歷史紀錄';

  @override
  String settingsExportSubjectAllData(String appName) {
    return '$appName 全部資料';
  }

  @override
  String get settingsClearHistoryTitle => '清除歷史紀錄';

  @override
  String get settingsClearHistoryBody => '將刪除本機所有遙測歷史。此動作無法復原。';

  @override
  String get settingsClearConfirm => '清除';

  @override
  String get settingsHistoryCleared => '已清除歷史紀錄';

  @override
  String get settingsDiagnosticsHeading => '診斷 / 開發者';

  @override
  String get rawLogOffDialogTitle => '這份日誌不會包含封包內容';

  @override
  String get rawLogOffDialogBody =>
      '「記錄原始藍牙封包」目前是關閉的，所以這份檔案只會有連線事件，不會有裝置實際傳回的資料。如果你是要回報問題給開發者，這份檔案幫助有限。\n\n開啟後需要重新連線並操作一次，才會錄到內容。';

  @override
  String get rawLogOffExportAnyway => '仍要匯出';

  @override
  String get rawLogOffEnable => '開啟記錄';

  @override
  String get rawLogEnabledSnack => '已開啟原始封包記錄。請重新連線、操作一段時間後再匯出。';

  @override
  String get rawLogContentsDialogTitle => '這份日誌含有裝置的藍牙位址';

  @override
  String get rawLogContentsDialogBody =>
      '原始封包記錄是開啟的，所以這份檔案包含裝置送出的封包內容 —— 其中一筆是裝置回報自己的藍牙硬體位址。\n\n那是你自己的硬體，不是個人資料，而且裝置本來就持續對周圍廣播它。檔案裡保留它是刻意的：移除會破壞幀的校驗碼，那份擷取就失去作為證據的價值。\n\n公開張貼這個檔案前，請留意這一點。';

  @override
  String get rawLogContentsContinue => '我知道了，匯出';

  @override
  String get exportIdentifiersNote =>
      '檔案也包含：你取的裝置名稱與備註、產品序號，以及掃描時附近藍牙裝置（包含別人的）的名稱。';

  @override
  String get settingsRawPacketLogLabel => '記錄原始藍牙封包';

  @override
  String get settingsRawPacketLogInfo => '記錄收發的原始資料，用來回報問題或解讀未知指令。預設開啟。';

  @override
  String get settingsRawPacketLogSub => '記錄原始封包供回報問題；含裝置藍牙位址。';

  @override
  String get settingsShowMarkBarLabel => '顯示標記列';

  @override
  String get settingsShowMarkBarSub => '在裝置頁底部顯示「標記你正在做的事」';

  @override
  String get settingsShowMarkBarInfo =>
      '協助解讀裝置時用：在裝置頁點一下標記，告訴 App 你這時在做什麼（例如開始充電、接上負載），標記會和原始封包一起存進診斷日誌。一般使用不需要開。只在「記錄原始藍牙封包」開著時能用。';

  @override
  String get settingsShowMarkBarNeedsRawLog => '要先開啟「記錄原始藍牙封包」才能用。';

  @override
  String get settingsLogMaxSizeLabel => '日誌容量上限';

  @override
  String get settingsLogMaxSizeSub => '超過自動輪替覆蓋';

  @override
  String get settingsLogMaxUnlimited => '無上限';

  @override
  String get settingsExportLogLabel => '匯出診斷日誌 (.log)';

  @override
  String get settingsClearLogLabel => '清除診斷日誌';

  @override
  String get settingsLogEmpty => '診斷日誌為空';

  @override
  String get settingsConnPriorityTitle => '連線節奏';

  @override
  String settingsConnPriorityRow(String value) {
    return '連線節奏：$value';
  }

  @override
  String get settingsConnPriorityNone => '預設';

  @override
  String get settingsConnPriorityLowPower => '放慢（常斷線時用）';

  @override
  String get settingsConnPriorityBalanced => '平衡';

  @override
  String get settingsConnPriorityHigh => '加快';

  @override
  String settingsConnPrioritySet(String value) {
    return '已設為「$value」，會記住。';
  }

  @override
  String settingsExportSubjectDiagLog(String appName) {
    return '$appName 診斷日誌';
  }

  @override
  String get settingsReportLabel => '回報問題';

  @override
  String get settingsReportSub => '打包紀錄和說明，用 LINE 或 Email 傳給我們';

  @override
  String get reportDialogTitle => '回報問題';

  @override
  String get reportDialogBody =>
      '會打包成一個 zip 檔：資料紀錄 (CSV)、診斷日誌，以及你在下面寫的說明。按「傳送」後，選擇要用哪個 App 傳出去。';

  @override
  String get reportNoteHint => '發生了什麼事？（哪台車、哪顆電池、什麼時候）';

  @override
  String get reportNotePrivacy => '請不要寫電話、地址等個人資料。';

  @override
  String get reportSend => '傳送';

  @override
  String reportSubject(String appName) {
    return '$appName 問題回報';
  }

  @override
  String get reportDemoRefused => '示範模式沒有可回報的紀錄。';

  @override
  String get captureWizardReportNow => '立即回報';

  @override
  String get startupFailedTitle => '無法啟動';

  @override
  String get startupFailedBody => '資料庫開啟失敗。請先試「重試」；若一直失敗，最後手段是重設資料庫（會刪除所有紀錄）。';

  @override
  String get startupDowngradeTitle => 'App 版本比資料舊';

  @override
  String startupDowngradeBody(int stored, int app) {
    return '你的資料是由較新版本建立的（資料格式 v$stored），這個版本只支援到 v$app，因此不予開啟以免損毀資料。請重新安裝較新版本的 App；你的紀錄完整保留。';
  }

  @override
  String get startupRetry => '重試';

  @override
  String get startupResetDb => '重設資料庫（刪除所有紀錄）';

  @override
  String get startupResetTitle => '確定要重設資料庫？';

  @override
  String get startupResetBody => '這會刪除全部歷史紀錄、已儲存裝置與設定，且無法復原。';

  @override
  String get exportResolutionTitle => '匯出的詳細程度';

  @override
  String get exportResolutionMinute => '每分鐘一筆（平均）';

  @override
  String get exportResolutionMinuteSub => '檔案較小，適合用 LINE 或 email 傳給別人。';

  @override
  String get exportResolutionSecond => '每秒一筆（完整）';

  @override
  String get exportResolutionSecondSub => '看得到啟動、電推那種一瞬間的變化；檔案會大很多。';

  @override
  String exportResolutionApproxSize(String size) {
    return '大約 $size。';
  }

  @override
  String get exportScopeTitle => '匯出範圍';

  @override
  String exportScopeThisDevice(String label) {
    return '只匯出目前裝置（$label）';
  }

  @override
  String get exportScopeThisSession => '只匯出本次連線';

  @override
  String get exportScopeAllDevices => '全部裝置';

  @override
  String get settingsClearLogTitle => '清除診斷日誌';

  @override
  String get settingsClearLogBody => '將刪除本機所有原始 TX/RX 封包紀錄。';

  @override
  String get settingsLogCleared => '已清除診斷日誌';

  @override
  String get settingsAboutHeading => '關於';

  @override
  String get settingsVersionLabel => '版本';

  @override
  String settingsVersionSub(String appName, String edition) {
    return '$appName $edition';
  }

  @override
  String get editionCommunity => '社群版';

  @override
  String get editionPro => '專業版';

  @override
  String get settingsCheckUpdateLabel => '檢查更新';

  @override
  String get settingsStoreUpdateLabel => '前往 Google Play 更新';

  @override
  String get settingsStoreUpdateSub => '新版只在 Google Play 發布';

  @override
  String get settingsGithubLabel => 'GitHub 專案頁面';

  @override
  String get settingsProtocolDocLabel => '協定文件 PROTOCOL.md';

  @override
  String get settingsCopyrightLabel => '版權與免責聲明';

  @override
  String get settingsAboutDialogTitle => '版權與免責聲明';

  @override
  String get settingsAboutDialogBody =>
      '本 App 為社群獨立開發的開源工具，基於公開逆向研究，透過藍牙與您已購買的 RCE 智慧電容／電池通訊。\n\n本專案非 RCE 官方產品、與原廠無任何關係，僅供已購買硬體之車主個人、非商業用途。';

  @override
  String get settingsAboutDialogWarning => '解除斷電後請勿重新上鎖；裝置本身的過壓／低壓／過溫保護仍持續有效。';

  @override
  String get dashboardTelemetryStalled =>
      '讀數已經停止更新（連線還在）。系統把 App 凍結時就會這樣；開啟「背景持續監看」可以避免。';

  @override
  String get packLabelUnclassified => '未分類（請指定）';

  @override
  String get classPendingTitle => '正在判定裝置類型';

  @override
  String get classPendingBody =>
      '等待裝置回報自己的類型。在那之前不顯示讀數 —— 同一個數字在電池與行動電源上代表的意義並不相同。';

  @override
  String get classPendingStalledTitle => '連線不穩定';

  @override
  String classPendingStalledBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已有 $count 次輪詢沒有得到回應，裝置尚未回報類型。',
    );
    return '$_temp0';
  }

  @override
  String get classPendingTimeoutTitle => '無法判定裝置類型';

  @override
  String get classPendingTimeoutBody => '裝置有在送讀數，但沒有說自己是什麼。重新連線通常可以解決。';

  @override
  String get classPendingRetryButton => '重新連線';

  @override
  String get packLabelChoose => '設定裝置類型';

  @override
  String get powerBankSocCaption => '電量 · 充電狀態';

  @override
  String get powerBankSocSubUnknown => '尚無讀數';

  @override
  String get powerBankCurrentLabel => '電流';

  @override
  String get powerBankDesignCapacityLabel => '標示容量';

  @override
  String get powerBankSocReadoutLabel => '電量 SOC';

  @override
  String get powerBankOutputVoltageLabel => '輸出電壓';

  @override
  String get powerBankInputVoltageLabel => '輸入電壓';

  @override
  String get powerBankDirectionCharging => '充電中';

  @override
  String get powerBankDirectionDischarging => '放電中';

  @override
  String get powerBankDirectionIdle => '待機';

  @override
  String get packDirectionCharging => '充電中';

  @override
  String get packDirectionDischarging => '放電中';

  @override
  String get packDirectionIdle => '靜置';

  @override
  String get usbPortTypeA => 'Type-A';

  @override
  String get usbPortTypeC => 'Type-C';

  @override
  String get powerPathHeading => '能量路徑';

  @override
  String powerPathWaiting(int seconds) {
    return '等待裝置回報 · 已連線 $seconds 秒';
  }

  @override
  String get powerPathPd => 'PD';

  @override
  String get powerPathAskWhichPort => '這是哪個孔?';

  @override
  String get powerPathTagOther => '其他 / 不確定';

  @override
  String powerPathTagSaved(String tag) {
    return '已記錄回報：$tag';
  }

  @override
  String get dashboardChartHeading => '即時曲線';

  @override
  String get dashboardChartWaiting => '等待遙測資料…';

  @override
  String get dashboardTrackCurrent => '主電流';

  @override
  String get dashboardTrackCurrentDirectionKey => '＋充電 · −放電';

  @override
  String get dashboardTrackPvlt => '主電壓';

  @override
  String get dashboardTrackTemperature => '溫度';

  @override
  String get powerBankTrackCurrent => '電流';

  @override
  String get powerBankTrackCurrentDirectionKey => '＋充電 · −放電';

  @override
  String get powerBankTrackOutput => '輸出電壓';

  @override
  String get powerBankTrackInput => '輸入電壓';

  @override
  String get powerBankTrackSoc => '電量 SOC';

  @override
  String get capacitorTrackSvlt => '次電壓';

  @override
  String get capacitorChartNoCurrentNote => '不顯示電流：本類別回報恆定 0 A，並非真實量測。';

  @override
  String get explainerSpeedTitle => '關於速度的量測';

  @override
  String get explainerGForceTitle => '關於 G 值的量測';

  @override
  String get explainerWhatIsMeasured => '量的是什麼';

  @override
  String get explainerWhatIsNotDone => '不做的事';

  @override
  String get explainerSpeedWhat =>
      '手機 GPS 晶片回報的速度（Doppler），不是從位置推算的。座標永遠不會被儲存，也不會出現在匯出檔裡。';

  @override
  String get explainerSpeedHoldingLead => '訊號中斷時顯示的是「保持中」的舊值，不是量到的。';

  @override
  String get explainerSpeedHolding =>
      '隧道、地下道、高架下都會發生；畫面會明確標示，超過一段時間就改顯示「無訊號」。標著「保持中」的數字不是當下的速度。';

  @override
  String get explainerSpeedStillLead => '3 km/h 以下顯示 0。';

  @override
  String get explainerSpeedStill =>
      'GPS 靜止時的位置抖動會產生 1–3 km/h 的假速度，停紅燈顯示 2 km/h 是一眼就會看出的錯。代價是牽車或慢速滑行也會顯示 0。';

  @override
  String get explainerSpeedNotDone => '不用加速度計推算速度（積分會漂移）、不在背景記錄、不做軌跡。';

  @override
  String get explainerGForceWhat =>
      '手機的加速度計，重力由系統扣除。校準是為了知道手機在車上的方向；沒校準就沒有「前後」和「左右」可言。';

  @override
  String get explainerGForceLeanLead => '過彎的橫向 G 會偏低，這是兩輪車的物理限制。';

  @override
  String get explainerGForceLean =>
      '機車過彎會傾斜，而錶讀到的是傾斜後車身軸上的分量。彎越大偏差越大：0.3 g 約低 4%、0.5 g 約低 11%、0.8 g 約低 22%。汽車不會有這個問題（它不傾斜）—— 不要拿這個數字跟汽車的規格比。';

  @override
  String get explainerGForceNotDone => '不用陀螺儀推算傾角、不推算速度或距離。只顯示量到的東西。';

  @override
  String get settingsSpeedExplainerLabel => '關於速度的量測';

  @override
  String get settingsGForceExplainerLabel => '關於 G 值的量測';

  @override
  String get homeEditLayout => '編輯版面';

  @override
  String get unidentifiedTitle => '無法辨識這個裝置';

  @override
  String get unidentifiedBody =>
      '這台回報的裝置類型是本版本不認得的，因此不會顯示任何讀數 —— 用猜的選出一套版面，比什麼都不顯示更糟。\n\n請按下面的「回報問題」把紀錄傳給我們，之後的版本就能支援它。';

  @override
  String get devicesTabSaved => '已儲存';

  @override
  String get devicesTabScan => '搜尋裝置';

  @override
  String get devicesUnsavedTitle => '這台裝置尚未儲存';

  @override
  String get devicesUnsavedBody => '儲存後才會出現在主頁，並記住它的歷史。';

  @override
  String get devicesAutoConnectSkippedTitle => '這次沒有自動連線';

  @override
  String get devicesAutoConnectSkippedLastError =>
      '上一次的連線問題還沒有清除，所以這次進來並沒有自己嘗試連線。可以按下面的按鈕現在連。';

  @override
  String get devicesAutoConnectSkippedStalled => '上一次連線卡在設定階段。可以按下面的按鈕現在連。';

  @override
  String get devicesSave => '儲存';

  @override
  String get devicesNoAdvertisedName => '無廣播名';

  @override
  String get devicesLinkedNoAdvert => '連線中 · 連線時不廣播，所以掃不到';

  @override
  String get fullscreenEnter => '全螢幕';

  @override
  String get fullscreenExit => '離開全螢幕';

  @override
  String get declaredRowAction => '型號';

  @override
  String get declaredTitle => '設定型號';

  @override
  String get declaredBody => '告訴我們這台是什麼裝置。不確定的欄位可以留空。';

  @override
  String get declaredNotDisplayed => '這些資料是收給我們看的，不會改變你畫面上的任何東西。';

  @override
  String get declaredSectionCategory => '類別';

  @override
  String get declaredSectionModel => '型號';

  @override
  String get declaredSectionRegion => '區規';

  @override
  String get declaredSectionLabel => '標籤顏色';

  @override
  String get declaredSectionCapacity => '標稱容量';

  @override
  String get declaredSectionNote => '備註';

  @override
  String get declaredOptional => '可留空';

  @override
  String get declaredClear => '清除';

  @override
  String get declaredCategoryMotorcycleCapacitor => '機車電容';

  @override
  String get declaredCategoryCarCapacitor => '汽車電容';

  @override
  String get declaredCategoryMotorcycleBattery => '機車電池';

  @override
  String get declaredCategoryCarBattery => '汽車電池';

  @override
  String get declaredCategoryPowerBank => '行動電源';

  @override
  String get declaredGenerationGen1 => '一代';

  @override
  String get declaredGenerationGen2 => '二代';

  @override
  String get declaredGenerationFlagship => '旗艦';

  @override
  String get declaredGroupOldGen => '舊代';

  @override
  String get declaredGroupNewGenB => '新代 · B 款（厚 65mm）';

  @override
  String get declaredGroupNewGenA => '新代 · A 款（厚 87mm）';

  @override
  String get declaredSectionRetrofit => '改裝';

  @override
  String get declaredModelRetrofitLid => '改智慧上蓋';

  @override
  String get declaredRetrofitNotePrompt => '可以在下面備註寫上蓋底下那顆電池是什麼';

  @override
  String get declaredNoteHint => '其他想告訴我們的事';

  @override
  String get declaredRegionJp => '日規';

  @override
  String get declaredRegionEu => '歐規';

  @override
  String get declaredLabelOrange => '橘標';

  @override
  String get declaredLabelPurple => '紫標';

  @override
  String get declaredCapacityHint => '例如 48，或標籤上的 40B19L';

  @override
  String get declaredCapacityFreeText => '那四顆是建議值，不是清單。標籤上寫什麼就填什麼。';

  @override
  String get declaredMismatchCapacitor =>
      '這台裝置回報的自己不是電容。還是可以儲存 —— 如果它是我們沒見過的硬體，那正是我們最想知道的。';

  @override
  String get declaredMismatchBattery =>
      '這台裝置回報的自己不是電池。還是可以儲存 —— 如果它是我們沒見過的硬體，那正是我們最想知道的。';

  @override
  String get declaredMismatchPowerBank =>
      '這台裝置回報的自己不是行動電源。還是可以儲存 —— 如果它是我們沒見過的硬體，那正是我們最想知道的。';

  @override
  String get declaredMismatchFlagship =>
      '這台裝置回報的自己不是旗艦型。還是可以儲存 —— 如果它是我們沒見過的硬體，那正是我們最想知道的。';

  @override
  String get declaredHelpLine => '如果不清楚怎麼填寫，可以到 LINE 社群詢問。';

  @override
  String get declaredModel60A => '6.0A';

  @override
  String get declaredModel60B => '6.0B';

  @override
  String get declaredModel90A => '9.0A';

  @override
  String get declaredModel50AhB => '5.0Ah-B';

  @override
  String get declaredModel75AhB => '7.5Ah-B';

  @override
  String get declaredModel100AhB => '10.0Ah-B';

  @override
  String get declaredModel50AhA => '5.0Ah-A';

  @override
  String get declaredModel75AhA => '7.5Ah-A';

  @override
  String get declaredModel100AhA => '10.0Ah-A';

  @override
  String get declaredModel125AhA => '12.5Ah-A';

  @override
  String get declaredModel175AhA => '17.5Ah-A';

  @override
  String get alertsEntryTitle => '警告通知';

  @override
  String alertsEntrySummaryFull(String uv, String ov, String ot) {
    return '門檻 $uv – $ov V · $ot °C';
  }

  @override
  String alertsEntrySummaryTempOnly(String ot) {
    return '過溫門檻 $ot °C';
  }

  @override
  String get alertsEntrySummaryUnknown => '連線後才知道';

  @override
  String get alertsEntrySummaryUnrecognised => '尚未辨識此裝置類型';

  @override
  String get alertsEntrySummaryUnsaved => '先儲存這台裝置才能設定警告';

  @override
  String get alertsEntryBadgeWatching => '偵測中';

  @override
  String get alertsEntryBadgeNotWatching => '沒有在偵測';

  @override
  String get alertsEntryBadgeGlobalOff => '未啟用';

  @override
  String get alertsEntryBadgeOff => '已關閉';

  @override
  String get alertsEntryBadgeMuted => '靜音中';

  @override
  String get alertsPageTitle => '警告通知';

  @override
  String get alertsDeviceSwitchTitle => '為這台發出通知';

  @override
  String get alertsDeviceSwitchSub => '連線期間偵測到超標時通知';

  @override
  String get alertsDeviceSwitchSubTempOnly => '連線期間偵測到過溫時通知';

  @override
  String get alertsDeviceSwitchSubUnrecognised => '此裝置類型尚未辨識';

  @override
  String get alertsThresholdsHeading => '門檻';

  @override
  String get alertsLiveReadingHeading => '目前讀數';

  @override
  String get alertsRowOverVoltage => '過壓';

  @override
  String get alertsRowUnderVoltage => '欠壓';

  @override
  String get alertsRowOverTemperature => '過溫';

  @override
  String get alertsRowAboveWarns => '高於就警告';

  @override
  String get alertsRowBelowWarns => '低於就警告';

  @override
  String get alertsValueUnset => '未設定';

  @override
  String alertsVoltsValue(String v) {
    return '$v V';
  }

  @override
  String alertsCelsiusValue(String v) {
    return '$v °C';
  }

  @override
  String get alertsPendingTitle => '正在辨識這台裝置';

  @override
  String get alertsPendingBody =>
      '要等它說出自己是什麼，才知道能提供哪些警告。沒有任何東西被關掉，只是現在還沒有東西可以顯示。';

  @override
  String get alertsPowerBankNoteTitle => '為什麼沒有電壓警告？';

  @override
  String get alertsPowerBankNoteBody =>
      '行動電源回報的是電芯電壓（約 3.7 V 級），與電池／電容的包電壓不是同一件事 —— 我們沒有依據可以判斷多少算異常。';

  @override
  String get alertsPowerBankOtNote => '這台裝置沒有回報警戒門檻，50 °C 是 App 的預設值。';

  @override
  String get alertsPowerBankOtEvidence => '全庫 49 批實測上限 40 °C';

  @override
  String get alertsUnrecognisedTitle => '尚未辨識此裝置類型，無法提供警告。';

  @override
  String get alertsUnrecognisedBody =>
      '這台裝置回報的類型代號是我們還不認得的。在辨識出它之前，App 無法判斷它的讀數多少算正常 —— 所以不提供警告，而不是給你一組可能是錯的門檻。';

  @override
  String alertsUnrecognisedDeviceType(String hex) {
    return 'device-type = $hex（未收錄）';
  }

  @override
  String get alertsStillAvailableHeading => '仍然可用';

  @override
  String get alertsStillAvailableBody => '即時監控、歷史紀錄、匯出都不受影響 —— 停用的只有警告。';

  @override
  String get alertsMuteHeading => '暫停';

  @override
  String get alertsMuteHourTitle => '靜音 1 小時';

  @override
  String get alertsMuteHourSub => '關掉 App 也還算數';

  @override
  String get alertsMutedTitle => '靜音中';

  @override
  String alertsMutedSub(String time, String minutes) {
    return '到 $time 為止 · 剩 $minutes 分鐘';
  }

  @override
  String get alertsMuteInactive => '未啟用';

  @override
  String get alertsMuteClear => '解除';

  @override
  String get alertsSessionMuteTitle => '本次連線不再提醒';

  @override
  String get alertsSessionMuteSub => '斷線就失效';

  @override
  String get alertsUnsavedTitle => '這台裝置尚未儲存';

  @override
  String get alertsUnsavedBody => '警告設定是逐台儲存的，所以要先幫它取個名字。';

  @override
  String get settingsAlertsHeading => '警告通知';

  @override
  String get settingsAlertsEnableLabel => '啟用警告通知';

  @override
  String get settingsAlertsEnableSub => '連線期間讀數超過門檻時通知你';

  @override
  String get settingsAlertsPermissionLabel => '系統通知權限';

  @override
  String get settingsAlertsPermissionPending => '將在啟用通知時要求';

  @override
  String get settingsAlertsSustainLabel => '持續多久才算警告';

  @override
  String get settingsAlertsSustainSub => '避免瞬間的接觸不良就發通知';

  @override
  String get settingsAlertsRepeatLabel => '重複提醒間隔';

  @override
  String get settingsAlertsRepeatSub => '同一個事件持續中時';

  @override
  String get settingsAlertsMaxLabel => '同一事件最多提醒';

  @override
  String get settingsAlertsMaxSub => '達到上限後閉嘴，直到恢復正常';

  @override
  String settingsAlertsSecondsValue(String n) {
    return '$n 秒';
  }

  @override
  String settingsAlertsMinutesValue(String n) {
    return '$n 分';
  }

  @override
  String settingsAlertsCountValue(String n) {
    return '$n 則';
  }

  @override
  String get settingsAlertsLimitsTitle => '這個功能能做到什麼';

  @override
  String get settingsAlertsLimitsBody => '只有在 App 連著裝置的時候才會偵測。斷線之後不會有任何檢查。';

  @override
  String get settingsAlertsStepDown => '減少';

  @override
  String get settingsAlertsStepUp => '增加';

  @override
  String get settingsAlertsPermissionGranted => '已允許';

  @override
  String get settingsAlertsPermissionDenied => '已拒絕 —— 手機不會收到通知';

  @override
  String get settingsAlertsPermissionUnknown => '尚未確認';

  @override
  String get settingsAlertsPermissionOpen => '前往設定';

  @override
  String get settingsAlertsPermissionDeniedHelp =>
      '警告仍然照常判斷、畫面上也照常顯示 —— 差別只在手機不會響。';

  @override
  String get alertsConsentTitle => '開啟警告通知';

  @override
  String get alertsConsentIntro => '開啟之前，先講清楚它做得到什麼、做不到什麼：';

  @override
  String get alertsConsentPointConnected => '只有在 App 連著裝置的時候才會偵測。斷線之後不會有任何檢查。';

  @override
  String get alertsConsentPointPermission =>
      '接下來會請你允許系統通知權限。不允許也可以用 —— 警告照樣顯示在畫面上，只是手機不會響。';

  @override
  String get alertsConsentPointThresholds => '門檻是逐台設定的，在每一台裝置頁面的「警告通知」裡。';

  @override
  String get alertsConsentEnable => '開啟';

  @override
  String get alertsChannelName => '警告通知';

  @override
  String get alertsChannelDescription => '讀數超過你設定的門檻時';

  @override
  String get alertsNotificationOverVoltage => '電壓過高';

  @override
  String get alertsNotificationUnderVoltage => '電壓過低';

  @override
  String get alertsNotificationOverTemperature => '溫度過高';

  @override
  String alertsNotificationTitle(String alias, String kind) {
    return '$alias · $kind';
  }

  @override
  String alertsNotificationBodyVolts(
    String reading,
    String threshold,
    String time,
  ) {
    return '目前 $reading V，門檻 $threshold V · $time';
  }

  @override
  String alertsNotificationBodyCelsius(
    String reading,
    String threshold,
    String time,
  ) {
    return '目前 $reading °C，門檻 $threshold °C · $time';
  }

  @override
  String get alertsBannerHeading => '目前有警告';

  @override
  String alertsBannerRowVolts(String kind, String reading, String threshold) {
    return '$kind · 目前 $reading V，門檻 $threshold V';
  }

  @override
  String alertsBannerRowCelsius(String kind, String reading, String threshold) {
    return '$kind · 目前 $reading °C，門檻 $threshold °C';
  }

  @override
  String alertsBannerFor(String duration) {
    return '已持續 $duration';
  }

  @override
  String alertsBannerDurationSeconds(String n) {
    return '$n 秒';
  }

  @override
  String alertsBannerDurationMinutes(String n) {
    return '$n 分';
  }

  @override
  String alertsBannerDurationHours(String h, String m) {
    return '$h 小時 $m 分';
  }

  @override
  String get alertsBannerUnsavedNote => '這台裝置尚未儲存，所以只會顯示在畫面上，手機不會響。';

  @override
  String get alertsBannerSilencedNote => '這台的通知目前暫停中。警告本身仍在追蹤。';

  @override
  String get alertsBannerGloballyOffNote => '警告通知在「設定」裡是關閉的。警告本身仍在追蹤。';

  @override
  String get alertsBannerOpen => '警告設定';

  @override
  String get disconnectedUnreachableRunTitle => '找不到這台裝置';

  @override
  String disconnectedUnreachableRunBody(int count) {
    return '已經連續 $count 次連不上。';
  }

  @override
  String get disconnectedUnreachableRunHint =>
      '請確認它在附近、而且還有電。如果剛剛移動過，走近一點再試一次。';

  @override
  String get blackBoxAsleepHint => '黑盒子可能在休眠，開大燈或催油門叫醒後再試。';

  @override
  String get alertsBannerUnsavedNoteBrief => '手機不會響。警告本身仍在追蹤。';

  @override
  String get alertsBannerCollapse => '收合';

  @override
  String get alertsBannerExpand => '展開完整警告';

  @override
  String alertsBannerMore(String count) {
    return '＋$count';
  }

  @override
  String get liveChartExpand => '全螢幕';

  @override
  String liveChartFrozen(String time) {
    return '連線中斷 · 畫面停在 $time';
  }

  @override
  String get liveChartRestarted => '已重新連線 · 重新開始記錄';

  @override
  String get demoEntryTitle => '沒有裝置？試用示範裝置';

  @override
  String get demoEntrySubtitle => '用模擬資料看看 App 的所有畫面';

  @override
  String get demoPickTitle => '選擇示範裝置';

  @override
  String get demoBatteryName => '示範電池';

  @override
  String get demoCapacitorName => '示範電容';

  @override
  String get demoBatteryDesc => '12 V 智慧電池 · 可看分串電壓與保護狀態';

  @override
  String get demoCapacitorDesc => '超級電容 · 可試自我檢查';

  @override
  String get demoBanner => '示範模式 · 資料為模擬，未連線任何裝置';

  @override
  String get demoRowMeta => '模擬資料 · 不是真的裝置';

  @override
  String get demoBannerEnd => '結束示範';

  @override
  String get multiLinkSettingLabel => '多裝置連接管理';

  @override
  String get multiLinkSettingInfo => '行動電源會單獨連線。開啟後可在下方「車輛」把裝置分到各台車。';

  @override
  String get multiLinkSettingSub => '開 App 自動連上附近已存的裝置，最多 3 台。';

  @override
  String get multiLinkPowerBankDialogTitle => '行動電源單獨連線';

  @override
  String get multiLinkPowerBankDialogBodyPause =>
      '行動電源需要單獨連線。進入後，其他裝置會暫停更新，離開後自動恢復。';

  @override
  String get multiLinkPowerBankDialogBodyDisconnect =>
      '行動電源需要單獨連線。進入後，其他裝置會暫時斷開，離開後自動重連。';

  @override
  String get multiLinkPowerBankDialogEnter => '進入';

  @override
  String get multiLinkPowerBankDialogDontAsk => '不再提示';

  @override
  String monitorBodyMultiLink(int count, String reading) {
    return '監看中 $count 台 · $reading';
  }

  @override
  String get liveSecondaryPaused => '暫停中 · 顯示最後收到的數值';

  @override
  String get liveSecondaryHandingOff => '切換中 · 正在把這台切成主連線';

  @override
  String get ensurePrimaryTitle => '要先切換連線';

  @override
  String get ensurePrimaryBody => '這個動作只能在主連線上執行。要先把這台切成主連線（約 2–4 秒），完成後才會送出。';

  @override
  String get ensurePrimarySwitch => '切換並執行';

  @override
  String get ensurePrimaryFailed => '沒有切換成功，動作未送出。請再試一次。';

  @override
  String get vehiclePersonal => '個人裝置';

  @override
  String get vehicleUnnamed => '未命名車輛';

  @override
  String get vehicleOffline => '離線';

  @override
  String vehicleOfflineBanner(String vehicle) {
    return '$vehicle的裝置都不在附近。App 不會自己換車；要看其他車請點上方標題選車。';
  }

  @override
  String get vehiclePickerTitle => '選擇車輛';

  @override
  String get vehiclePickerNearby => '附近';

  @override
  String vehiclePickerAdd(int count, int max) {
    return '新增車輛（$count／$max）';
  }

  @override
  String get vehiclePickerManage => '管理車輛…';

  @override
  String get vehicleSettingsLabel => '車輛';

  @override
  String get vehicleSettingsSub => '把裝置分到各台車；主頁一次顯示並連一台車。';

  @override
  String vehicleSettingsSummary(String names, int count) {
    return '$names · $count 台';
  }

  @override
  String get vehicleHintTitle => '可以把裝置分到車輛';

  @override
  String get vehicleHintBodyOff => '在設定開啟「多裝置連接管理」，就能把每台車的裝置分在一起，主頁一次顯示一台車。';

  @override
  String get vehicleHintBodyOn => '把每台車的裝置分在一起，主頁一次顯示一台車。';

  @override
  String get vehicleHintOpenSettings => '前往設定';

  @override
  String get vehicleHintSetUp => '設定車輛';

  @override
  String get vehicleHintDismiss => '關閉';

  @override
  String get vehiclesPageTitle => '車輛';

  @override
  String get vehiclesPageEmpty => '還沒有車輛。沒有建車時，主頁和以前完全一樣。';

  @override
  String get vehicleEditorNewTitle => '新增車輛';

  @override
  String get vehicleEditorTitle => '編輯車輛';

  @override
  String get vehicleEditorDone => '完成';

  @override
  String get vehicleEditorName => '名稱';

  @override
  String get vehicleEditorNameHint => '例如：A 車';

  @override
  String get vehicleEditorNameNote => '名稱只存在這支手機，不會出現在匯出或回報。';

  @override
  String vehicleEditorDevices(int count, int max) {
    return '這台車的裝置（$count／$max）';
  }

  @override
  String get vehicleEditorPowerBanks => '行動電源';

  @override
  String get vehicleEditorNoDevices => '沒有可以加入的已存裝置。';

  @override
  String get vehicleEditorPowerBankNote => '行動電源放在「個人裝置」，不放進車輛。';

  @override
  String get vehicleEditorEditLayout => '編輯這台車的主頁版面';

  @override
  String get vehicleEditorDelete => '刪除這台車';

  @override
  String vehicleEditorDeleteConfirm(String vehicle) {
    return '刪除「$vehicle」？裝置本身不會被刪除。';
  }

  @override
  String get vehicleEditorDeleteAction => '刪除';

  @override
  String vehicleSwitchedToast(String vehicle, String device) {
    return '主頁已切到 $vehicle（$device 屬於 $vehicle）';
  }

  @override
  String get devicesGroupUnassigned => '未分車';

  @override
  String get vehicleErrorLimit => '最多只能建 5 台車。';

  @override
  String get vehicleErrorDeviceLimit => '一台車最多 3 個裝置。';

  @override
  String get vehicleErrorPowerBankInCar => '行動電源只能放在「個人裝置」。';

  @override
  String get vehicleErrorPersonalOnlyPowerBanks => '「個人裝置」只能放行動電源。';

  @override
  String get vehicleErrorUnknownClass => '這台裝置還沒認出類型，請先連上一次再加入。';

  @override
  String get vehicleErrorPersonalFixed => '「個人裝置」不能改名或刪除。';

  @override
  String get vehicleErrorNotFound => '這台車已經不存在。';

  @override
  String get thanksListLabel => '感謝名單';

  @override
  String thanksListCount(int count) {
    return '$count 位車友';
  }

  @override
  String thanksListReports(int count) {
    return '$count 次';
  }

  @override
  String thanksStory1(String appName) {
    return '$appName 開發至今，靠的是大家的共同參與。';
  }

  @override
  String get thanksStory2 => '原廠停業之後，後續的服務與支援也隨之停下腳步；但產品的價值與使用者，不應因此被遺忘。';

  @override
  String thanksStory3(String appName) {
    return '感謝每一位協助測試、記錄數據及提供回饋的車主，讓我們持續發現問題、改善功能。$appName 不只是一個監控 App，更是連結過去與未來的橋梁，讓裝置得以延續使用。';
  }

  @override
  String get thanksStory4 => '謝謝每一位參與這段旅程的朋友。';

  @override
  String thanksListFootnote(String date) {
    return '回報次數統計至 $date。依數字、英文字母、中文筆畫排序；後方為回報次數。名稱以回報時的顯示名稱為準，如需更改或不想列出，請透過「回報問題」告訴我們。';
  }

  @override
  String get settingsPartnersLabel => '協力廠商';

  @override
  String partnersLead(String appName) {
    return '讓 $appName 得以成形的夥伴。';
  }

  @override
  String get partnerEjIntro1 =>
      'EJ AUTO WORKSHOPS 為 RCE 低碳動能代理經銷商，專於各式車輛機具電瓶、電池及電系產品的銷售、安裝與售後服務。';

  @override
  String partnerEjIntro2(String appName) {
    return '參與此次 $appName 智慧監控系統的開發測試，提供實際使用回饋與應用經驗，協助產品持續優化，提升系統穩定性與使用體驗。';
  }

  @override
  String get partnerEjIntro3 => '從產品銷售、技術應用到售後服務，持續提供更完善的支持。';

  @override
  String get partnerMooooreIntro1 => 'MOOOORE 專精於醫療資訊領域，擅長軟體與硬體設備的整合。';

  @override
  String get partnerMooooreIntro2 =>
      '我們將同樣的技術與專業用在電池上：讓手機透過藍牙讀懂這些電池與電容，並持續維護與更新，讓車主在原廠停業之後，依然能繼續使用自己的裝置。';

  @override
  String get partnerLinkFacebook => 'Facebook';

  @override
  String get partnerLinkMap => 'Google 地圖';

  @override
  String get partnerLinkWebsite => '官網';

  @override
  String get partnerLinkContact => '聯絡我們';
}
